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

    rpm: f32 = 900.0,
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
    wall_scrape: f32 = 0.0, // >0 on recent wall tap
    brake_light: bool = false,

    // Wheel vertical loads (N) for telemetry/debug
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
            self.shift_cooldown = 0.12;
            if (self.gear >= 1) {
                self.clutch_kick_timer = 0.14;
            }
        }
    }

    pub fn shiftDown(self: *CarPhysics) void {
        if (self.gear > -1) {
            // Prevent dropping into Reverse while moving forward fast
            if (self.gear == 0 and self.v_lon > 3.0) return;
            if (self.gear == 1 and self.v_lon > 3.0) {
                self.gear = 0; // Neutral if coasting forward
            } else {
                self.gear -= 1;
            }
            self.shift_cooldown = 0.12;
            // Realistic heel-toe rev match + turbo exhaust pop!
            if (self.gear >= 1 and self.speed_ms > 5.0) {
                self.rpm = math.clamp(self.rpm + 1350.0, self.spec.idle_rpm, self.spec.redline_rpm - 200.0);
                self.backfire_timer = 0.16;
                self.clutch_kick_timer = 0.16;
            }
        }
    }

    /// Run full frame physics using 240 Hz fixed substeps for rock-solid tire stability.
    pub fn step(self: *CarPhysics, dt_frame: f32, input: ControlInput, track: *const Track) void {
        const clamped_dt = math.clamp(dt_frame, 0.001, 0.05);

        // Handle discrete manual shift requests once per frame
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

        // Track surface query (using local segment hint so switchbacks never cross-jump!)
        const tq = track.queryNear(self.x, self.z, self.track_seg_hint);
        self.track_seg_hint = tq.segment_idx;
        self.y = tq.elevation;
        self.in_gutter = tq.in_gutter;
        self.off_track = !tq.on_asphalt and !tq.in_gutter;
        // Iconic Mount Haruna gutter technique: hooking inside gutter adds lateral rail bite!
        const surface_grip: f32 = if (self.off_track) 0.78 else if (self.in_gutter) 1.12 else 1.0;

        // Smooth road slope along car heading (downhill slope < 0 -> gravity pulls forward!)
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
            // Auto reverse engagement when stopped & holding brake
            if (self.gear >= 1 and v_lon < 0.8 and brake > 0.25 and throttle < 0.1) {
                self.gear = -1;
            } else if (self.gear == -1 and v_lon > -0.8 and throttle > 0.15) {
                self.gear = 1;
            }
            if (self.gear == -1) {
                // In AUTO reverse, brake pedal drives backward, throttle brakes to stop
                const rev_drive = brake;
                const rev_stop = throttle;
                throttle = rev_drive;
                brake = rev_stop;
            } else if (self.shift_cooldown <= 0.0) {
                const abs_drift = @abs(self.drift_angle_deg);
                // Drift-aware auto shifting: hold gear deeper during active drifts so we never bog mid-slide!
                const up_rpm_ratio: f32 = if (abs_drift > 14.0) 0.965 else 0.91;
                const down_rpm_ratio: f32 = if (abs_drift > 14.0) 0.44 else 0.36;
                const max_g: i8 = @intCast(sp.num_gears);

                if (self.gear < max_g and self.rpm > sp.redline_rpm * up_rpm_ratio and throttle > 0.35 and !input.handbrake) {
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
        // Real drift angle kits give 60° lock for COUNTER-STEERING into deep slides,
        // while turning in from straight stays near peak front-tire bite (~28-34°)
        // so tapping left/right never causes terminal front understeer!
        const counter_side = (input.steer * beta) > 0.0;
        const turn_in_cap = math.clamp((32.0 - speed * 0.22) * math.DEG2RAD, 18.0 * math.DEG2RAD, 34.0 * math.DEG2RAD);
        const eff_max_steer = if (counter_side)
            math.clamp(@abs(beta) + 26.0 * math.DEG2RAD, turn_in_cap, max_steer)
        else
            turn_in_cap;

        var target_steer = input.steer * eff_max_steer;
        // Realistic pneumatic trail & caster self-aligning torque:
        // When sliding forward (v_lon > 3.5), front wheels naturally align toward +beta (counter-steer)!
        if (v_lon > 3.5 and @abs(beta) > 0.08) {
            const caster_angle = math.clamp(beta * 0.88, -max_steer * 0.94, max_steer * 0.94);
            const user_authority = math.clamp(@abs(input.steer), 0.0, 1.0);
            const blend = (1.0 - user_authority * 0.85) * math.smoothstep(3.5, 8.5, v_lon);
            target_steer = math.lerp(target_steer, caster_angle, blend);
        }

        const sens = math.clamp(input.steer_sensitivity, 0.35, 2.2);
        const steer_rate = sp.steer_speed * sens * (if (@abs(input.steer) > 0.1) @as(f32, 1.15) else @as(f32, 0.85));
        self.steer_angle = math.moveTowards(self.steer_angle, target_steer, steer_rate * dt);

        // ============================================================
        // 3. 4-WHEEL VERTICAL WEIGHT TRANSFER
        // ============================================================
        const total_weight = sp.mass_kg * g;
        const static_front = total_weight * (sp.rear_axle_dist / sp.wheelbase);
        const static_rear = total_weight * (sp.front_axle_dist / sp.wheelbase);

        // Longitudinal weight transfer: braking loads front (+), accelerating loads rear (+)
        const long_transfer = math.clamp(sp.mass_kg * self.accel_lon * (sp.cg_height / sp.wheelbase), -total_weight * 0.28, total_weight * 0.28);
        const fz_front = math.clamp(static_front - long_transfer, total_weight * 0.22, total_weight * 0.78);
        const fz_rear = math.clamp(static_rear + long_transfer, total_weight * 0.22, total_weight * 0.78);
        self.fz_front = fz_front;
        self.fz_rear = fz_rear;

        // ============================================================
        // 4. ENGINE, TURBO SPOOL, REV LIMITER & RWD DRIVETRAIN
        // ============================================================
        const gear_ratio = self.currentGearRatio();
        const total_ratio = gear_ratio * sp.final_drive;

        // Rev limiter bounce (crisp 14 Hz fuel cut like real SR20DET!)
        if (self.rpm >= sp.redline_rpm) {
            self.rev_limiter_timer += dt;
            self.rev_limiter_active = @rem(self.rev_limiter_timer, 0.075) < 0.036;
            if (self.rev_limiter_active and throttle > 0.5) {
                self.backfire_timer = 0.08;
            }
        } else {
            self.rev_limiter_timer = 0.0;
            self.rev_limiter_active = false;
        }

        const eff_throttle = if (self.rev_limiter_active) @as(f32, 0.0) else throttle;

        // Turbo spool simulation (builds above 2600 RPM under load, dumps on liftoff!)
        const spool_target = if (eff_throttle > 0.25 and self.rpm > 2400.0)
            sp.max_boost_bar * eff_throttle * math.smoothstep(2200.0, 4400.0, self.rpm)
        else
            0.0;
        const spool_rate = if (spool_target > self.boost_bar) sp.turbo_spool_rate else sp.turbo_spool_rate * 2.6;
        const prev_boost = self.boost_bar;
        self.boost_bar = math.moveTowards(self.boost_bar, spool_target, spool_rate * dt);
        // Turbo blow-off valve & exhaust overrun pop when lifting from high boost!
        if (prev_boost > 0.55 and throttle < 0.08 and self.rpm > 4500.0 and self.backfire_timer <= 0.0) {
            self.backfire_timer = 0.14;
        }

        const eng_torque = sp.engineTorque(self.rpm, self.boost_bar) * eff_throttle;
        const eng_brake = sp.engine_brake_nm * (1.0 - throttle) * math.clamp((self.rpm - sp.idle_rpm) / (sp.redline_rpm - sp.idle_rpm), 0.0, 1.0);

        // Compute wheel drive torque & rear axle angular velocity
        var fx_rear_drive: f32 = 0.0;
        const wheel_v_rear = v_lon / sp.wheel_radius;

        if (self.gear == 0 or input.handbrake) {
            // Free-revving engine when in Neutral or pulling Handbrake (clutch depressed!)
            const target_free_rpm = sp.idle_rpm + (sp.redline_rpm - sp.idle_rpm) * eff_throttle * 0.98;
            const rev_rate: f32 = if (target_free_rpm > self.rpm) 7200.0 else 3600.0;
            self.rpm = math.moveTowards(self.rpm, target_free_rpm, rev_rate * dt);
            if (input.handbrake) {
                // Handbrake locks rear wheels sharply
                self.rear_omega = math.moveTowards(self.rear_omega, 0.0, sp.handbrake_lock_rate * @max(@abs(self.rear_omega), 15.0) * dt);
            } else {
                self.rear_omega = math.lerp(self.rear_omega, wheel_v_rear, math.clamp(12.0 * dt, 0.0, 1.0));
            }
        } else {
            // Clutch kick bonus right after shifting
            const kick_mult: f32 = if (self.clutch_kick_timer > 0.0 and eff_throttle > 0.5) 1.24 else 1.0;
            const net_eng_torque = (eng_torque * kick_mult) - eng_brake;
            const wheel_torque = net_eng_torque * total_ratio * 0.87; // 87% RWD drivetrain efficiency
            fx_rear_drive = wheel_torque / sp.wheel_radius;

            // Rear axle dynamics: wheel spins up faster than ground speed when drive torque > tire grip!
            const rear_max_fx = fz_rear * sp.rear_grip * surface_grip * 1.32;
            const clamped_fx = math.clamp(fx_rear_drive, -rear_max_fx, rear_max_fx);
            const excess_torque = (fx_rear_drive - clamped_fx) * sp.wheel_radius;

            // Rear rotational inertia (~1.9 kg*m^2 for 2 wheels + diff + driveshaft)
            const rear_inertia: f32 = 1.9;
            const ground_coupling = (wheel_v_rear - self.rear_omega) * 16.0;
            self.rear_omega += (excess_torque / rear_inertia + ground_coupling) * dt;

            // Clamp rear wheel spin to redline equivalent
            const max_wheel_omega = (sp.redline_rpm * 1.03 * math.TAU / 60.0) / @max(@abs(total_ratio), 0.5);
            self.rear_omega = math.clamp(self.rear_omega, -max_wheel_omega, max_wheel_omega);

            // Derive engine RPM from rear wheel speed + realistic clutch slip at launch
            const driven_rpm = @abs(self.rear_omega * total_ratio) * (60.0 / math.TAU);
            const launch_slip_rpm = if (speed < 6.0 and throttle > 0.2) sp.idle_rpm + throttle * 3100.0 else sp.idle_rpm;
            const target_rpm = math.clamp(@max(driven_rpm, launch_slip_rpm), sp.idle_rpm, sp.redline_rpm + 150.0);
            self.rpm = math.lerp(self.rpm, target_rpm, math.clamp(24.0 * dt, 0.0, 1.0));
        }

        // ============================================================
        // 5. TIRE FORCES: PACEJKA + COMBINED-SLIP FRICTION ELLIPSE
        // ============================================================
        const v_denom = @max(@abs(v_lon), 1.8);
        const dir_sign: f32 = if (v_lon >= -0.2) 1.0 else -1.0;

        // Front & Rear slip angles
        const v_lat_f = v_lat + self.omega_right * sp.front_axle_dist;
        const v_lat_r = v_lat - self.omega_right * sp.rear_axle_dist;

        const alpha_f = std.math.atan2(v_lat_f, v_denom) - self.steer_angle * dir_sign;
        const alpha_r = std.math.atan2(v_lat_r, v_denom);

        // Braking forces (65% front, 35% rear bias -> authentic trail-braking!)
        var fx_front_brake: f32 = 0.0;
        var fx_rear_brake: f32 = 0.0;
        if (brake > 0.01 and @abs(v_lon) > 0.15) {
            const brake_dir = -math.sign(v_lon);
            fx_front_brake = brake_dir * brake * sp.brake_force_n * 0.65;
            fx_rear_brake = brake_dir * brake * sp.brake_force_n * 0.35;
        }

        // Handbrake longitudinal drag + hydraulic lock rear lateral grip collapse!
        var hb_drag: f32 = 0.0;
        if (input.handbrake and speed > 0.5) {
            hb_drag = -math.sign(v_lon) * fz_rear * 0.42 * surface_grip;
        }

        // Rear longitudinal slip ratio (wheelspin under throttle OR hydraulic lock under handbrake)
        const rear_wheel_speed = self.rear_omega * sp.wheel_radius;
        const wheelspin_delta = @abs(rear_wheel_speed - v_lon);
        const drive_ratio = @abs(fx_rear_drive) / @max(fz_rear * sp.rear_grip * surface_grip, 100.0);
        const throttle_slip = math.clamp((drive_ratio - 0.38) * 1.15, 0.0, 0.94);
        const spin_slip = math.clamp(wheelspin_delta / @max(speed + 3.0, 7.0), 0.0, 1.0);
        const hb_slip: f32 = if (input.handbrake and speed > 2.0) 0.98 else 0.0;

        const rear_long_slip = @max(hb_slip, @max(throttle_slip, spin_slip));

        // Combined friction ellipse: longitudinal wheelspin or handbrake lock reduces rear lateral grip!
        // Under full handbrake lock, rear lateral grip drops to ~22% (authentic hydraulic e-brake entry).
        // Under heavy power-slide throttle, rear lateral grip modulates smoothly between 42% and 78%.
        const rear_lat_grip_factor = if (input.handbrake and speed > 2.0)
            @as(f32, 0.22)
        else
            math.clamp(@sqrt(@max(0.14, 1.0 - rear_long_slip * rear_long_slip * 0.86)), 0.38, 1.0);

        // Front tire lateral force (Pacejka)
        const front_mu_eff = sp.front_grip * surface_grip * (1.0 - brake * 0.14);
        const fy_front_raw = -fz_front * pacejkaLat(alpha_f, sp.front_stiffness, 1.35, front_mu_eff, 0.22);

        // Rear tire lateral force (Pacejka with drift compound & combined-slip factor!)
        const rear_mu_eff = sp.rear_grip * surface_grip * rear_lat_grip_factor;
        const fy_rear_raw = -fz_rear * pacejkaLat(alpha_r, sp.rear_stiffness, 1.25, rear_mu_eff, 0.50);

        // Limit rear drive force by tire capacity (boosted slightly for crisp 0-100 & power-oversteer!)
        const rear_fx_cap = fz_rear * sp.rear_grip * surface_grip * 1.32;
        const fx_rear_actual = math.clamp(fx_rear_drive + fx_rear_brake + hb_drag, -rear_fx_cap, rear_fx_cap);

        // Aerodynamic drag & rolling resistance
        const aero_drag = -0.30 * v_lon * @abs(v_lon);
        const roll_resist = -0.012 * total_weight * math.clamp(v_lon, -1.0, 1.0) * (if (self.off_track) @as(f32, 3.0) else @as(f32, 1.0));

        // Combine local forces (accounting for front wheel steer projection + touge gravity!)
        const cos_s = @cos(self.steer_angle);
        const sin_s = @sin(self.steer_angle);
        const gravity_lon = -sp.mass_kg * g * (tq.slope * heading_dot) * 0.85;

        const fx_total = fx_rear_actual + fx_front_brake * cos_s - fy_front_raw * sin_s * 0.32 + aero_drag + roll_resist + gravity_lon;
        const fy_total = fy_rear_raw + fy_front_raw * cos_s + fx_front_brake * sin_s;

        // Yaw torque around vertical axis (+omega_right = turning RIGHT)
        var yaw_torque = (fy_front_raw * cos_s) * sp.front_axle_dist - fy_rear_raw * sp.rear_axle_dist;

        // Subtle high-angle yaw damping (keeps 45-62 deg slides silky controllable without deadening initiation)
        const yaw_damp = -self.omega_right * (190.0 + speed * 9.5);
        yaw_torque += yaw_damp;

        // Integrate local accelerations -> world velocities
        const ax_local = fx_total / sp.mass_kg;
        const ay_local = fy_total / sp.mass_kg;
        self.accel_lon = math.lerp(self.accel_lon, ax_local, math.clamp(16.0 * dt, 0.0, 1.0));
        self.accel_lat = math.lerp(self.accel_lat, ay_local, math.clamp(16.0 * dt, 0.0, 1.0));

        // Convert local force acceleration to world frame
        const ax_world = fwd.x * ax_local + right.x * ay_local;
        const az_world = fwd.y * ax_local + right.y * ay_local;

        self.vx += ax_world * dt;
        self.vz += az_world * dt;
        self.omega_right += (yaw_torque / sp.yaw_inertia) * dt;

        // Clean low-speed resting stop (zero creeping when parked on a mountain hill!)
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
                // Elastic-sliding FR-Legends wall tap: bounce gently & scrub a bit of speed
                self.vx -= tq_after.wall_normal.x * vn * 1.25;
                self.vz -= tq_after.wall_normal.y * vn * 1.25;
                self.vx *= 0.88;
                self.vz *= 0.88;
                self.omega_right *= 0.55;
                self.wall_scrape = 0.25;
            }
        }

        // ============================================================
        // 7. VISUAL SUSPENSION BODY ROLL/PITCH & WHEEL SPIN TELEMETRY
        // ============================================================
        const target_pitch = math.clamp(self.accel_lon * 0.0068, -0.065, 0.065);
        const target_roll = math.clamp(-self.accel_lat * 0.0085, -0.095, 0.095);

        const k_spring: f32 = 95.0;
        const c_damp: f32 = 13.5;
        self.pitch_vel += ((target_pitch - self.body_pitch) * k_spring - self.pitch_vel * c_damp) * dt;
        self.roll_vel += ((target_roll - self.body_roll) * k_spring - self.roll_vel * c_damp) * dt;
        self.body_pitch += self.pitch_vel * dt;
        self.body_roll += self.roll_vel * dt;

        self.front_wheel_spin = @rem(self.front_wheel_spin + (v_lon / sp.wheel_radius) * dt, math.TAU);
        self.rear_wheel_spin = @rem(self.rear_wheel_spin + self.rear_omega * dt, math.TAU);

        // Telemetry for tire smoke, skidmarks & drift scoring
        const lat_slip_norm = math.clamp((@abs(alpha_r) - 0.14) / 0.55, 0.0, 1.0);
        self.rear_slip = if (speed > 2.0 or wheelspin_delta > 3.5)
            math.clamp(@max(lat_slip_norm, rear_long_slip * 0.9), 0.0, 1.0)
        else
            0.0;
        self.front_slip = if (speed > 2.5)
            math.clamp((@abs(alpha_f) - 0.20) / 0.65, 0.0, 1.0)
        else
            0.0;

        const abs_ang = @abs(self.drift_angle_deg);
        self.is_drifting = (self.speed_kmh > 22.0) and (abs_ang >= 12.0) and (abs_ang <= 82.0) and (self.v_lon > 2.5);
    }
};

