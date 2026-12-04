const std = @import("std");
const math = @import("math.zig");
const cars = @import("cars.zig");
const track_mod = @import("track.zig");

const Vec2 = math.Vec2;
const CarSpec = cars.CarSpec;
const Track = track_mod.Track;

pub const TransmissionMode = enum(u8) {
    auto = 0,
    manual = 1,
};

pub const ControlInput = struct {
    steer: f32 = 0.0, // -1.0 = full LEFT, +1.0 = full RIGHT
    steer_sensitivity: f32 = 1.0, // 0.40 .. 2.00 user sensitivity slider
    throttle: f32 = 0.0, // 0.0 .. 1.0
    brake: f32 = 0.0, // 0.0 .. 1.0
    handbrake: bool = false,
    shift_up_pressed: bool = false,
    shift_down_pressed: bool = false,
};

pub const CarPhysics = struct {
    spec: CarSpec,

    // World kinematics
    x: f32 = 0.0,
    y: f32 = 0.0, // live 3D mountain road elevation
    z: f32 = 0.0,
    yaw: f32 = 0.0, // rad; 0 = +Z, +yaw = left (+X), -yaw = right (-X)
    road_pitch: f32 = 0.0, // smooth 3D road slope along car forward axis
    track_seg_hint: usize = 6,
    vx: f32 = 0.0,
    vz: f32 = 0.0,
    omega_right: f32 = 0.0, // rad/s clockwise/RIGHT from above (yaw -= omega_right * dt)

    // Local accelerations (for 4-wheel weight transfer & visual body roll/pitch)
    accel_lon: f32 = 0.0,
    accel_lat: f32 = 0.0,

    // Visual suspension dynamics
    body_pitch: f32 = 0.0, // nose up (+), nose dive (-)
    body_roll: f32 = 0.0, // leans left/right on cornering
    pitch_vel: f32 = 0.0,
    roll_vel: f32 = 0.0,

    // Steering & drivetrain
    steer_angle: f32 = 0.0, // rad, + = right
    rear_omega: f32 = 0.0, // rear axle angular velocity (rad/s)
    front_wheel_spin: f32 = 0.0, // visual rad
    rear_wheel_spin: f32 = 0.0, // visual rad

    // Tire traction breakaway state (0.0 = planted static grip, 1.0 = kinetic drift slide)
    rear_slide_state: f32 = 0.0,

    rpm: f32 = 950.0,
    boost_bar: f32 = 0.0,
    gear: i8 = 1, // -1 = R, 0 = N, 1..num_gears
    tx_mode: TransmissionMode = .auto,
    shift_cooldown: f32 = 0.0,
    rev_limiter_timer: f32 = 0.0,
    rev_limiter_active: bool = false,
    backfire_timer: f32 = 0.0,
    clutch_kick_timer: f32 = 0.0,

    // Live telemetry & drift state
    speed_ms: f32 = 0.0,
    speed_kmh: f32 = 0.0,
    v_lon: f32 = 0.0,
    v_lat: f32 = 0.0,
    drift_angle_deg: f32 = 0.0, // signed slip angle in degrees
    rear_slip: f32 = 0.0, // 0..1+ normalized rear tire slip (for smoke, skidmarks, audio)
    front_slip: f32 = 0.0,
    is_drifting: bool = false,
    in_gutter: bool = false,
    off_track: bool = false,
    wall_scrape: f32 = 0.0,
    brake_light: bool = false,

    // Wheel vertical loads (N)
    fz_front: f32 = 6000.0,
    fz_rear: f32 = 6000.0,

    pub fn init(car_id: cars.CarId, start_x: f32, start_y: f32, start_z: f32, start_yaw: f32, start_seg: usize, tx_mode: TransmissionMode) CarPhysics {
        const spec = cars.getCar(car_id);
        var p = CarPhysics{
            .spec = spec,
            .x = start_x,
            .y = start_y,
            .z = start_z,
            .yaw = start_yaw,
            .track_seg_hint = start_seg,
            .rpm = spec.idle_rpm,
            .gear = 1,
            .tx_mode = tx_mode,
        };
        const total_w = spec.mass_kg * 9.81;
        p.fz_front = total_w * (spec.rear_axle_dist / spec.wheelbase);
        p.fz_rear = total_w * (spec.front_axle_dist / spec.wheelbase);
        return p;
    }

    pub fn resetToPose(self: *CarPhysics, start_x: f32, start_y: f32, start_z: f32, start_yaw: f32, start_seg: usize) void {
        const id = self.spec.id;
        const mode = self.tx_mode;
        self.* = CarPhysics.init(id, start_x, start_y, start_z, start_yaw, start_seg, mode);
    }

    pub fn setCar(self: *CarPhysics, car_id: cars.CarId, start_x: f32, start_y: f32, start_z: f32, start_yaw: f32, start_seg: usize) void {
        const mode = self.tx_mode;
        self.* = CarPhysics.init(car_id, start_x, start_y, start_z, start_yaw, start_seg, mode);
    }

    pub fn toggleTransmission(self: *CarPhysics) void {
        self.tx_mode = if (self.tx_mode == .auto) .manual else .auto;
        if (self.tx_mode == .auto and self.gear == 0) {
            self.gear = 1;
        }
    }

    pub fn shiftUp(self: *CarPhysics) void {
        const max_g: i8 = @intCast(self.spec.num_gears);
        if (self.gear < max_g) {
            self.gear += 1;
            self.shift_cooldown = 0.14;
            if (self.gear >= 1) {
                // Brief clutch-kick impulse when power-shifting
                self.clutch_kick_timer = 0.12;
            }
        }
    }

    pub fn shiftDown(self: *CarPhysics) void {
        if (self.gear > -1) {
            if (self.gear == 0 and self.v_lon > 3.0) return;
            if (self.gear == 1 and self.v_lon > 3.0) {
                self.gear = 0;
            } else {
                self.gear -= 1;
            }
            self.shift_cooldown = 0.14;
            // Realistic heel-toe rev match + shift-lock exhaust pop!
            if (self.gear >= 1 and self.speed_ms > 5.0) {
                self.rpm = math.clamp(self.rpm + 1500.0, self.spec.idle_rpm, self.spec.redline_rpm);
                self.backfire_timer = 0.16;
                self.clutch_kick_timer = 0.18;
            }
        }
    }

    /// Run full frame physics using 240 Hz fixed substeps for rock-solid tire stability.
    pub fn step(self: *CarPhysics, dt_frame: f32, input: ControlInput, track: *const Track) void {
        const clamped_dt = math.clamp(dt_frame, 0.001, 0.05);

        if (self.tx_mode == .manual) {
            if (input.shift_up_pressed) self.shiftUp();
            if (input.shift_down_pressed) self.shiftDown();
        }

        const substeps: usize = 4;
        const dt = clamped_dt / @as(f32, @floatFromInt(substeps));
        for (0..substeps) |_| {
            self.stepSub(dt, input, track);
        }
    }

    fn currentGearRatio(self: *const CarPhysics) f32 {
        if (self.gear == 0) return 0.0;
        if (self.gear < 0) return self.spec.reverse_ratio;
        const idx: usize = @intCast(self.gear - 1);
        return self.spec.gear_ratios[@min(idx, 5)];
    }

    /// Pacejka Magic Formula lateral grip curve (normalized by Fz).
    inline fn pacejkaLat(slip_rad: f32, stiffness_b: f32, shape_c: f32, peak_mu: f32, curvature_e: f32) f32 {
        const bx = stiffness_b * slip_rad;
        return peak_mu * @sin(shape_c * std.math.atan(bx - curvature_e * (bx - std.math.atan(bx))));
    }

    fn stepSub(self: *CarPhysics, dt: f32, input: ControlInput, track: *const Track) void {
        const sp = self.spec;
        const g: f32 = 9.81;

        self.shift_cooldown = @max(0.0, self.shift_cooldown - dt);
        self.backfire_timer = @max(0.0, self.backfire_timer - dt);
        self.clutch_kick_timer = @max(0.0, self.clutch_kick_timer - dt);
        self.wall_scrape = @max(0.0, self.wall_scrape - dt);

        // Local frame basis vectors
        const sy = @sin(self.yaw);
        const cy = @cos(self.yaw);
        const fwd = Vec2.init(sy, cy);
        const right = Vec2.init(-cy, sy);

        const vel = Vec2.init(self.vx, self.vz);
        const v_lon = vel.dot(fwd);
        const v_lat = vel.dot(right);
        const speed = vel.len();
        self.v_lon = v_lon;
        self.v_lat = v_lat;
        self.speed_ms = speed;
        self.speed_kmh = speed * 3.6;

        // Track surface query
        const tq = track.queryNear(self.x, self.z, self.track_seg_hint);
        self.track_seg_hint = tq.segment_idx;
        self.y = tq.elevation;
        self.in_gutter = tq.in_gutter;
        self.off_track = !tq.on_asphalt and !tq.in_gutter;
        const surface_grip: f32 = if (self.off_track) 0.78 else if (self.in_gutter) 1.12 else 1.0;

        // Smooth road slope along car heading
        const heading_dot = fwd.dot(tq.tangent);
        const target_road_pitch = std.math.atan(tq.slope * heading_dot);
        self.road_pitch = math.lerp(self.road_pitch, target_road_pitch, math.clamp(12.0 * dt, 0.0, 1.0));

        // Body slip angle (beta)
        const beta = if (speed > 2.2) std.math.atan2(v_lat, @max(@abs(v_lon), 0.5)) else 0.0;
        self.drift_angle_deg = if (v_lon > 1.5 and speed > 3.5) beta * math.RAD2DEG else 0.0;

        // ============================================================
        // 1. AUTOMATIC / MANUAL GEARBOX & PEDAL INTERPRETATION
        // ============================================================
        var throttle = math.clamp(input.throttle, 0.0, 1.0);
        var brake = math.clamp(input.brake, 0.0, 1.0);

        if (self.tx_mode == .auto) {
            if (self.gear >= 1 and v_lon < 0.8 and brake > 0.25 and throttle < 0.1) {
                self.gear = -1;
            } else if (self.gear == -1 and v_lon > -0.8 and throttle > 0.15) {
                self.gear = 1;
            }
            if (self.gear == -1) {
                const rev_drive = brake;
                const rev_stop = throttle;
                throttle = rev_drive;
                brake = rev_stop;
            } else if (self.shift_cooldown <= 0.0) {
                const abs_drift = @abs(self.drift_angle_deg);
                const max_g: i8 = @intCast(sp.num_gears);
                const gear_vmax = sp.maxSpeedForGear(self.gear);
                // Shift up right before redline ceiling (holds slightly longer during drifts)
                const up_speed_frac: f32 = if (abs_drift > 15.0) 0.96 else 0.93;
                const down_rpm_ratio: f32 = if (abs_drift > 15.0) 0.48 else 0.40;

                if (self.gear < max_g and (self.rpm > sp.redline_rpm * 0.94 or v_lon > gear_vmax * up_speed_frac) and throttle > 0.35 and !input.handbrake) {
                    self.gear += 1;
                    self.shift_cooldown = 0.32;
                } else if (self.gear > 1 and self.rpm < sp.redline_rpm * down_rpm_ratio) {
                    self.gear -= 1;
                    self.shift_cooldown = 0.28;
                    if (speed > 8.0) self.backfire_timer = 0.12;
                }
            }
        }
        self.brake_light = brake > 0.12 or input.handbrake;

        // ============================================================
        // 2. STEERING WITH SLIP-AWARE DRIFT KNUCKLE & CASTER SELF-ALIGN
        // ============================================================
        const max_steer = sp.max_steer_deg * math.DEG2RAD;
        const counter_side = (input.steer * beta) > 0.0;
        // Normal driving turn-in angle stays sharp and progressive; deep 62-64 deg lock unlocks during counter-steer!
        const turn_in_cap = math.clamp((29.0 - speed * 0.18) * math.DEG2RAD, 15.0 * math.DEG2RAD, 30.0 * math.DEG2RAD);
        const eff_max_steer = if (counter_side)
            math.clamp(@abs(beta) + 26.0 * math.DEG2RAD, turn_in_cap, max_steer)
        else
            turn_in_cap;

        var target_steer = input.steer * eff_max_steer;
        // Authentic caster self-aligning torque: when sliding, front wheels naturally want to point where you're going (+beta)
        if (v_lon > 3.5 and @abs(beta) > 0.10 and self.rear_slide_state > 0.15) {
            const caster_angle = math.clamp(beta * 0.92, -max_steer * 0.95, max_steer * 0.95);
            const user_authority = math.clamp(@abs(input.steer), 0.0, 1.0);
            const blend = (1.0 - user_authority * 0.82) * math.smoothstep(3.5, 9.0, v_lon) * self.rear_slide_state;
            target_steer = math.lerp(target_steer, caster_angle, blend);
        }

        const sens = math.clamp(input.steer_sensitivity, 0.35, 2.2);
        const steer_rate = sp.steer_speed * sens * (if (@abs(input.steer) > 0.1) @as(f32, 1.18) else @as(f32, 0.90));
        self.steer_angle = math.moveTowards(self.steer_angle, target_steer, steer_rate * dt);

        // ============================================================
        // 3. 4-WHEEL VERTICAL WEIGHT TRANSFER
        // ============================================================
        const total_weight = sp.mass_kg * g;
        const static_front = total_weight * (sp.rear_axle_dist / sp.wheelbase);
        const static_rear = total_weight * (sp.front_axle_dist / sp.wheelbase);

        // Strong authentic weight transfer under braking (loads front tires & unloads rear -> trail-brake entry!)
        const brake_transfer_boost: f32 = if (brake > 0.05 and v_lon > 4.0) brake * total_weight * 0.12 else 0.0;
        const long_transfer = math.clamp(sp.mass_kg * self.accel_lon * (sp.cg_height / sp.wheelbase) - brake_transfer_boost, -total_weight * 0.32, total_weight * 0.30);
        const fz_front = math.clamp(static_front - long_transfer, total_weight * 0.22, total_weight * 0.78);
        const fz_rear = math.clamp(static_rear + long_transfer, total_weight * 0.22, total_weight * 0.78);
        self.fz_front = fz_front;
        self.fz_rear = fz_rear;

        // ============================================================
        // 4. MECHANICAL GEARBOX, HARD REV-LIMITER CEILING & TURBO ENGINE
        // ============================================================
        const gear_ratio = self.currentGearRatio();
        const total_ratio = gear_ratio * sp.final_drive;
        const gear_vmax = sp.maxSpeedForGear(self.gear); // EXACT physical top speed of current gear!
        const gear_dir: f32 = if (self.gear < 0) -1.0 else 1.0;

        // Hard mechanical rev limiter when RPM hits redline OR road speed reaches gear ceiling!
        const at_gear_ceiling = (self.gear != 0) and ((v_lon * gear_dir) >= (gear_vmax * 0.992));
        if (self.rpm >= sp.redline_rpm - 15.0 or at_gear_ceiling) {
            self.rev_limiter_timer += dt;
            // Crisp fuel-cut limiter: cuts power cleanly at ceiling so car CANNOT exceed gear top speed!
            self.rev_limiter_active = at_gear_ceiling or (@rem(self.rev_limiter_timer, 0.072) < 0.044);
            if (throttle > 0.45 and @rem(self.rev_limiter_timer, 0.072) < 0.025) {
                self.backfire_timer = 0.07;
            }
        } else {
            self.rev_limiter_timer = 0.0;
            self.rev_limiter_active = false;
        }

        const eff_throttle = if (self.rev_limiter_active) @as(f32, 0.0) else throttle;

        // Turbo spool simulation (requires real RPM > 2600 to build boost — wrong gear bogs!)
        const spool_target = if (eff_throttle > 0.20 and self.rpm > 2500.0)
            sp.max_boost_bar * eff_throttle * math.smoothstep(2400.0, 4600.0, self.rpm)
        else
            0.0;
        const spool_rate = if (spool_target > self.boost_bar) sp.turbo_spool_rate else sp.turbo_spool_rate * 2.8;
        const prev_boost = self.boost_bar;
        self.boost_bar = math.moveTowards(self.boost_bar, spool_target, spool_rate * dt);
        if (prev_boost > 0.55 and throttle < 0.08 and self.rpm > 4400.0 and self.backfire_timer <= 0.0) {
            self.backfire_timer = 0.14;
        }

        const eng_torque = sp.engineTorque(self.rpm, self.boost_bar) * eff_throttle;
        const rpm_norm = math.clamp((self.rpm - sp.idle_rpm) / (sp.redline_rpm - sp.idle_rpm), 0.0, 1.0);
        const eng_brake = sp.engine_brake_nm * (1.0 - eff_throttle) * (0.25 + 0.75 * rpm_norm);

        var fx_rear_drive: f32 = 0.0;
        var shift_lock_intensity: f32 = 0.0;
        const wheel_v_rear = v_lon / sp.wheel_radius;

        if (self.gear == 0 or input.handbrake) {
            // Clutch depressed on Neutral or Handbrake pull
            const target_free_rpm = sp.idle_rpm + (sp.redline_rpm - sp.idle_rpm) * eff_throttle * 0.97;
            const rev_rate: f32 = if (target_free_rpm > self.rpm) 7800.0 else 3800.0;
            self.rpm = math.moveTowards(self.rpm, target_free_rpm, rev_rate * dt);
            if (input.handbrake) {
                self.rear_omega = math.moveTowards(self.rear_omega, 0.0, sp.handbrake_lock_rate * @max(@abs(self.rear_omega), 18.0) * dt);
            } else {
                self.rear_omega = math.lerp(self.rear_omega, wheel_v_rear, math.clamp(12.0 * dt, 0.0, 1.0));
            }
        } else {
            // Clutch kick bonus only briefly on shift
            const kick_mult: f32 = if (self.clutch_kick_timer > 0.0 and eff_throttle > 0.5) 1.28 else 1.0;
            const net_eng_torque = (eng_torque * kick_mult) - eng_brake;
            const wheel_torque = net_eng_torque * total_ratio * 0.90;
            fx_rear_drive = wheel_torque / sp.wheel_radius;

            // HARD MECHANICAL GEAR SPEED LIMIT WALL!
            // If car speed exceeds current gear's redline speed (e.g. staying in 1st gear or downshifting from 4th->2nd),
            // mechanical engine compression braking sharply resists overspeeding!
            const overspeed = (v_lon * gear_dir) - gear_vmax;
            if (overspeed > -0.35) {
                // Softly taper remaining positive drive to ZERO right at gear_vmax!
                const taper = math.clamp((-overspeed) / 0.35, 0.0, 1.0);
                if (fx_rear_drive * gear_dir > 0.0) {
                    fx_rear_drive *= taper;
                }
            }
            if (overspeed > 0.0) {
                // Strong mechanical over-rev compression wall (caps gear top speed & enables shift-lock!)
                const over_rev_force = math.clamp(overspeed * 4200.0 + 1800.0, 0.0, 13500.0);
                fx_rear_drive -= gear_dir * over_rev_force;
                shift_lock_intensity = math.clamp(overspeed / 7.0, 0.0, 1.0);
            }

            // Rear axle rotational dynamics
            const rear_static_fx = fz_rear * sp.rear_grip * surface_grip;
            const clamped_fx = math.clamp(fx_rear_drive, -rear_static_fx * 1.35, rear_static_fx * 1.35);
            const excess_torque = (fx_rear_drive - clamped_fx) * sp.wheel_radius;

            const rear_inertia: f32 = 1.65;
            const coupling_k: f32 = math.lerp(28.0, 14.0, self.rear_slide_state);
            const ground_coupling = (wheel_v_rear - self.rear_omega) * coupling_k;
            self.rear_omega += (excess_torque / rear_inertia + ground_coupling) * dt;

            // Strictly clamp rear axle speed to current gear's redline angular velocity!
            const max_wheel_omega = (sp.redline_rpm * 1.015 * math.TAU / 60.0) / @max(@abs(total_ratio), 0.5);
            self.rear_omega = math.clamp(self.rear_omega, -max_wheel_omega, max_wheel_omega);

            // Derive REAL mechanical RPM from rear wheel speed!
            // Clutch slip ONLY applies in 1st or Reverse at launch (< 5.5 m/s),
            // so starting in 3rd/4th/5th genuinely bogs RPM down low!
            const driven_rpm = @abs(self.rear_omega * total_ratio) * (60.0 / math.TAU);
            const is_launch_gear = (self.gear == 1 or self.gear == -1);
            const launch_slip_rpm = if (is_launch_gear and speed < 5.5 and throttle > 0.15)
                sp.idle_rpm + throttle * 2700.0
            else
                sp.idle_rpm;
            const target_rpm = math.clamp(@max(driven_rpm, launch_slip_rpm), sp.idle_rpm, sp.redline_rpm);
            // Crisp rev-limiter needle bounce visually at redline
            const bounce = if (self.rev_limiter_active and throttle > 0.3) -(@rem(self.rev_limiter_timer, 0.072) * 3200.0) else 0.0;
            self.rpm = math.lerp(self.rpm, math.clamp(target_rpm + bounce, sp.idle_rpm, sp.redline_rpm), math.clamp(28.0 * dt, 0.0, 1.0));
        }

        // ============================================================
        // 5. AUTHENTIC DRIFT INITIATION & TIRE PHYSICS (BRAKE / E-BRAKE / SPIN!)
        // ============================================================
        const v_denom = @max(@abs(v_lon), 2.0);
        const dir_sign: f32 = if (v_lon >= -0.2) 1.0 else -1.0;

        // Front & Rear slip angles
        const v_lat_f = v_lat + self.omega_right * sp.front_axle_dist;
        const v_lat_r = v_lat - self.omega_right * sp.rear_axle_dist;

        const alpha_f = std.math.atan2(v_lat_f, v_denom) - self.steer_angle * dir_sign;
        const alpha_r = std.math.atan2(v_lat_r, v_denom);

        // Foot brake (62% front, 38% rear bias -> authentic trail-braking!)
        var fx_front_brake: f32 = 0.0;
        var fx_rear_brake: f32 = 0.0;
        if (brake > 0.01 and @abs(v_lon) > 0.15) {
            const brake_dir = -math.sign(v_lon);
            fx_front_brake = brake_dir * brake * sp.brake_force_n * 0.62;
            fx_rear_brake = brake_dir * brake * sp.brake_force_n * 0.38;
        }

        // Hydraulic handbrake longitudinal drag (locks rear wheels cleanly without killing all forward speed!)
        var hb_drag: f32 = 0.0;
        if (input.handbrake and speed > 0.5) {
            hb_drag = -math.sign(v_lon) * fz_rear * 0.48 * surface_grip;
        }

        // Measure GENUINE rear traction breakaway triggers!
        const rear_wheel_speed = self.rear_omega * sp.wheel_radius;
        const wheelspin_delta = @abs(rear_wheel_speed - v_lon);
        const rear_static_cap = fz_rear * sp.rear_grip * surface_grip;

        // Trigger A: Hydraulic Handbrake pull at speed
        const trigger_hb: f32 = if (input.handbrake and speed > 4.0) 1.0 else 0.0;

        // Trigger B: Trail-Braking / Brake-Induced Weight Transfer while turning!
        const steer_mag = @abs(self.steer_angle) / (28.0 * math.DEG2RAD);
        const trigger_trailbrake: f32 = if (brake > 0.18 and speed > 6.5 and steer_mag > 0.22)
            math.clamp(brake * math.clamp(steer_mag, 0.0, 1.3) * 1.15, 0.0, 1.0)
        else
            0.0;

        // Trigger C: Shift-Lock (aggressive downshift locking rear axle)
        const trigger_shiftlock: f32 = if (shift_lock_intensity > 0.20 and steer_mag > 0.20)
            math.clamp(shift_lock_intensity * 1.1, 0.0, 1.0)
        else
            0.0;

        // Trigger D: Genuine High-Torque Wheelspin Breakaway (only when drive force ACTUALLY exceeds static rear tire limit!)
        // In normal cruising or mid-high gears, drive_excess is 0.0 -> rear tires STAY PLANTED!
        const drive_excess = @max(0.0, @abs(fx_rear_drive) - rear_static_cap * 0.96) / @max(rear_static_cap * 0.55, 100.0);
        const trigger_power_over: f32 = if (eff_throttle > 0.78 and drive_excess > 0.08 and steer_mag > 0.45 and speed > 4.5)
            math.clamp(drive_excess * 0.95, 0.0, 0.95)
        else
            0.0;

        const init_trigger = @max(@max(trigger_hb, trigger_trailbrake), @max(trigger_shiftlock, trigger_power_over));

        // Sustain condition: once rear traction is ALREADY broken, staying on throttle (or holding real slip angle > 10 deg)
        // keeps the tires in smooth kinetic sliding mode; lifting throttle lets them hook back up cleanly!
        const abs_beta_deg = @abs(beta) * math.RAD2DEG;
        const sustain_slide = (self.rear_slide_state > 0.22) and (speed > 5.0) and (abs_beta_deg > 9.5) and (eff_throttle > 0.28 or brake > 0.20 or input.handbrake);

        if (init_trigger > self.rear_slide_state) {
            // Fast breakaway when you hit brake/e-brake/clutch-kick
            const break_rate: f32 = if (input.handbrake) 18.0 else 9.5;
            self.rear_slide_state = math.moveTowards(self.rear_slide_state, init_trigger, break_rate * dt);
        } else if (sustain_slide) {
            // Modulate kinetic slide smoothly with throttle & angle (throttle deepens, lifting recovers!)
            const target_sustain = math.clamp(0.45 + eff_throttle * 0.48 + math.clamp((abs_beta_deg - 12.0) / 45.0, 0.0, 0.22), 0.35, 0.96);
            self.rear_slide_state = math.lerp(self.rear_slide_state, target_sustain, math.clamp(7.0 * dt, 0.0, 1.0));
        } else {
            // Recover smoothly back to planted static grip!
            const rec_rate: f32 = if (eff_throttle < 0.15) 6.5 else 3.8;
            self.rear_slide_state = math.moveTowards(self.rear_slide_state, 0.0, rec_rate * dt);
        }

        // Front tire lateral force (planted, crisp turn-in & strong counter-steer authority!)
        const front_mu_eff = sp.front_grip * surface_grip * (1.0 - brake * 0.08);
        const fy_front_raw = -fz_front * pacejkaLat(alpha_f, sp.front_stiffness, 1.35, front_mu_eff, 0.20);

        // Rear tire lateral force:
        // - Static grip (rear_slide_state == 0): mu = sp.rear_grip (1.28) -> PLANTED GRIP CORNERING!
        // - Handbrake lock: drops to 0.28 -> instant clean drift initiation!
        // - Kinetic drift slide: blends smoothly to sp.rear_drift_mu (0.84) modulated by throttle power-slide!
        const slide_mu_base = math.lerp(sp.rear_grip, sp.rear_drift_mu, self.rear_slide_state);
        const throttle_mod = 1.0 - (self.rear_slide_state * eff_throttle * 0.26);
        const hb_mod: f32 = if (input.handbrake and speed > 3.0) 0.26 else 1.0;
        const rear_mu_eff = slide_mu_base * surface_grip * math.clamp(throttle_mod * hb_mod, 0.24, 1.0);
        const rear_b_eff = math.lerp(sp.rear_stiffness, 4.6, self.rear_slide_state);
        const fy_rear_raw = -fz_rear * pacejkaLat(alpha_r, rear_b_eff, 1.28, rear_mu_eff, 0.42);

        // Longitudinal rear force (strong crisp acceleration in grip AND strong forward drive while drifting!)
        const rear_fx_cap = fz_rear * sp.rear_grip * surface_grip * 1.45;
        const fx_rear_actual = math.clamp(fx_rear_drive + fx_rear_brake + hb_drag, -rear_fx_cap * 1.15, rear_fx_cap);

        // Realistic aerodynamic drag & rolling resistance (tuned for authentic 240-265 km/h top speed!)
        const aero_drag = -0.22 * v_lon * @abs(v_lon);
        const roll_resist = -0.011 * total_weight * math.clamp(v_lon, -1.0, 1.0) * (if (self.off_track) @as(f32, 3.2) else @as(f32, 1.0));

        // Combine local forces (minimal artificial front-tire scrub so drifts carry real speed!)
        const cos_s = @cos(self.steer_angle);
        const sin_s = @sin(self.steer_angle);
        const gravity_lon = -sp.mass_kg * g * (tq.slope * heading_dot) * 0.85;

        const fx_total = fx_rear_actual + fx_front_brake * cos_s - fy_front_raw * sin_s * 0.14 + aero_drag + roll_resist + gravity_lon;
        const fy_total = fy_rear_raw + fy_front_raw * cos_s + fx_front_brake * sin_s * 0.5;

        // Yaw torque around vertical axis (+omega_right = turning RIGHT)
        var yaw_torque = (fy_front_raw * cos_s) * sp.front_axle_dist - fy_rear_raw * sp.rear_axle_dist;

        // Progressive drift yaw stabilization (prevents twitchy spinouts above 52 deg while keeping entries razor-sharp!)
        const over_angle = @max(0.0, abs_beta_deg - 48.0);
        const spin_guard = if (over_angle > 0.0 and v_lon > 4.0) -math.sign(beta) * over_angle * 85.0 else 0.0;
        const yaw_damp = -self.omega_right * (240.0 + speed * 11.5);
        yaw_torque += yaw_damp + spin_guard;

        // Integrate local accelerations -> world velocities
        const ax_local = fx_total / sp.mass_kg;
        const ay_local = fy_total / sp.mass_kg;
        self.accel_lon = math.lerp(self.accel_lon, ax_local, math.clamp(16.0 * dt, 0.0, 1.0));
        self.accel_lat = math.lerp(self.accel_lat, ay_local, math.clamp(16.0 * dt, 0.0, 1.0));

        const ax_world = fwd.x * ax_local + right.x * ay_local;
        const az_world = fwd.y * ax_local + right.y * ay_local;

        self.vx += ax_world * dt;
        self.vz += az_world * dt;
        self.omega_right += (yaw_torque / sp.yaw_inertia) * dt;

        // Clean low-speed resting stop
        if (speed < 0.7 and throttle < 0.05 and (brake > 0.05 or input.handbrake or speed < 0.25)) {
            const stop_damp = @exp(-12.0 * dt);
            self.vx *= stop_damp;
            self.vz *= stop_damp;
            self.omega_right *= stop_damp;
        }

        // Integrate position & heading
        self.x += self.vx * dt;
        self.z += self.vz * dt;
        self.yaw = math.wrapAngle(self.yaw - self.omega_right * dt);

        // ============================================================
        // 6. TRACK BARRIER / WALL-TAP COLLISION
        // ============================================================
        const tq_after = track.queryNear(self.x, self.z, self.track_seg_hint);
        self.track_seg_hint = tq_after.segment_idx;
        self.y = tq_after.elevation;
        if (tq_after.hit_wall) {
            self.x += tq_after.wall_normal.x * tq_after.penetration;
            self.z += tq_after.wall_normal.y * tq_after.penetration;

            const vn = self.vx * tq_after.wall_normal.x + self.vz * tq_after.wall_normal.y;
            if (vn < 0.0) {
                self.vx -= tq_after.wall_normal.x * vn * 1.22;
                self.vz -= tq_after.wall_normal.y * vn * 1.22;
                self.vx *= 0.89;
                self.vz *= 0.89;
                self.omega_right *= 0.55;
                self.wall_scrape = 0.25;
            }
        }

        // ============================================================
        // 7. VISUAL SUSPENSION BODY ROLL/PITCH & WHEEL SPIN TELEMETRY
        // ============================================================
        const target_pitch = math.clamp(self.accel_lon * 0.0068, -0.065, 0.065);
        const target_roll = math.clamp(-self.accel_lat * 0.0082, -0.095, 0.095);

        const k_spring: f32 = 95.0;
        const c_damp: f32 = 13.5;
        self.pitch_vel += ((target_pitch - self.body_pitch) * k_spring - self.pitch_vel * c_damp) * dt;
        self.roll_vel += ((target_roll - self.body_roll) * k_spring - self.roll_vel * c_damp) * dt;
        self.body_pitch += self.pitch_vel * dt;
        self.body_roll += self.roll_vel * dt;

        self.front_wheel_spin = @rem(self.front_wheel_spin + (v_lon / sp.wheel_radius) * dt, math.TAU);
        self.rear_wheel_spin = @rem(self.rear_wheel_spin + self.rear_omega * dt, math.TAU);

        // Telemetry for tire smoke, skidmarks & drift scoring
        const lat_slip_norm = math.clamp((@abs(alpha_r) - 0.16) / 0.50, 0.0, 1.0);
        const spin_norm = math.clamp(wheelspin_delta / @max(speed + 3.0, 7.0), 0.0, 1.0);
        self.rear_slip = if (speed > 2.5 or wheelspin_delta > 3.5)
            math.clamp(@max(lat_slip_norm * (0.35 + 0.65 * self.rear_slide_state), @max(spin_norm, trigger_hb)), 0.0, 1.0)
        else
            0.0;
        self.front_slip = if (speed > 2.5)
            math.clamp((@abs(alpha_f) - 0.22) / 0.60, 0.0, 1.0)
        else
            0.0;

        const abs_ang = @abs(self.drift_angle_deg);
        self.is_drifting = (self.speed_kmh > 22.0) and (abs_ang >= 12.0) and (abs_ang <= 82.0) and (self.v_lon > 2.5) and (self.rear_slide_state > 0.20);
    }
};

