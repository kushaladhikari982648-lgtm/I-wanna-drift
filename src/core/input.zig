const math = @import("math.zig");
const physics = @import("physics.zig");

pub const MAX_TOUCHES: usize = 8;

pub const SteerStyle = enum(u8) {
    wheel = 0,
    buttons = 1,
};

pub const Rect = struct {
    x: f32,
    y: f32,
    w: f32,
    h: f32,

    pub inline fn contains(self: Rect, px: f32, py: f32) bool {
        return px >= self.x and px <= (self.x + self.w) and py >= self.y and py <= (self.y + self.h);
    }

    pub inline fn cx(self: Rect) f32 {
        return self.x + self.w * 0.5;
    }

    pub inline fn cy(self: Rect) f32 {
        return self.y + self.h * 0.5;
    }
};

pub const TouchPoint = struct {
    active: bool = false,
    id: i32 = -1,
    x: f32 = 0.0,
    y: f32 = 0.0,
    start_x: f32 = 0.0,
    start_y: f32 = 0.0,
    just_pressed: bool = false,
};

/// Computed screen-space layout for all touch controls (origin top-left, pixels).
pub const HudLayout = struct {
    w: f32,
    h: f32,

    // Driving controls
    wheel_cx: f32,
    wheel_cy: f32,
    wheel_r: f32,
    steer_left_rect: Rect,
    steer_right_rect: Rect,

    gas_rect: Rect,
    brake_rect: Rect,
    handbrake_rect: Rect,
    shift_up_rect: Rect,
    shift_down_rect: Rect,

    // Top bar quick buttons
    tx_toggle_rect: Rect,
    steer_style_rect: Rect,
    cam_rect: Rect,
    reset_rect: Rect,
    settings_btn_rect: Rect,
    garage_rect: Rect,

    // Garage / Title Screen buttons
    play_rect: Rect,
    menu_settings_rect: Rect,
    car_s15_rect: Rect,
    car_s13_rect: Rect,
    menu_tx_rect: Rect,
    menu_steer_rect: Rect,
    menu_dir_rect: Rect,

    // Settings Modal Panel & Interactive Sliders
    settings_panel_rect: Rect,
    sens_slider_rect: Rect,
    fov_slider_rect: Rect,
    set_tx_rect: Rect,
    set_steer_rect: Rect,
    set_reset_rect: Rect,
    set_close_rect: Rect,

    pub fn compute(width: f32, height: f32) HudLayout {
        const w = @max(width, 320.0);
        const h = @max(height, 240.0);
        const u = @min(w / 16.0, h / 9.0); // responsive layout unit (~80px at 1280x720)
        const pad = u * 0.35;

        // Bottom-left: Steering Wheel & Steer Arrows
        const wheel_r = u * 1.48;
        const wheel_cx = pad + wheel_r + u * 0.25;
        const wheel_cy = h - pad - wheel_r - u * 0.15;

        const btn_w = u * 1.65;
        const btn_h = u * 1.55;
        const steer_left_rect = Rect{
            .x = pad + u * 0.1,
            .y = h - pad - btn_h - u * 0.25,
            .w = btn_w,
            .h = btn_h,
        };
        const steer_right_rect = Rect{
            .x = steer_left_rect.x + btn_w + u * 0.28,
            .y = steer_left_rect.y,
            .w = btn_w,
            .h = btn_h,
        };

        // Bottom-right: Gas pedal (far right), Brake pedal (beside gas), Handbrake lever (beside/above brake)
        const gas_w = u * 1.38;
        const gas_h = u * 2.55;
        const gas_rect = Rect{
            .x = w - pad - gas_w - u * 0.1,
            .y = h - pad - gas_h - u * 0.15,
            .w = gas_w,
            .h = gas_h,
        };

        const brake_w = u * 1.48;
        const brake_h = u * 1.78;
        const brake_rect = Rect{
            .x = gas_rect.x - brake_w - u * 0.32,
            .y = h - pad - brake_h - u * 0.15,
            .w = brake_w,
            .h = brake_h,
        };

        const hb_w = u * 1.32;
        const hb_h = u * 1.28;
        const handbrake_rect = Rect{
            .x = brake_rect.x - hb_w - u * 0.30,
            .y = h - pad - hb_h - u * 0.22,
            .w = hb_w,
            .h = hb_h,
        };

        // Manual shift paddles (+ above Gas, - above Brake)
        const sh_w = u * 1.22;
        const sh_h = u * 0.96;
        const shift_up_rect = Rect{
            .x = gas_rect.x + (gas_w - sh_w) * 0.5,
            .y = gas_rect.y - sh_h - u * 0.25,
            .w = sh_w,
            .h = sh_h,
        };
        const shift_down_rect = Rect{
            .x = brake_rect.x + (brake_w - sh_w) * 0.5,
            .y = brake_rect.y - sh_h - u * 0.25,
            .w = sh_w,
            .h = sh_h,
        };

        // Top-right HUD quick toggles
        const top_h = u * 0.68;
        const top_y = pad * 0.7;
        const garage_rect = Rect{ .x = w - pad - u * 1.45, .y = top_y, .w = u * 1.45, .h = top_h };
        const settings_btn_rect = Rect{ .x = garage_rect.x - u * 1.15 - u * 0.14, .y = top_y, .w = u * 1.15, .h = top_h };
        const reset_rect = Rect{ .x = settings_btn_rect.x - u * 1.25 - u * 0.14, .y = top_y, .w = u * 1.25, .h = top_h };
        const cam_rect = Rect{ .x = reset_rect.x - u * 1.32 - u * 0.14, .y = top_y, .w = u * 1.32, .h = top_h };

        // Top-left gear & steer mode toggles
        const tx_toggle_rect = Rect{ .x = pad, .y = top_y, .w = u * 2.15, .h = top_h };
        const steer_style_rect = Rect{ .x = tx_toggle_rect.x + tx_toggle_rect.w + u * 0.18, .y = top_y, .w = u * 2.15, .h = top_h };

        // Garage / Title Screen UI (left panel for branding & car cards, bottom-right DRIFT + SETTINGS!)
        const card_w = u * 3.85;
        const card_h = u * 1.08;
        const card_x = pad + u * 0.2;
        const car_s15_rect = Rect{ .x = card_x, .y = h * 0.40, .w = card_w, .h = card_h };
        const car_s13_rect = Rect{ .x = card_x, .y = car_s15_rect.y + card_h + u * 0.20, .w = card_w, .h = card_h };

        const opt_w = (card_w - u * 0.2) * 0.5;
        const opt_h = u * 0.72;
        const menu_tx_rect = Rect{ .x = card_x, .y = car_s13_rect.y + card_h + u * 0.22, .w = opt_w, .h = opt_h };
        const menu_steer_rect = Rect{ .x = card_x + opt_w + u * 0.2, .y = menu_tx_rect.y, .w = opt_w, .h = opt_h };
        const menu_dir_rect = Rect{ .x = card_x, .y = menu_tx_rect.y + opt_h + u * 0.18, .w = card_w, .h = opt_h };

        const play_w = u * 3.9;
        const play_h = u * 1.25;
        const play_rect = Rect{
            .x = w - pad - play_w - u * 0.2,
            .y = h - pad - play_h - u * 0.2,
            .w = play_w,
            .h = play_h,
        };
        const menu_settings_rect = Rect{
            .x = play_rect.x - u * 2.45 - u * 0.25,
            .y = play_rect.y + (play_h - u * 0.92) * 0.5,
            .w = u * 2.45,
            .h = u * 0.92,
        };

        // Centered Settings Modal Panel (wide finger-friendly sliders!)
        const sp_w = u * 8.4;
        const sp_h = u * 6.3;
        const sp_x = (w - sp_w) * 0.5;
        const sp_y = (h - sp_h) * 0.5;
        const settings_panel_rect = Rect{ .x = sp_x, .y = sp_y, .w = sp_w, .h = sp_h };

        const sl_pad = u * 0.65;
        const sl_w = sp_w - sl_pad * 2.0;
        const sl_h = u * 0.78;
        const sens_slider_rect = Rect{ .x = sp_x + sl_pad, .y = sp_y + u * 1.48, .w = sl_w, .h = sl_h };
        const fov_slider_rect = Rect{ .x = sp_x + sl_pad, .y = sp_y + u * 2.86, .w = sl_w, .h = sl_h };

        const set_btn_w = (sl_w - u * 0.35) * 0.5;
        const set_btn_h = u * 0.78;
        const set_tx_rect = Rect{ .x = sp_x + sl_pad, .y = sp_y + u * 4.02, .w = set_btn_w, .h = set_btn_h };
        const set_steer_rect = Rect{ .x = sp_x + sl_pad + set_btn_w + u * 0.35, .y = set_tx_rect.y, .w = set_btn_w, .h = set_btn_h };

        const set_reset_rect = Rect{ .x = sp_x + sl_pad, .y = sp_y + sp_h - u * 1.12, .w = u * 2.55, .h = u * 0.82 };
        const set_close_rect = Rect{ .x = sp_x + sp_w - sl_pad - u * 3.10, .y = set_reset_rect.y, .w = u * 3.10, .h = u * 0.82 };

        return .{
            .w = w,
            .h = h,
            .wheel_cx = wheel_cx,
            .wheel_cy = wheel_cy,
            .wheel_r = wheel_r,
            .steer_left_rect = steer_left_rect,
            .steer_right_rect = steer_right_rect,
            .gas_rect = gas_rect,
            .brake_rect = brake_rect,
            .handbrake_rect = handbrake_rect,
            .shift_up_rect = shift_up_rect,
            .shift_down_rect = shift_down_rect,
            .tx_toggle_rect = tx_toggle_rect,
            .steer_style_rect = steer_style_rect,
            .cam_rect = cam_rect,
            .reset_rect = reset_rect,
            .settings_btn_rect = settings_btn_rect,
            .garage_rect = garage_rect,
            .play_rect = play_rect,
            .menu_settings_rect = menu_settings_rect,
            .car_s15_rect = car_s15_rect,
            .car_s13_rect = car_s13_rect,
            .menu_tx_rect = menu_tx_rect,
            .menu_steer_rect = menu_steer_rect,
            .menu_dir_rect = menu_dir_rect,
            .settings_panel_rect = settings_panel_rect,
            .sens_slider_rect = sens_slider_rect,
            .fov_slider_rect = fov_slider_rect,
            .set_tx_rect = set_tx_rect,
            .set_steer_rect = set_steer_rect,
            .set_reset_rect = set_reset_rect,
            .set_close_rect = set_close_rect,
        };
    }
};