test "auto transmission accelerates through gears and manual shifts work" {
    const tr = Track.init();
    const p = tr.points[435]; // Long straight in Section 4
    const yaw = std.math.atan2(p.tangent.x, p.tangent.y);
    var car = CarPhysics.init(.s15_vipera, p.pos.x, p.y, p.pos.y, yaw, 435, .auto);

    // Full throttle straight for 4.0 seconds
    const gas = ControlInput{ .throttle = 1.0 };
    var i: usize = 0;
    while (i < 240) : (i += 1) {
        car.step(1.0 / 60.0, gas, &tr);
    }
    try std.testing.expect(car.speed_kmh > 85.0);
    try std.testing.expect(car.gear >= 2);
    try std.testing.expect(car.boost_bar > 0.3);

    // Switch to manual and verify explicit gear shifting
    car.toggleTransmission();
    try std.testing.expectEqual(TransmissionMode.manual, car.tx_mode);
    const g_before = car.gear;
    car.step(1.0 / 60.0, .{ .throttle = 0.5, .shift_up_pressed = true }, &tr);
    try std.testing.expectEqual(g_before + 1, car.gear);
    car.step(1.0 / 60.0, .{ .throttle = 0.0, .shift_down_pressed = true }, &tr);
    try std.testing.expectEqual(g_before, car.gear);
}

