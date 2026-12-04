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
    is_flame: bool = false,
};

pub const SkidQuad = struct {
    active: bool = false,
    x0: f32 = 0.0,
    y0: f32 = 0.0,
    z0: f32 = 0.0,
    x1: f32 = 0.0,
    y1: f32 = 0.0,
    z1: f32 = 0.0,
    rx: f32 = 0.0,
    rz: f32 = 0.0,
    alpha: f32 = 0.8,
};

pub const AudioParams = extern struct {
    rpm_norm: f32 = 0.0,
    throttle: f32 = 0.0,
    boost: f32 = 0.0,
    tire_screech: f32 = 0.0,
    backfire: f32 = 0.0,
    active: f32 = 0.0,
};

pub const MAX_SMOKE: usize = 96;
pub const MAX_SKIDS: usize = 240;

pub const SENS_MIN: f32 = 0.40;
pub const SENS_MAX: f32 = 2.00;
pub const FOV_MIN: f32 = 45.0;
pub const FOV_MAX: f32 = 85.0;

pub const GameState = struct {
    mode: GameMode = .garage,
    settings_open: bool = false,
    edit_controls_open: bool = false,
    steer_sensitivity: f32 = 1.00,
    fov_deg: f32 = 60.0,
    selected_car: cars.CarId = .s15_vipera,
    direction: track_mod.TougeDirection = .downhill,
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

    // Touge run progress (4 sections, 3 checkpoints)
    current_section: u8 = 1, // 1..4
    run_time_sec: f32 = 0.0,
    run_finished: bool = false,
    cp_passed: [3]bool = .{ false, false, false },

    // Drift scoring & feedback
    total_score: u32 = 0,
    best_drift: u32 = 0,
    combo_score: f32 = 0.0,
    combo_mult: f32 = 1.0,
    combo_timer: f32 = 0.0,
    drift_streak_sec: f32 = 0.0,
    clip_cooldowns: [8]f32 = @splat(0.0),
    banner_timer: f32 = 0.0,
    banner_kind: u8 = 0, // 1=CLIP BONUS, 2=WALL TAP, 3=MANUAL MODE, 4=AUTO MODE, 5=CHECKPOINT, 6=FINISH, 7=GUTTER RUN

    // Particles & skidmarks (fixed ring buffers -> ZERO heap alloc!)
    smoke: [MAX_SMOKE]SmokeParticle = @splat(.{}),
    smoke_head: usize = 0,
    smoke_emit_acc: f32 = 0.0,

    skids: [MAX_SKIDS]SkidQuad = @splat(.{}),
    skid_head: usize = 0,
    has_prev_rear: bool = false,
    prev_rl: Vec2 = Vec2.init(0, 0),
    prev_rr: Vec2 = Vec2.init(0, 0),
    prev_y: f32 = 0.0,

    rng_state: u32 = 0x1357_9BDF,

    pub fn init(self: *GameState, width: f32, height: f32) void {
        self.* = .{};
        self.track = track_mod.Track.init();
        const sp = self.track.startPose(self.direction);
        self.car = physics.CarPhysics.init(.s15_vipera, sp.x, sp.y, sp.z, sp.yaw, sp.seg, .auto);
        self.cam_yaw_smooth = sp.yaw;
        self.resize(width, height);
        self.updateCamera(1.0);
    }

    pub fn resize(self: *GameState, width: f32, height: f32) void {
        self.screen_w = @max(width, 320.0);
        self.screen_h = @max(height, 240.0);
        self.recomputeLayout();
    }

    pub fn recomputeLayout(self: *GameState) void {
        self.layout = input_mod.HudLayout.compute(self.screen_w, self.screen_h, &self.input.custom_controls);
    }

    fn rand01(self: *GameState) f32 {
        var x = self.rng_state;
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
        self.rng_state = x;
        return @as(f32, @floatFromInt(x & 0xFFFF)) / 65535.0;
    }

    pub fn selectCar(self: *GameState, car_id: cars.CarId) void {
        self.selected_car = car_id;
        const sp = self.track.startPose(self.direction);
        self.car.setCar(car_id, sp.x, sp.y, sp.z, sp.yaw, sp.seg);
        self.clearEffects();
    }

    pub fn toggleDirection(self: *GameState) void {
        self.direction = if (self.direction == .downhill) .uphill else .downhill;
        const sp = self.track.startPose(self.direction);
        self.car.setCar(self.selected_car, sp.x, sp.y, sp.z, sp.yaw, sp.seg);
        self.cam_yaw_smooth = sp.yaw;
        self.clearEffects();
        self.updateCamera(1.0);
    }

    pub fn startDriving(self: *GameState) void {
        self.mode = .driving;
        const sp = self.track.startPose(self.direction);
        self.car.setCar(self.selected_car, sp.x, sp.y, sp.z, sp.yaw, sp.seg);
        self.cam_yaw_smooth = sp.yaw;
        self.combo_score = 0.0;
        self.combo_mult = 1.0;
        self.combo_timer = 0.0;
        self.run_time_sec = 0.0;
        self.run_finished = false;
        self.current_section = if (self.direction == .downhill) 1 else 4;
        self.cp_passed = .{ false, false, false };
        self.clearEffects();
        self.updateCamera(1.0);
    }

    pub fn resetCar(self: *GameState) void {
        const tq = self.track.queryNear(self.car.x, self.car.z, self.car.track_seg_hint);
        const dir_sign: f32 = if (self.direction == .downhill) 1.0 else -1.0;
        const yaw = std.math.atan2(tq.tangent.x * dir_sign, tq.tangent.y * dir_sign);
        self.car.resetToPose(tq.center.x, tq.elevation, tq.center.y, yaw, tq.segment_idx);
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

        if (self.edit_controls_open) {
            self.stepControlEditor();
            if (self.mode == .garage) {
                self.garage_orbit = @rem(self.garage_orbit + dt * 0.18, math.TAU);
            }
        } else if (self.settings_open) {
            self.stepSettings();
            if (self.mode == .garage) {
                self.garage_orbit = @rem(self.garage_orbit + dt * 0.25, math.TAU);
            }
        } else if (self.mode == .garage) {
            self.stepGarage(dt);
        } else {
            self.stepDriving(dt);
        }

        if (!self.settings_open and !self.edit_controls_open) {
            self.updateParticles(dt);
        }
        self.updateCamera(dt);
        self.input.clearEdges();
    }

    fn stepControlEditor(self: *GameState) void {
        if (self.input.updateControlEditorDrag(self.layout)) {
            self.recomputeLayout();
        }
        if (self.input.checkTap(self.layout.edit_size_dn_rect)) {
            self.input.adjustSelectedScale(-0.10);
            self.recomputeLayout();
        }
        if (self.input.checkTap(self.layout.edit_size_up_rect)) {
            self.input.adjustSelectedScale(0.10);
            self.recomputeLayout();
        }
        if (self.input.checkTap(self.layout.edit_steer_rect) or self.input.keys.toggle_steer_edge) {
            self.input.steer_style = if (self.input.steer_style == .wheel) .buttons else .wheel;
            self.input.editor_selected = if (self.input.steer_style == .wheel) .wheel else .steer_left;
        }
        if (self.input.checkTap(self.layout.edit_reset_rect)) {
            self.input.resetCustomControls();
            self.recomputeLayout();
        }
        if (self.input.checkTap(self.layout.edit_done_rect) or self.input.keys.toggle_menu_edge) {
            self.edit_controls_open = false;
            self.input.editor_drag_slot = -1;
            self.input.editor_drag_pointer_id = -1;
            self.recomputeLayout();
        }
    }

    fn stepSettings(self: *GameState) void {
        // Dragging Sensitivity slider (0.40x .. 2.00x)
        if (self.input.updateSlider(1, self.layout.sens_slider_rect)) |t| {
            self.steer_sensitivity = math.lerp(SENS_MIN, SENS_MAX, t);
        }
        // Dragging Camera FOV slider (45° .. 85°) — live 3D preview updates immediately!
        if (self.input.updateSlider(2, self.layout.fov_slider_rect)) |t| {
            self.fov_deg = math.lerp(FOV_MIN, FOV_MAX, t);
        }

        if (self.input.checkTap(self.layout.set_tx_rect) or self.input.keys.toggle_tx_edge) {
            self.car.toggleTransmission();
        }
        if (self.input.checkTap(self.layout.set_steer_rect) or self.input.keys.toggle_steer_edge) {
            self.input.steer_style = if (self.input.steer_style == .wheel) .buttons else .wheel;
        }
        if (self.input.checkTap(self.layout.set_edit_controls_rect)) {
            self.settings_open = false;
            self.edit_controls_open = true;
            self.input.active_slider = 0;
            self.input.slider_pointer_id = -1;
            self.input.editor_drag_slot = -1;
            self.input.editor_drag_pointer_id = -1;
            self.recomputeLayout();
            return;
        }
        if (self.input.checkTap(self.layout.set_reset_rect)) {
            self.steer_sensitivity = 1.00;
            self.fov_deg = 60.0;
        }
        if (self.input.checkTap(self.layout.set_close_rect) or self.input.keys.toggle_menu_edge) {
            self.settings_open = false;
            self.input.active_slider = 0;
            self.input.slider_pointer_id = -1;
        }
    }

    fn stepGarage(self: *GameState, dt: f32) void {
        self.garage_orbit = @rem(self.garage_orbit + dt * 0.42, math.TAU);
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
        if (self.input.checkTap(self.layout.menu_dir_rect)) {
            self.toggleDirection();
        }
        if (self.input.checkTap(self.layout.menu_settings_rect)) {
            self.settings_open = true;
            return;
        }
        if (self.input.checkTap(self.layout.play_rect) or self.input.keys.toggle_menu_edge) {
            self.startDriving();
        }
    }

    fn stepDriving(self: *GameState, dt: f32) void {
        if (self.input.checkTap(self.layout.settings_btn_rect)) {
            self.settings_open = true;
            return;
        }
        if (self.input.checkTap(self.layout.garage_rect) or self.input.keys.toggle_menu_edge) {
            self.mode = .garage;
            const sp = self.track.startPose(self.direction);
            self.car.resetToPose(sp.x, sp.y, sp.z, sp.yaw, sp.seg);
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

        const ctrl = self.input.buildDrivingInput(dt, self.layout, self.car.tx_mode, self.steer_sensitivity);
        self.car.step(dt, ctrl, &self.track);

        if (!self.run_finished) {
            self.run_time_sec += dt;
            self.updateTougeProgress();
        }

        // Drift Scoring, Combo Multiplier, Clipping Zones, Gutter Run & Wall Tap Bonus!
        for (&self.clip_cooldowns) |*cd| cd.* = @max(0.0, cd.* - dt);

        if (self.car.is_drifting) {
            self.combo_timer = 1.65;
            self.drift_streak_sec += dt;
            self.combo_mult = math.clamp(1.0 + @floor(self.drift_streak_sec / 2.2), 1.0, 5.0);

            const angle_factor = math.clamp(@abs(self.car.drift_angle_deg) / 35.0, 0.35, 2.0);
            const speed_factor = math.clamp(self.car.speed_kmh / 65.0, 0.3, 2.2);
            const gutter_mult: f32 = if (self.car.in_gutter) 1.35 else 1.0;
            self.combo_score += 220.0 * angle_factor * speed_factor * self.combo_mult * gutter_mult * dt;

            if (self.car.in_gutter and @abs(self.car.drift_angle_deg) > 18.0 and self.banner_timer <= 0.0) {
                self.banner_kind = 7;
                self.banner_timer = 0.9;
            }

            const cpos = Vec2.init(self.car.x, self.car.z);
            for (0..self.track.clip_zones.len) |ci| {
                if (self.clip_cooldowns[ci] <= 0.0) {
                    const zp = self.track.clipZoneWorldPos(ci);
                    if (cpos.sub(zp.pos).len() < self.track.clip_zones[ci].radius) {
                        self.clip_cooldowns[ci] = 8.0;
                        self.combo_score += 500.0 * self.combo_mult;
                        self.banner_kind = 1;
                        self.banner_timer = 1.25;
                    }
                }
            }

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

        self.emitDriftEffects(dt);
    }

    fn updateTougeProgress(self: *GameState) void {
        const seg = self.car.track_seg_hint;
        const cps = self.track.checkpoints;

        if (seg < cps[0]) {
            self.current_section = 1;
        } else if (seg < cps[1]) {
            self.current_section = 2;
        } else if (seg < cps[2]) {
            self.current_section = 3;
        } else {
            self.current_section = 4;
        }

        for (0..3) |i| {
            if (!self.cp_passed[i]) {
                const passed = if (self.direction == .downhill) seg >= cps[i] else seg <= cps[i];
                if (passed) {
                    self.cp_passed[i] = true;
                    self.total_score += 1000;
                    self.banner_kind = 5;
                    self.banner_timer = 1.6;
                }
            }
        }

        const finished = if (self.direction == .downhill)
            seg >= track_mod.TRACK_SAMPLES - 16
        else
            seg <= 10;
        if (finished and self.cp_passed[0] and self.cp_passed[1] and self.cp_passed[2]) {
            self.run_finished = true;
            self.total_score += 3000;
            self.banner_kind = 6;
            self.banner_timer = 3.5;
        }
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

        if (self.car.rear_slip > 0.22 and self.car.speed_ms > 2.2) {
            const rate = 14.0 + self.car.rear_slip * 28.0;
            self.smoke_emit_acc += dt * rate;
            while (self.smoke_emit_acc >= 1.0) {
                self.smoke_emit_acc -= 1.0;
                const wheel_pos = if ((self.smoke_head % 2) == 0) rl else rr;
                self.spawnSmoke(
                    wheel_pos.x + (self.rand01() - 0.5) * 0.25,
                    self.car.y + 0.28,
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

        if (self.car.backfire_timer > 0.02) {
            const exh = Vec2.init(self.car.x, self.car.z).sub(fwd.scale(2.26)).add(right.scale(0.42));
            self.spawnSmoke(
                exh.x,
                self.car.y + 0.24,
                exh.y,
                -fwd.x * 4.0 + self.car.vx * 0.5,
                0.15,
                -fwd.y * 4.0 + self.car.vz * 0.5,
                0.22,
                0.10,
                true,
            );
        }

        if (self.car.rear_slip > 0.26 and self.car.speed_ms > 2.5 and !self.car.off_track) {
            if (self.has_prev_rear) {
                const dist_l = rl.sub(self.prev_rl).len();
                if (dist_l > 0.35 and dist_l < 6.0) {
                    self.pushSkid(self.prev_rl, self.prev_y, rl, self.car.y, right, self.car.rear_slip);
                    self.pushSkid(self.prev_rr, self.prev_y, rr, self.car.y, right, self.car.rear_slip);
                    self.prev_rl = rl;
                    self.prev_rr = rr;
                    self.prev_y = self.car.y;
                }
            } else {
                self.prev_rl = rl;
                self.prev_rr = rr;
                self.prev_y = self.car.y;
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

    fn pushSkid(self: *GameState, a: Vec2, y0: f32, b: Vec2, y1: f32, right: Vec2, slip: f32) void {
        self.skids[self.skid_head] = .{
            .active = true,
            .x0 = a.x,
            .y0 = y0,
            .z0 = a.y,
            .x1 = b.x,
            .y1 = y1,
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
            const dist: f32 = 6.2;
            const ang = self.car.yaw + 0.55 + @sin(self.garage_orbit) * 0.85;
            const eye = Vec3.init(
                self.car.x + @sin(ang) * dist,
                self.car.y + 1.85,
                self.car.z + @cos(ang) * dist,
            );
            const look = Vec3.init(self.car.x - @cos(ang) * 0.95, self.car.y + 0.85, self.car.z + @sin(ang) * 0.95);
            self.cam_pos = eye;
            self.cam_target = look;
            return;
        }

        const sy = @sin(self.car.yaw);
        const cy = @cos(self.car.yaw);

        switch (self.cam_mode) {
            .hood_cam => {
                self.cam_pos = Vec3.init(
                    self.car.x + sy * 0.35,
                    self.car.y + 1.42,
                    self.car.z + cy * 0.35,
                );
                self.cam_target = Vec3.init(
                    self.car.x + sy * 14.0 + self.car.vx * 0.12,
                    self.car.y + 1.05 + @sin(self.car.road_pitch) * 10.0,
                    self.car.z + cy * 14.0 + self.car.vz * 0.12,
                );
            },
            .chase_cam, .drift_cam => {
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
                const height: f32 = if (self.cam_mode == .drift_cam) 2.95 else 2.35;
                const desired = Vec3.init(
                    self.car.x - @sin(self.cam_yaw_smooth) * dist,
                    self.car.y + height - @sin(self.car.road_pitch) * 3.0,
                    self.car.z - @cos(self.cam_yaw_smooth) * dist,
                );
                const look = Vec3.init(
                    self.car.x + sy * 2.2,
                    self.car.y + 0.95 + @sin(self.car.road_pitch) * 2.5,
                    self.car.z + cy * 2.2,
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
            .active = if (self.mode == .driving and !self.settings_open and !self.edit_controls_open) 1.0 else 0.0,
        };
    }
};