test "gears have real mechanical speed limits and distinct acceleration power" {
    const tr = Track.init();
    const p = tr.points[25];
    const yaw = std.math.atan2(p.tangent.x, p.tangent.y);

    // Helper: tiny lane-centering steer so our longitudinal test stays off guardrails on curved touge!
    const followSteer = struct {
        fn calc(c: *const CarPhysics, t: *const Track) f32 {
            const q = t.queryNear(c.x, c.z, c.track_seg_hint);
            const road_yaw = std.math.atan2(q.tangent.x, q.tangent.y);
            const yaw_err = math.wrapAngle(c.yaw - road_yaw); // + = pointing left of road -> steer right (+)
            return math.clamp(yaw_err * 1.4 - q.lateral_offset * 0.08, -0.35, 0.35);
        }
    }.calc;

    // 1. Manual 1st gear MUST cap strictly at 1st-gear redline (~65 km/h) and NOT exceed 70 km/h!
    var car1 = CarPhysics.init(.s15_vipera, p.pos.x, p.y, p.pos.y, yaw, 25, .manual);
    for (0..220) |_| {
        car1.step(1.0 / 60.0, .{ .throttle = 1.0, .steer = followSteer(&car1, &tr) }, &tr);
    }
    try std.testing.expectEqual(@as(i8, 1), car1.gear);
    try std.testing.expect(car1.speed_kmh > 60.0 and car1.speed_kmh < 69.0);
    try std.testing.expect(car1.rev_limiter_active);

    // 2. Shifting 1st -> 2nd immediately pulls past 65 km/h and caps strictly near 2nd-gear redline (~103.6 km/h)!
    car1.step(1.0 / 60.0, .{ .throttle = 1.0, .shift_up_pressed = true, .steer = followSteer(&car1, &tr) }, &tr);
    try std.testing.expectEqual(@as(i8, 2), car1.gear);
    for (0..105) |_| {
        car1.step(1.0 / 60.0, .{ .throttle = 1.0, .steer = followSteer(&car1, &tr) }, &tr);
    }
    try std.testing.expect(car1.speed_kmh > 99.0 and car1.speed_kmh < 107.0);
    try std.testing.expect(car1.rev_limiter_active);

    // 3. Starting in 4th gear bogs down and accelerates MUCH slower than 1st gear!
    var car_g1 = CarPhysics.init(.s15_vipera, p.pos.x, p.y, p.pos.y, yaw, 25, .manual);
    var car_g4 = CarPhysics.init(.s15_vipera, p.pos.x, p.y, p.pos.y, yaw, 25, .manual);
    car_g4.gear = 4;
    for (0..120) |_| { // 2.0 seconds
        car_g1.step(1.0 / 60.0, .{ .throttle = 1.0, .steer = followSteer(&car_g1, &tr) }, &tr);
        car_g4.step(1.0 / 60.0, .{ .throttle = 1.0, .steer = followSteer(&car_g4, &tr) }, &tr);
    }
    try std.testing.expect(car_g1.speed_kmh > car_g4.speed_kmh + 25.0);
}