pub const KeyState = struct {
    left: bool = false,
    right: bool = false,
    gas: bool = false,
    brake: bool = false,
    handbrake: bool = false,
    shift_up_edge: bool = false,
    shift_down_edge: bool = false,
    toggle_tx_edge: bool = false,
    toggle_steer_edge: bool = false,
    cycle_cam_edge: bool = false,
    reset_edge: bool = false,
    toggle_menu_edge: bool = false,
};

pub const InputManager = struct {
    touches: [MAX_TOUCHES]TouchPoint = @splat(.{}),
    keys: KeyState = .{},
    steer_style: SteerStyle = .wheel,

    // Active touch visual feedback states for HUD rendering
    ui_steer_val: f32 = 0.0,
    ui_gas_pressed: bool = false,
    ui_brake_pressed: bool = false,
    ui_hb_pressed: bool = false,
    ui_shift_up_flash: f32 = 0.0,
    ui_shift_down_flash: f32 = 0.0,

    // Which touch pointer currently owns the steering wheel or an active settings slider
    wheel_pointer_id: i32 = -1,
    slider_pointer_id: i32 = -1,
    active_slider: u8 = 0, // 0=none, 1=sensitivity, 2=fov

    pub fn onTouchDown(self: *InputManager, id: i32, x: f32, y: f32) void {
        // Update existing or grab free slot
        for (&self.touches) |*t| {
            if (t.active and t.id == id) {
                t.x = x;
                t.y = y;
                t.start_x = x;
                t.start_y = y;
                t.just_pressed = true;
                return;
            }
        }
        for (&self.touches) |*t| {
            if (!t.active) {
                t.* = .{
                    .active = true,
                    .id = id,
                    .x = x,
                    .y = y,
                    .start_x = x,
                    .start_y = y,
                    .just_pressed = true,
                };
                return;
            }
        }
    }

    pub fn onTouchMove(self: *InputManager, id: i32, x: f32, y: f32) void {
        for (&self.touches) |*t| {
            if (t.active and t.id == id) {
                t.x = x;
                t.y = y;
                return;
            }
        }
    }

    pub fn onTouchUp(self: *InputManager, id: i32) void {
        for (&self.touches) |*t| {
            if (t.active and t.id == id) {
                t.active = false;
                t.just_pressed = false;
                if (self.wheel_pointer_id == id) {
                    self.wheel_pointer_id = -1;
                }
                if (self.slider_pointer_id == id) {
                    self.slider_pointer_id = -1;
                    self.active_slider = 0;
                }
                return;
            }
        }
    }

    pub fn clearEdges(self: *InputManager) void {
        for (&self.touches) |*t| {
            t.just_pressed = false;
        }
        self.keys.shift_up_edge = false;
        self.keys.shift_down_edge = false;
        self.keys.toggle_tx_edge = false;
        self.keys.toggle_steer_edge = false;
        self.keys.cycle_cam_edge = false;
        self.keys.reset_edge = false;
        self.keys.toggle_menu_edge = false;
    }

    pub fn checkTap(self: *const InputManager, rect: Rect) bool {
        for (self.touches) |t| {
            if (t.active and t.just_pressed and rect.contains(t.x, t.y)) return true;
        }
        return false;
    }

    /// Interactive finger/mouse slider drag helper (returns updated normalized 0..1 if dragged).
    pub fn updateSlider(self: *InputManager, slider_id: u8, rect: Rect) ?f32 {
        // Generous vertical grab padding so thumbs catch sliders easily on mobile
        const grab = Rect{
            .x = rect.x - 14.0,
            .y = rect.y - 12.0,
            .w = rect.w + 28.0,
            .h = rect.h + 24.0,
        };
        for (self.touches) |t| {
            if (!t.active) continue;
            if (self.active_slider == 0 and t.just_pressed and grab.contains(t.x, t.y)) {
                self.active_slider = slider_id;
                self.slider_pointer_id = t.id;
            }
            if (self.active_slider == slider_id and self.slider_pointer_id == t.id) {
                return math.clamp((t.x - rect.x) / @max(rect.w, 1.0), 0.0, 1.0);
            }
        }
        return null;
    }

    pub fn buildDrivingInput(
        self: *InputManager,
        dt: f32,
        layout: HudLayout,
        tx_mode: physics.TransmissionMode,
        sensitivity: f32,
    ) physics.ControlInput {
        self.ui_shift_up_flash = @max(0.0, self.ui_shift_up_flash - dt);
        self.ui_shift_down_flash = @max(0.0, self.ui_shift_down_flash - dt);

        var out = physics.ControlInput{};
        var steer_touch: f32 = 0.0;
        var has_steer_touch = false;
        var gas_t = false;
        var brake_t = false;
        var hb_t = false;

        // Check active wheel pointer first
        if (self.steer_style == .wheel) {
            for (self.touches) |t| {
                if (!t.active) continue;
                const dx = t.x - layout.wheel_cx;
                const dy = t.y - layout.wheel_cy;
                const dist = @sqrt(dx * dx + dy * dy);
                if (t.just_pressed and dist <= layout.wheel_r * 1.35 and self.wheel_pointer_id == -1) {
                    self.wheel_pointer_id = t.id;
                }
                if (self.wheel_pointer_id == t.id) {
                    // Steering sensitivity scales how quickly wheel drag reaches full lock!
                    steer_touch = math.clamp((dx / (layout.wheel_r * 0.85)) * sensitivity, -1.0, 1.0);
                    has_steer_touch = true;
                }
            }
        } else {
            self.wheel_pointer_id = -1;
            for (self.touches) |t| {
                if (!t.active) continue;
                if (layout.steer_left_rect.contains(t.x, t.y)) {
                    steer_touch -= 1.0;
                    has_steer_touch = true;
                }
                if (layout.steer_right_rect.contains(t.x, t.y)) {
                    steer_touch += 1.0;
                    has_steer_touch = true;
                }
            }
        }

        // Pedals, Handbrake, and Manual Shift Paddles
        for (self.touches) |t| {
            if (!t.active) continue;
            if (t.id == self.wheel_pointer_id) continue;

            if (layout.gas_rect.contains(t.x, t.y)) gas_t = true;
            if (layout.brake_rect.contains(t.x, t.y)) brake_t = true;
            if (layout.handbrake_rect.contains(t.x, t.y)) hb_t = true;

            if (tx_mode == .manual and t.just_pressed) {
                if (layout.shift_up_rect.contains(t.x, t.y)) {
                    out.shift_up_pressed = true;
                    self.ui_shift_up_flash = 0.18;
                }
                if (layout.shift_down_rect.contains(t.x, t.y)) {
                    out.shift_down_pressed = true;
                    self.ui_shift_down_flash = 0.18;
                }
            }
        }

        // Merge keyboard controls cleanly (for web preview & hardware keyboards)
        var steer_kb: f32 = 0.0;
        if (self.keys.left) steer_kb -= 1.0;
        if (self.keys.right) steer_kb += 1.0;

        out.steer = if (has_steer_touch) math.clamp(steer_touch, -1.0, 1.0) else steer_kb;
        out.steer_sensitivity = sensitivity;
        out.throttle = if (gas_t or self.keys.gas) 1.0 else 0.0;
        out.brake = if (brake_t or self.keys.brake) 1.0 else 0.0;
        out.handbrake = hb_t or self.keys.handbrake;

        if (self.keys.shift_up_edge) {
            out.shift_up_pressed = true;
            self.ui_shift_up_flash = 0.18;
        }
        if (self.keys.shift_down_edge) {
            out.shift_down_pressed = true;
            self.ui_shift_down_flash = 0.18;
        }

        self.ui_steer_val = out.steer;
        self.ui_gas_pressed = out.throttle > 0.1;
        self.ui_brake_pressed = out.brake > 0.1;
        self.ui_hb_pressed = out.handbrake;

        return out;
    }
};
