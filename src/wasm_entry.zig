const game_mod = @import("core/game.zig");
const renderer_mod = @import("render/renderer.zig");

var g_state: game_mod.GameState = undefined;
var g_renderer: renderer_mod.Renderer = undefined;
var g_audio: game_mod.AudioParams = .{};

export fn game_init(width: f32, height: f32) void {
    g_state.init(width, height);
    g_renderer.init(&g_state);
}

export fn game_resize(width: f32, height: f32) void {
    g_state.resize(width, height);
}

export fn game_step_and_render(dt: f32) void {
    g_state.step(dt);
    g_audio = g_state.getAudioParams();
    g_renderer.render(&g_state);
}

export fn game_touch_down(id: i32, x: f32, y: f32) void {
    g_state.input.onTouchDown(id, x, y);
}

export fn game_touch_move(id: i32, x: f32, y: f32) void {
    g_state.input.onTouchMove(id, x, y);
}

export fn game_touch_up(id: i32) void {
    g_state.input.onTouchUp(id);
}

/// Key codes mapped from browser JS:
/// 1=Left, 2=Right, 3=Gas, 4=Brake, 5=Handbrake,
/// 6=ShiftUp, 7=ShiftDown, 8=ToggleTx, 9=ToggleSteer, 10=Cam, 11=Reset, 12=Menu
export fn game_key(code: i32, down: u8) void {
    const is_down = down != 0;
    const k = &g_state.input.keys;
    switch (code) {
        1 => k.left = is_down,
        2 => k.right = is_down,
        3 => k.gas = is_down,
        4 => k.brake = is_down,
        5 => k.handbrake = is_down,
        6 => if (is_down) {
            k.shift_up_edge = true;
        },
        7 => if (is_down) {
            k.shift_down_edge = true;
        },
        8 => if (is_down) {
            k.toggle_tx_edge = true;
        },
        9 => if (is_down) {
            k.toggle_steer_edge = true;
        },
        10 => if (is_down) {
            k.cycle_cam_edge = true;
        },
        11 => if (is_down) {
            k.reset_edge = true;
        },
        12 => if (is_down) {
            k.toggle_menu_edge = true;
        },
        else => {},
    }
}

export fn game_audio_ptr() [*]const f32 {
    return @ptrCast(&g_audio);
}

export fn game_get_mode() u8 {
    return @intFromEnum(g_state.mode);
}

export fn game_get_car_id() u8 {
    return @intFromEnum(g_state.selected_car);
}

export fn game_get_speed_kmh() f32 {
    return g_state.car.speed_kmh;
}

export fn game_get_drift_angle() f32 {
    return g_state.car.drift_angle_deg;
}

export fn game_get_gear() i32 {
    return @intCast(g_state.car.gear);
}

export fn game_get_tx_mode() u8 {
    return @intFromEnum(g_state.car.tx_mode);
}

export fn game_get_settings_open() u8 {
    return if (g_state.settings_open) 1 else 0;
}

export fn game_get_sensitivity() f32 {
    return g_state.steer_sensitivity;
}

export fn game_get_fov() f32 {
    return g_state.fov_deg;
}

export fn game_get_edit_controls_open() u8 {
    return if (g_state.edit_controls_open) 1 else 0;
}

export fn game_set_sensitivity(v: f32) void {
    g_state.steer_sensitivity = if (v < 0.40) 0.40 else if (v > 2.00) 2.00 else v;
}

export fn game_set_fov(v: f32) void {
    g_state.fov_deg = if (v < 45.0) 45.0 else if (v > 85.0) 85.0 else v;
}

export fn game_get_ctrl_has_pos(slot: u8) u8 {
    if (slot >= 8) return 0;
    return if (g_state.input.custom_controls[slot].has_pos) 1 else 0;
}

export fn game_get_ctrl_nx(slot: u8) f32 {
    if (slot >= 8) return 0.5;
    return g_state.input.custom_controls[slot].nx;
}

export fn game_get_ctrl_ny(slot: u8) f32 {
    if (slot >= 8) return 0.5;
    return g_state.input.custom_controls[slot].ny;
}

export fn game_get_ctrl_scale(slot: u8) f32 {
    if (slot >= 8) return 1.0;
    return g_state.input.custom_controls[slot].scale;
}

export fn game_set_ctrl_slot(slot: u8, has_pos: u8, nx: f32, ny: f32, scale: f32) void {
    if (slot >= 8) return;
    g_state.input.custom_controls[slot] = .{
        .has_pos = has_pos != 0,
        .nx = nx,
        .ny = ny,
        .scale = scale,
    };
    g_state.recomputeLayout();
}