test "handbrake + steering initiates realistic drift on both S15 Vipera and S13 Kaze" {
    const tr = Track.init();
    // Test on the long fast Section 1 straight (sample 65)
    const p = tr.points[65];
    const yaw = std.math.atan2(p.tangent.x, p.tangent.y);

    for ([_]cars.CarId{ .s15_vipera, .s13_kaze }) |cid| {
        var car = CarPhysics.init(cid, p.pos.x, p.y, p.pos.y, yaw, 65, .auto);
        // Build speed on straight
        for (0..110) |_| {
            car.step(1.0 / 60.0, .{ .throttle = 1.0 }, &tr);
        }
        // Flick right + handbrake kick
        for (0..22) |_| {
            car.step(1.0 / 60.0, .{ .steer = 1.0, .throttle = 0.2, .handbrake = true }, &tr);
        }
        // Power through drift on throttle
        var max_angle: f32 = 0.0;
        var saw_drift = false;
        for (0..60) |_| {
            car.step(1.0 / 60.0, .{ .steer = -0.35, .throttle = 0.95 }, &tr);
            max_angle = @max(max_angle, @abs(car.drift_angle_deg));
            if (car.is_drifting) saw_drift = true;
        }
        try std.testing.expect(saw_drift);
        try std.testing.expect(max_angle > 18.0);
    }
}
