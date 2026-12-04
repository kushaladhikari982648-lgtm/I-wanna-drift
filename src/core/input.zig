const math = @import("math.zig");
const physics = @import("physics.zig");

pub const MAX_TOUCHES: usize = 8;

pub const SteerStyle = enum(u8) {
    wheel = 0,
    buttons = 1,
};

pub const ControlSlot = enum(u8) {
    wheel = 0,
    steer_left = 1,
    steer_right = 2,
    gas = 3,
    brake = 4,
    handbrake = 5,
    shift_up = 6,
    shift_down = 7,

    pub const COUNT: usize = 8;

    pub fn label(self: ControlSlot) []const u8 {
        return switch (self) {
            .wheel => "STEER WHEEL",
            .steer_left => "STEER LEFT",
            .steer_right => "STEER RIGHT",
            .gas => "GAS PEDAL",
            .brake => "BRAKE PEDAL",
            .handbrake => "E-BRAKE",
            .shift_up => "SHIFT + UP",
            .shift_down => "SHIFT - DN",
        };
    }
};

/// Per-control normalized custom position & size override (adapts cleanly to any screen aspect!).
pub const ControlCustom = struct {
    has_pos: bool = false,
    nx: f32 = 0.5, // normalized screen center X (0..1)
    ny: f32 = 0.5, // normalized screen center Y (0..1)
    scale: f32 = 1.0, // 0.65 .. 1.50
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

inline fn applyRectCustom(base: Rect, c: ControlCustom, screen_w: f32, screen_h: f32) Rect {
    const sc = math.clamp(c.scale, 0.65, 1.50);
    const nw = base.w * sc;
    const nh = base.h * sc;
    const target_cx = if (c.has_pos) c.nx * screen_w else base.cx();
    const target_cy = if (c.has_pos) c.ny * screen_h else base.cy();
    const x = math.clamp(target_cx - nw * 0.5, 6.0, @max(6.0, screen_w - nw - 6.0));
    const y = math.clamp(target_cy - nh * 0.5, 6.0, @max(6.0, screen_h - nh - 6.0));
    return .{ .x = x, .y = y, .w = nw, .h = nh };
}

/// Computed screen-space layout for all touch controls (origin top-left, pixels).
pub const HudLayout = struct {
    w: f32,
    h: f32,

    // Driving controls (respect user's custom drag positions & sizes!)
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
    set_edit_controls_rect: Rect,
    set_reset_rect: Rect,
    set_close_rect: Rect,

    // Control Layout Editor Floating Top Bar
    edit_bar_rect: Rect,
    edit_size_dn_rect: Rect,
    edit_size_up_rect: Rect,
    edit_steer_rect: Rect,
    edit_reset_rect: Rect,
    edit_done_rect: Rect,

    pub fn slotRect(self: HudLayout, slot: ControlSlot) Rect {
        return switch (slot) {
            .wheel => .{
                .x = self.wheel_cx - self.wheel_r,
                .y = self.wheel_cy - self.wheel_r,
                .w = self.wheel_r * 2.0,
                .h = self.wheel_r * 2.0,
            },
            .steer_left => self.steer_left_rect,
            .steer_right => self.steer_right_rect,
            .gas => self.gas_rect,
            .brake => self.brake_rect,
            .handbrake => self.handbrake_rect,
            .shift_up => self.shift_up_rect,
            .shift_down => self.shift_down_rect,
        };
    }

    pub fn compute(width: f32, height: f32, custom: *const [ControlSlot.COUNT]ControlCustom) HudLayout {
        const w = @max(width, 320.0);
        const h = @max(height, 240.0);
        const u = @min(w / 16.0, h / 9.0);
        const pad = u * 0.35;

        // Default bottom-left: Steering Wheel & Steer Arrows
        const def_wheel_r = u * 1.48;
        const def_wheel_cx = pad + def_wheel_r + u * 0.25;
        const def_wheel_cy = h - pad - def_wheel_r - u * 0.15;

        const wc = custom[@intFromEnum(ControlSlot.wheel)];
        const wheel_r = def_wheel_r * math.clamp(wc.scale, 0.65, 1.50);
        const wheel_cx = math.clamp(if (wc.has_pos) wc.nx * w else def_wheel_cx, wheel_r + 6.0, @max(wheel_r + 6.0, w - wheel_r - 6.0));
        const wheel_cy = math.clamp(if (wc.has_pos) wc.ny * h else def_wheel_cy, wheel_r + 6.0, @max(wheel_r + 6.0, h - wheel_r - 6.0));

        const btn_w = u * 1.65;
        const btn_h = u * 1.55;
        const def_sl = Rect{
            .x = pad + u * 0.1,
            .y = h - pad - btn_h - u * 0.25,
            .w = btn_w,
            .h = btn_h,
        };
        const def_sr = Rect{
            .x = def_sl.x + btn_w + u * 0.28,
            .y = def_sl.y,
            .w = btn_w,
            .h = btn_h,
        };
        const steer_left_rect = applyRectCustom(def_sl, custom[@intFromEnum(ControlSlot.steer_left)], w, h);
        const steer_right_rect = applyRectCustom(def_sr, custom[@intFromEnum(ControlSlot.steer_right)], w, h);

        // Default bottom-right: Gas, Brake, Handbrake, Manual Shift Paddles
        const gas_w = u * 1.38;
        const gas_h = u * 2.55;
        const def_gas = Rect{
            .x = w - pad - gas_w - u * 0.1,
            .y = h - pad - gas_h - u * 0.15,
            .w = gas_w,
            .h = gas_h,
        };

        const brake_w = u * 1.48;
        const brake_h = u * 1.78;
        const def_brake = Rect{
            .x = def_gas.x - brake_w - u * 0.32,
            .y = h - pad - brake_h - u * 0.15,
            .w = brake_w,
            .h = brake_h,
        };

        const hb_w = u * 1.32;
        const hb_h = u * 1.28;
        const def_hb = Rect{
            .x = def_brake.x - hb_w - u * 0.30,
            .y = h - pad - hb_h - u * 0.22,
            .w = hb_w,
            .h = hb_h,
        };

        const sh_w = u * 1.22;
        const sh_h = u * 0.96;
        const def_sh_up = Rect{
            .x = def_gas.x + (gas_w - sh_w) * 0.5,
            .y = def_gas.y - sh_h - u * 0.25,
            .w = sh_w,
            .h = sh_h,
        };
        const def_sh_dn = Rect{
            .x = def_brake.x + (brake_w - sh_w) * 0.5,
            .y = def_brake.y - sh_h - u * 0.25,
            .w = sh_w,
            .h = sh_h,
        };

        const gas_rect = applyRectCustom(def_gas, custom[@intFromEnum(ControlSlot.gas)], w, h);
        const brake_rect = applyRectCustom(def_brake, custom[@intFromEnum(ControlSlot.brake)], w, h);
        const handbrake_rect = applyRectCustom(def_hb, custom[@intFromEnum(ControlSlot.handbrake)], w, h);
        const shift_up_rect = applyRectCustom(def_sh_up, custom[@intFromEnum(ControlSlot.shift_up)], w, h);
        const shift_down_rect = applyRectCustom(def_sh_dn, custom[@intFromEnum(ControlSlot.shift_down)], w, h);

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

        // Garage / Title Screen UI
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

        // Centered Settings Modal Panel (with Sliders + Edit Controls button!)
        const sp_w = u * 8.6;
        const sp_h = u * 7.25;
        const sp_x = (w - sp_w) * 0.5;
        const sp_y = (h - sp_h) * 0.5;
        const settings_panel_rect = Rect{ .x = sp_x, .y = sp_y, .w = sp_w, .h = sp_h };

        const sl_pad = u * 0.65;
        const sl_w = sp_w - sl_pad * 2.0;
        const sl_h = u * 0.72;
        const sens_slider_rect = Rect{ .x = sp_x + sl_pad, .y = sp_y + u * 1.38, .w = sl_w, .h = sl_h };
        const fov_slider_rect = Rect{ .x = sp_x + sl_pad, .y = sp_y + u * 2.66, .w = sl_w, .h = sl_h };

        const set_btn_w = (sl_w - u * 0.32) * 0.5;
        const set_btn_h = u * 0.76;
        const set_tx_rect = Rect{ .x = sp_x + sl_pad, .y = sp_y + u * 3.74, .w = set_btn_w, .h = set_btn_h };
        const set_steer_rect = Rect{ .x = sp_x + sl_pad + set_btn_w + u * 0.32, .y = set_tx_rect.y, .w = set_btn_w, .h = set_btn_h };

        // Full-width prominent EDIT CONTROLS LAYOUT button!
        const set_edit_controls_rect = Rect{ .x = sp_x + sl_pad, .y = sp_y + u * 4.74, .w = sl_w, .h = u * 0.84 };

        const set_reset_rect = Rect{ .x = sp_x + sl_pad, .y = sp_y + sp_h - u * 1.10, .w = u * 2.60, .h = u * 0.80 };
        const set_close_rect = Rect{ .x = sp_x + sp_w - sl_pad - u * 3.15, .y = set_reset_rect.y, .w = u * 3.15, .h = u * 0.80 };

        // Control Editor Floating Top Toolbar (leaves 80%+ of screen wide open for dragging!)
        const eb_w = @min(w - pad * 2.0, u * 12.6);
        const eb_h = u * 1.32;
        const eb_x = (w - eb_w) * 0.5;
        const eb_y = pad * 0.45;
        const edit_bar_rect = Rect{ .x = eb_x, .y = eb_y, .w = eb_w, .h = eb_h };

        const ebtn_y = eb_y + u * 0.50;
        const ebtn_h = u * 0.68;
        const edit_size_dn_rect = Rect{ .x = eb_x + u * 0.24, .y = ebtn_y, .w = u * 1.55, .h = ebtn_h };
        const edit_size_up_rect = Rect{ .x = edit_size_dn_rect.x + edit_size_dn_rect.w + u * 0.16, .y = ebtn_y, .w = u * 1.55, .h = ebtn_h };
        const edit_steer_rect = Rect{ .x = edit_size_up_rect.x + edit_size_up_rect.w + u * 0.26, .y = ebtn_y, .w = u * 2.35, .h = ebtn_h };
        const edit_done_rect = Rect{ .x = eb_x + eb_w - u * 0.24 - u * 2.05, .y = ebtn_y, .w = u * 2.05, .h = ebtn_h };
        const edit_reset_rect = Rect{ .x = edit_done_rect.x - u * 0.18 - u * 1.85, .y = ebtn_y, .w = u * 1.85, .h = ebtn_h };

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
            .set_edit_controls_rect = set_edit_controls_rect,
            .set_reset_rect = set_reset_rect,
            .set_close_rect = set_close_rect,
            .edit_bar_rect = edit_bar_rect,
            .edit_size_dn_rect = edit_size_dn_rect,
            .edit_size_up_rect = edit_size_up_rect,
            .edit_steer_rect = edit_steer_rect,
            .edit_reset_rect = edit_reset_rect,
            .edit_done_rect = edit_done_rect,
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

    // User's custom draggable HUD layout (persists across Garage <-> Driving!)
    custom_controls: [ControlSlot.COUNT]ControlCustom = @splat(.{}),

    // Control Editor drag & selection state
    editor_selected: ControlSlot = .gas,
    editor_drag_slot: i8 = -1,
    editor_drag_pointer_id: i32 = -1,
    editor_drag_off_x: f32 = 0.0,
    editor_drag_off_y: f32 = 0.0,

    // Active touch visual feedback states for HUD rendering
    ui_steer_val: f32 = 0.0,
    ui_gas_pressed: bool = false,
    ui_brake_pressed: bool = false,
    ui_hb_pressed: bool = false,
    ui_shift_up_flash: f32 = 0.0,
    ui_shift_down_flash: f32 = 0.0,

    // Active pointer ownership for Steering Wheel & Settings Sliders
    wheel_pointer_id: i32 = -1,
    slider_pointer_id: i32 = -1,
    active_slider: u8 = 0, // 0=none, 1=sensitivity, 2=fov

    pub fn resetCustomControls(self: *InputManager) void {
        self.custom_controls = @splat(.{});
        self.editor_drag_slot = -1;
        self.editor_drag_pointer_id = -1;
    }

    pub fn adjustSelectedScale(self: *InputManager, delta: f32) void {
        const idx = @intFromEnum(self.editor_selected);
        self.custom_controls[idx].scale = math.clamp(self.custom_controls[idx].scale + delta, 0.65, 1.50);
    }

    pub fn onTouchDown(self: *InputManager, id: i32, x: f32, y: f32) void {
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
                if (self.editor_drag_pointer_id == id) {
                    self.editor_drag_pointer_id = -1;
                    self.editor_drag_slot = -1;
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

    /// Interactive Control Layout Editor drag handler — lets user pick up & move any control freely!
    pub fn updateControlEditorDrag(self: *InputManager, layout: HudLayout) bool {
        var changed = false;
        for (self.touches) |t| {
            if (!t.active) continue;

            // Start dragging a control on touch-down (skip touches inside top toolbar!)
            if (self.editor_drag_slot == -1 and t.just_pressed and !layout.edit_bar_rect.contains(t.x, t.y)) {
                // Check visible controls in priority order (smaller buttons first so overlapping buttons are easy to grab!)
                const order = [_]ControlSlot{
                    .shift_up,
                    .shift_down,
                    .handbrake,
                    .brake,
                    .gas,
                    .steer_left,
                    .steer_right,
                    .wheel,
                };
                for (order) |slot| {
                    if (slot == .wheel and self.steer_style != .wheel) continue;
                    if ((slot == .steer_left or slot == .steer_right) and self.steer_style != .buttons) continue;

                    const r = layout.slotRect(slot);
                    if (r.contains(t.x, t.y)) {
                        self.editor_selected = slot;
                        self.editor_drag_slot = @intCast(@intFromEnum(slot));
                        self.editor_drag_pointer_id = t.id;
                        self.editor_drag_off_x = r.cx() - t.x;
                        self.editor_drag_off_y = r.cy() - t.y;
                        break;
                    }
                }
            }

            // Smoothly drag active control to finger/cursor position!
            if (self.editor_drag_slot >= 0 and self.editor_drag_pointer_id == t.id) {
                const idx: usize = @intCast(self.editor_drag_slot);
                const new_cx = t.x + self.editor_drag_off_x;
                const new_cy = t.y + self.editor_drag_off_y;
                self.custom_controls[idx].has_pos = true;
                self.custom_controls[idx].nx = math.clamp(new_cx / @max(layout.w, 1.0), 0.02, 0.98);
                self.custom_controls[idx].ny = math.clamp(new_cy / @max(layout.h, 1.0), 0.05, 0.96);
                changed = true;
            }
        }
        return changed;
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