test "normal turning grips cleanly without drifting; brake or handbrake initiates real drift" {
    const tr = Track.init();
    const p = tr.points[65];
    const yaw = std.math.atan2(p.tangent.x, p.tangent.y);

    // A. Normal cruising turn WITHOUT braking or handbrake stays planted (NO passive drift!)
    var grip_car = CarPhysics.init(.s15_vipera, p.pos.x, p.y, p.pos.y, yaw, 65, .auto);
    for (0..90) |_| {
        grip_car.step(1.0 / 60.0, .{ .throttle = 0.85 }, &tr);
    }
    var max_grip_angle: f32 = 0.0;
    for (0..45) |_| {
        grip_car.step(1.0 / 60.0, .{ .steer = 0.55, .throttle = 0.55 }, &tr);
        max_grip_angle = @max(max_grip_angle, @abs(grip_car.drift_angle_deg));
    }
    try std.testing.expect(!grip_car.is_drifting);
    try std.testing.expect(max_grip_angle < 11.0);

    // B. Trail-braking (Brake + Steer) initiates real drift on both cars!
    for ([_]cars.CarId{ .s15_vipera, .s13_kaze }) |cid| {
        var car = CarPhysics.init(cid, p.pos.x, p.y, p.pos.y, yaw, 65, .auto);
        for (0..115) |_| {
            car.step(1.0 / 60.0, .{ .throttle = 1.0 }, &tr);
        }
        // Trail-brake entry into right corner
        for (0..26) |_| {
            car.step(1.0 / 60.0, .{ .steer = 0.95, .brake = 0.85 }, &tr);
        }
        // Power out with counter-steer
        var max_angle: f32 = 0.0;
        var saw_drift = false;
        for (0..65) |_| {
            car.step(1.0 / 60.0, .{ .steer = -0.30, .throttle = 0.95 }, &tr);
            max_angle = @max(max_angle, @abs(car.drift_angle_deg));
            if (car.is_drifting) saw_drift = true;
        }
        try std.testing.expect(saw_drift);
        try std.testing.expect(max_angle > 16.0);
    }

    // C. Handbrake entry ALSO initiates crisp controllable drift!
    var hb_car = CarPhysics.init(.s13_kaze, p.pos.x, p.y, p.pos.y, yaw, 65, .auto);
    for (0..110) |_| {
        hb_car.step(1.0 / 60.0, .{ .throttle = 1.0 }, &tr);
    }
    for (0..20) |_| {
        hb_car.step(1.0 / 60.0, .{ .steer = 1.0, .handbrake = true }, &tr);
    }
    var hb_drifted = false;
    for (0..55) |_| {
        hb_car.step(1.0 / 60.0, .{ .steer = -0.35, .throttle = 0.95 }, &tr);
        if (hb_car.is_drifting) hb_drifted = true;
    }
    try std.testing.expect(hb_drifted);
}
