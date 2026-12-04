const std = @import("std");
const math = @import("math.zig");
const cars = @import("cars.zig");
const track_mod = @import("track.zig");
const physics = @import("physics.zig");
const input_mod = @import("input.zig");

const Vec2 = math.Vec2;
const Vec3 = math.Vec3;

pub const GameMode = enum(u8) {
    garage = 0,
    driving = 1,
};

pub const CameraMode = enum(u8) {
    drift_cam = 0,
    chase_cam = 1,
    hood_cam = 2,
};

pub const SmokeParticle = struct {
    active: bool = false,
    x: f32 = 0.0,
    y: f32 = 0.0,
    z: f32 = 0.0,
    vx: f32 = 0.0,
    vy: f32 = 0.0,
    vz: f32 = 0.0,
    scale: f32 = 0.3,
    age: f32 = 0.0,
    life: f32 = 1.0,
    rot_y: f32 = 0.0,
    is_flame: bool = false, // exhaust backfire pop!
};

pub const SkidQuad = struct {
    active: bool = false,
    x0: f32 = 0.0,
    z0: f32 = 0.0,
    x1: f32 = 0.0,
    z1: f32 = 0.0,
    rx: f32 = 0.0,
    rz: f32 = 0.0,
    alpha: f32 = 0.8,
};

pub const AudioParams = extern struct {
    rpm_norm: f32 = 0.0, // 0..1
    throttle: f32 = 0.0,
    boost: f32 = 0.0, // 0..1
    tire_screech: f32 = 0.0, // 0..1
    backfire: f32 = 0.0, // >0 pop
    active: f32 = 0.0, // 1 when driving
};

pub const MAX_SMOKE: usize = 96;
pub const MAX_SKIDS: usize = 240;

