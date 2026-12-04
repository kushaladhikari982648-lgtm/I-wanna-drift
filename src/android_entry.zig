const game_mod = @import("core/game.zig");
const renderer_mod = @import("render/renderer.zig");

var g_state: game_mod.GameState = undefined;
var g_renderer: renderer_mod.Renderer = undefined;
var g_state_ready: bool = false;

export fn iwannadrift_init_gl(width: f32, height: f32) void {
    if (!g_state_ready) {
        g_state.init(width, height);
        g_state_ready = true;
    } else {
        g_state.resize(width, height);
    }
    // Always re-upload GPU shaders, VBOs & logo texture when EGL context is (re)created!
    g_renderer.init(&g_state);
}

export fn iwannadrift_resize(width: f32, height: f32) void {
    if (!g_state_ready) return;
    g_state.resize(width, height);
}

export fn iwannadrift_frame(dt: f32) void {
    if (!g_state_ready) return;
    g_state.step(dt);
    g_renderer.render(&g_state);
}

export fn iwannadrift_touch_down(id: i32, x: f32, y: f32) void {
    if (!g_state_ready) return;
    g_state.input.onTouchDown(id, x, y);
}

export fn iwannadrift_touch_move(id: i32, x: f32, y: f32) void {
    if (!g_state_ready) return;
    g_state.input.onTouchMove(id, x, y);
}

export fn iwannadrift_touch_up(id: i32) void {
    if (!g_state_ready) return;
    g_state.input.onTouchUp(id);
}

export fn iwannadrift_get_audio(out: *game_mod.AudioParams) void {
    if (!g_state_ready) {
        out.* = .{};
        return;
    }
    out.* = g_state.getAudioParams();
}