pub const GameState = struct {
    mode: GameMode = .garage,
    selected_car: cars.CarId = .s15_vipera,
    cam_mode: CameraMode = .drift_cam,

    track: track_mod.Track = undefined,
    car: physics.CarPhysics = undefined,
    input: input_mod.InputManager = .{},

    screen_w: f32 = 1280.0,
    screen_h: f32 = 720.0,
    layout: input_mod.HudLayout = undefined,

    // Camera state
    cam_pos: Vec3 = Vec3.init(0, 3, -8),
    cam_target: Vec3 = Vec3.init(0, 1, 0),
    cam_yaw_smooth: f32 = 0.0,
    garage_orbit: f32 = 0.55,
    time_sec: f32 = 0.0,

    // Drift scoring & feedback
    total_score: u32 = 0,
    best_drift: u32 = 0,
    combo_score: f32 = 0.0,
    combo_mult: f32 = 1.0,
    combo_timer: f32 = 0.0,
    drift_streak_sec: f32 = 0.0,
    clip_cooldowns: [5]f32 = .{ 0, 0, 0, 0, 0 },
    banner_timer: f32 = 0.0,
    banner_kind: u8 = 0, // 1=CLIP BONUS, 2=WALL TAP, 3=MANUAL MODE, 4=AUTO MODE

    // Particles & skidmarks (fixed ring buffers -> ZERO heap alloc!)
    smoke: [MAX_SMOKE]SmokeParticle = @splat(.{}),
    smoke_head: usize = 0,
    smoke_emit_acc: f32 = 0.0,

    skids: [MAX_SKIDS]SkidQuad = @splat(.{}),
    skid_head: usize = 0,
    has_prev_rear: bool = false,
    prev_rl: Vec2 = Vec2.init(0, 0),
    prev_rr: Vec2 = Vec2.init(0, 0),

    rng_state: u32 = 0x1357_9BDF,

    pub fn init(self: *GameState, width: f32, height: f32) void {
        self.* = .{};
        self.track = track_mod.Track.init();
        const sp = self.track.startPose();
        self.car = physics.CarPhysics.init(.s15_vipera, sp.x, sp.z, sp.yaw, .auto);
        self.cam_yaw_smooth = sp.yaw;
        self.resize(width, height);
        self.updateCamera(1.0);
    }

    pub fn resize(self: *GameState, width: f32, height: f32) void {
        self.screen_w = @max(width, 320.0);
        self.screen_h = @max(height, 240.0);
        self.layout = input_mod.HudLayout.compute(self.screen_w, self.screen_h);
    }

    fn rand01(self: *GameState) f32 {
        // Xorshift32: ultra-fast, zero dependencies
        var x = self.rng_state;
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
        self.rng_state = x;
        return @as(f32, @floatFromInt(x & 0xFFFF)) / 65535.0;
    }

    pub fn selectCar(self: *GameState, car_id: cars.CarId) void {
        self.selected_car = car_id;
        const sp = self.track.startPose();
        self.car.setCar(car_id, sp.x, sp.z, sp.yaw);
        self.clearEffects();
    }

    pub fn startDriving(self: *GameState) void {
        self.mode = .driving;
        const sp = self.track.startPose();
        self.car.setCar(self.selected_car, sp.x, sp.z, sp.yaw);
        self.cam_yaw_smooth = sp.yaw;
        self.combo_score = 0.0;
        self.combo_mult = 1.0;
        self.combo_timer = 0.0;
        self.clearEffects();
    }

    pub fn resetCar(self: *GameState) void {
        const tq = self.track.query(self.car.x, self.car.z);
        const yaw = std.math.atan2(tq.tangent.x, tq.tangent.y);
        self.car.resetToPose(tq.center.x, tq.center.y, yaw);
        self.cam_yaw_smooth = yaw;
        self.combo_score = 0.0;
        self.combo_mult = 1.0;
        self.combo_timer = 0.0;
        self.has_prev_rear = false;
    }

    fn clearEffects(self: *GameState) void {
        for (&self.smoke) |*s| s.active = false;
        for (&self.skids) |*sk| sk.active = false;
        self.has_prev_rear = false;
    }

    pub fn step(self: *GameState, dt_raw: f32) void {
        const dt = math.clamp(dt_raw, 0.001, 0.05);
        self.time_sec += dt;
        self.banner_timer = @max(0.0, self.banner_timer - dt);

        if (self.mode == .garage) {
            self.stepGarage(dt);
        } else {
            self.stepDriving(dt);
        }

        self.updateParticles(dt);
        self.updateCamera(dt);
        self.input.clearEdges();
    }

    fn stepGarage(self: *GameState, dt: f32) void {
        self.garage_orbit = @rem(self.garage_orbit + dt * 0.42, math.TAU);
        // Subtle idle rev & front wheel display pose in garage
        self.car.steer_angle = @sin(self.time_sec * 0.65) * 0.38;
        self.car.rpm = self.car.spec.idle_rpm + @sin(self.time_sec * 3.1) * 85.0;

        if (self.input.checkTap(self.layout.car_s15_rect)) {
            self.selectCar(.s15_vipera);
        }
        if (self.input.checkTap(self.layout.car_s13_rect)) {
            self.selectCar(.s13_kaze);
        }
        if (self.input.checkTap(self.layout.menu_tx_rect) or self.input.keys.toggle_tx_edge) {
            self.car.toggleTransmission();
        }
        if (self.input.checkTap(self.layout.menu_steer_rect) or self.input.keys.toggle_steer_edge) {
            self.input.steer_style = if (self.input.steer_style == .wheel) .buttons else .wheel;
        }
        if (self.input.checkTap(self.layout.play_rect) or self.input.keys.toggle_menu_edge) {
            self.startDriving();
        }
    }

    fn stepDriving(self: *GameState, dt: f32) void {
        // Check top HUD buttons
        if (self.input.checkTap(self.layout.garage_rect) or self.input.keys.toggle_menu_edge) {
            self.mode = .garage;
            const sp = self.track.startPose();
            self.car.resetToPose(sp.x, sp.z, sp.yaw);
            self.clearEffects();
            return;
        }
        if (self.input.checkTap(self.layout.reset_rect) or self.input.keys.reset_edge) {
            self.resetCar();
        }
        if (self.input.checkTap(self.layout.cam_rect) or self.input.keys.cycle_cam_edge) {
            const next_c: u8 = (@intFromEnum(self.cam_mode) + 1) % 3;
            self.cam_mode = @enumFromInt(next_c);
        }
        if (self.input.checkTap(self.layout.tx_toggle_rect) or self.input.keys.toggle_tx_edge) {
            self.car.toggleTransmission();
            self.banner_kind = if (self.car.tx_mode == .manual) 3 else 4;
            self.banner_timer = 1.4;
        }
        if (self.input.checkTap(self.layout.steer_style_rect) or self.input.keys.toggle_steer_edge) {
            self.input.steer_style = if (self.input.steer_style == .wheel) .buttons else .wheel;
        }

        const ctrl = self.input.buildDrivingInput(dt, self.layout, self.car.tx_mode);
        self.car.step(dt, ctrl, &self.track);

        // Drift Scoring, Combo Multiplier, Clipping Zones & Wall Tap Bonus!
        for (&self.clip_cooldowns) |*cd| cd.* = @max(0.0, cd.* - dt);

        if (self.car.is_drifting) {
            self.combo_timer = 1.65;
            self.drift_streak_sec += dt;
            self.combo_mult = math.clamp(1.0 + @floor(self.drift_streak_sec / 2.2), 1.0, 5.0);

            const angle_factor = math.clamp(@abs(self.car.drift_angle_deg) / 35.0, 0.35, 2.0);
            const speed_factor = math.clamp(self.car.speed_kmh / 65.0, 0.3, 2.2);
            self.combo_score += 220.0 * angle_factor * speed_factor * self.combo_mult * dt;

            // Check 5 clipping zones
            const cpos = Vec2.init(self.car.x, self.car.z);
            for (0..self.track.clip_zones.len) |ci| {
                if (self.clip_cooldowns[ci] <= 0.0) {
                    const zp = self.track.clipZoneWorldPos(ci);
                    if (cpos.sub(zp).len() < self.track.clip_zones[ci].radius) {
                        self.clip_cooldowns[ci] = 6.0;
                        self.combo_score += 500.0 * self.combo_mult;
                        self.banner_kind = 1;
                        self.banner_timer = 1.25;
                    }
                }
            }

            // Wall tap bonus (scraping wall gently while maintaining >22 deg drift!)
            if (self.car.wall_scrape > 0.20 and @abs(self.car.drift_angle_deg) > 22.0 and self.banner_timer <= 0.0) {
                self.combo_score += 300.0 * self.combo_mult;
                self.banner_kind = 2;
                self.banner_timer = 1.1;
            }
        } else if (self.combo_timer > 0.0) {
            self.combo_timer -= dt;
            if (self.combo_timer <= 0.0) {
                const earned: u32 = @intFromFloat(@max(0.0, self.combo_score));
                self.total_score += earned;
                if (earned > self.best_drift) self.best_drift = earned;
                self.combo_score = 0.0;
                self.combo_mult = 1.0;
                self.drift_streak_sec = 0.0;
            }
        }

        // Emit geometric low-poly tire smoke & asphalt skidmarks from rear wheels!
        self.emitDriftEffects(dt);
    }

    fn emitDriftEffects(self: *GameState, dt: f32) void {
        const sy = @sin(self.car.yaw);
        const cy = @cos(self.car.yaw);
        const fwd = Vec2.init(sy, cy);
        const right = Vec2.init(-cy, sy);

        const lr = self.car.spec.rear_axle_dist;
        const hw = self.car.spec.track_width * 0.5;
        const rear_center = Vec2.init(self.car.x, self.car.z).sub(fwd.scale(lr));
        const rl = rear_center.sub(right.scale(hw));
        const rr = rear_center.add(right.scale(hw));

        // 1. Tire Smoke puffs
        if (self.car.rear_slip > 0.22 and self.car.speed_ms > 2.2) {
            const rate = 14.0 + self.car.rear_slip * 28.0;
            self.smoke_emit_acc += dt * rate;
            while (self.smoke_emit_acc >= 1.0) {
                self.smoke_emit_acc -= 1.0;
                const wheel_pos = if ((self.smoke_head % 2) == 0) rl else rr;
                self.spawnSmoke(
                    wheel_pos.x + (self.rand01() - 0.5) * 0.25,
                    0.26,
                    wheel_pos.y + (self.rand01() - 0.5) * 0.25,
                    self.car.vx * 0.18 + (self.rand01() - 0.5) * 1.4,
                    0.9 + self.rand01() * 1.1,
                    self.car.vz * 0.18 + (self.rand01() - 0.5) * 1.4,
                    0.34 + self.car.rear_slip * 0.24,
                    0.65 + self.rand01() * 0.45,
                    false,
                );
            }
        }

        // 2. Exhaust backfire flames!
        if (self.car.backfire_timer > 0.02) {
            const exh = Vec2.init(self.car.x, self.car.z).sub(fwd.scale(2.26)).add(right.scale(0.42));
            self.spawnSmoke(
                exh.x,
                0.24,
                exh.y,
                -fwd.x * 4.0 + self.car.vx * 0.5,
                0.15,
                -fwd.y * 4.0 + self.car.vz * 0.5,
                0.22,
                0.10,
                true,
            );
        }

        // 3. Persistent rubber skidmarks on asphalt
        if (self.car.rear_slip > 0.26 and self.car.speed_ms > 2.5 and !self.car.off_track) {
            if (self.has_prev_rear) {
                const dist_l = rl.sub(self.prev_rl).len();
                if (dist_l > 0.35 and dist_l < 6.0) {
                    self.pushSkid(self.prev_rl, rl, right, self.car.rear_slip);
                    self.pushSkid(self.prev_rr, rr, right, self.car.rear_slip);
                    self.prev_rl = rl;
                    self.prev_rr = rr;
                }
            } else {
                self.prev_rl = rl;
                self.prev_rr = rr;
                self.has_prev_rear = true;
            }
        } else {
            self.has_prev_rear = false;
        }
    }

    fn spawnSmoke(self: *GameState, x: f32, y: f32, z: f32, vx: f32, vy: f32, vz: f32, scale: f32, life: f32, is_flame: bool) void {
        self.smoke[self.smoke_head] = .{
            .active = true,
            .x = x,
            .y = y,
            .z = z,
            .vx = vx,
            .vy = vy,
            .vz = vz,
            .scale = scale,
            .age = 0.0,
            .life = life,
            .rot_y = self.rand01() * math.TAU,
            .is_flame = is_flame,
        };
        self.smoke_head = (self.smoke_head + 1) % MAX_SMOKE;
    }

    fn pushSkid(self: *GameState, a: Vec2, b: Vec2, right: Vec2, slip: f32) void {
        self.skids[self.skid_head] = .{
            .active = true,
            .x0 = a.x,
            .z0 = a.y,
            .x1 = b.x,
            .z1 = b.y,
            .rx = right.x * 0.14,
            .rz = right.y * 0.14,
            .alpha = math.clamp(slip * 0.9, 0.25, 0.85),
        };
        self.skid_head = (self.skid_head + 1) % MAX_SKIDS;
    }

    fn updateParticles(self: *GameState, dt: f32) void {
        for (&self.smoke) |*p| {
            if (!p.active) continue;
            p.age += dt;
            if (p.age >= p.life) {
                p.active = false;
                continue;
            }
            p.x += p.vx * dt;
            p.y += p.vy * dt;
            p.z += p.vz * dt;
            p.vx *= @exp(-2.0 * dt);
            p.vz *= @exp(-2.0 * dt);
            if (!p.is_flame) {
                p.scale += dt * 1.45;
                p.rot_y += dt * 1.2;
            }
        }
    }

    fn updateCamera(self: *GameState, dt: f32) void {
        if (self.mode == .garage) {
            // Cinematic FR-Legends-style low orbit showcase around the car!
            // Offset target slightly to the left of car so car sits cleanly in right 60% beside menu panel
            const dist: f32 = 6.2;
            const ang = self.car.yaw + 0.55 + @sin(self.garage_orbit) * 0.85;
            const eye = Vec3.init(
                self.car.x + @sin(ang) * dist,
                1.85,
                self.car.z + @cos(ang) * dist,
            );
            const look = Vec3.init(self.car.x - @cos(ang) * 0.95, 0.85, self.car.z + @sin(ang) * 0.95);
            self.cam_pos = eye;
            self.cam_target = look;
            return;
        }

        const sy = @sin(self.car.yaw);
        const cy = @cos(self.car.yaw);

        switch (self.cam_mode) {
            .hood_cam => {
                // First-person hood cam with subtle drift lookahead
                self.cam_pos = Vec3.init(
                    self.car.x + sy * 0.35,
                    1.42,
                    self.car.z + cy * 0.35,
                );
                self.cam_target = Vec3.init(
                    self.car.x + sy * 14.0 + self.car.vx * 0.12,
                    1.05,
                    self.car.z + cy * 14.0 + self.car.vz * 0.12,
                );
            },
            .chase_cam, .drift_cam => {
                // Signature FR-Legends dynamic drift camera: blends car heading & travel vector!
                var target_yaw = self.car.yaw;
                if (self.cam_mode == .drift_cam and self.car.speed_ms > 4.0 and self.car.v_lon > 1.0) {
                    const vel_yaw = std.math.atan2(self.car.vx, self.car.vz);
                    const delta = math.wrapAngle(vel_yaw - self.car.yaw);
                    target_yaw = math.wrapAngle(self.car.yaw + delta * 0.62);
                }

                const yaw_diff = math.wrapAngle(target_yaw - self.cam_yaw_smooth);
                const follow_speed: f32 = if (self.cam_mode == .drift_cam) 5.5 else 9.0;
                self.cam_yaw_smooth = math.wrapAngle(self.cam_yaw_smooth + yaw_diff * math.clamp(follow_speed * dt, 0.0, 1.0));

                const dist: f32 = if (self.cam_mode == .drift_cam) 7.4 else 6.1;
                const height: f32 = if (self.cam_mode == .drift_cam) 2.85 else 2.25;
                const desired = Vec3.init(
                    self.car.x - @sin(self.cam_yaw_smooth) * dist,
                    height,
                    self.car.z - @cos(self.cam_yaw_smooth) * dist,
                );
                const look = Vec3.init(
                    self.car.x + sy * 1.9,
                    0.95,
                    self.car.z + cy * 1.9,
                );

                if (dt >= 0.99) {
                    self.cam_pos = desired;
                    self.cam_target = look;
                } else {
                    self.cam_pos = self.cam_pos.lerpV(desired, math.clamp(12.0 * dt, 0.0, 1.0));
                    self.cam_target = self.cam_target.lerpV(look, math.clamp(16.0 * dt, 0.0, 1.0));
                }
            },
        }
    }

    pub fn getAudioParams(self: *const GameState) AudioParams {
        const sp = self.car.spec;
        const rpm_norm = math.clamp((self.car.rpm - sp.idle_rpm) / (sp.redline_rpm - sp.idle_rpm), 0.0, 1.0);
        return .{
            .rpm_norm = rpm_norm,
            .throttle = if (self.input.ui_gas_pressed) 1.0 else 0.0,
            .boost = math.clamp(self.car.boost_bar / @max(sp.max_boost_bar, 0.1), 0.0, 1.0),
            .tire_screech = if (self.mode == .driving and self.car.speed_ms > 2.5) self.car.rear_slip else 0.0,
            .backfire = if (self.car.backfire_timer > 0.05) 1.0 else 0.0,
            .active = if (self.mode == .driving) 1.0 else 0.0,
        };
    }
};
