const builtin = @import("builtin");

pub const is_wasm = builtin.cpu.arch == .wasm32;

// Minimal GLES2 / WebGL1 constants
pub const COLOR_BUFFER_BIT: u32 = 0x00004000;
pub const DEPTH_BUFFER_BIT: u32 = 0x00000100;
pub const TRIANGLES: u32 = 0x0004;
pub const DEPTH_TEST: u32 = 0x0B71;
pub const CULL_FACE: u32 = 0x0B44;
pub const BLEND: u32 = 0x0BE2;
pub const POLYGON_OFFSET_FILL: u32 = 0x8037;
pub const SRC_ALPHA: u32 = 0x0302;
pub const ONE_MINUS_SRC_ALPHA: u32 = 0x0303;
pub const ARRAY_BUFFER: u32 = 0x8892;
pub const STATIC_DRAW: u32 = 0x88E4;
pub const DYNAMIC_DRAW: u32 = 0x88E8;
pub const FLOAT: u32 = 0x1406;
pub const UNSIGNED_BYTE: u32 = 0x1401;
pub const VERTEX_SHADER: u32 = 0x8B31;
pub const FRAGMENT_SHADER: u32 = 0x8B30;
pub const TEXTURE_2D: u32 = 0x0DE1;
pub const TEXTURE0: u32 = 0x84C0;
pub const RGBA: u32 = 0x1908;
pub const TEXTURE_MIN_FILTER: u32 = 0x2801;
pub const TEXTURE_MAG_FILTER: u32 = 0x2800;
pub const TEXTURE_WRAP_S: u32 = 0x2802;
pub const TEXTURE_WRAP_T: u32 = 0x2803;
pub const LINEAR: i32 = 0x2601;
pub const CLAMP_TO_EDGE: i32 = 0x812F;

// Unified thin wrapper so renderer.zig is 100% identical on Native Android GLES2 & WASM WebGL!
const wasm_gl = if (is_wasm) struct {
    extern "gl" fn viewport(x: i32, y: i32, w: i32, h: i32) void;
    extern "gl" fn clearColor(r: f32, g: f32, b: f32, a: f32) void;
    extern "gl" fn clear(mask: u32) void;
    extern "gl" fn enable(cap: u32) void;
    extern "gl" fn disable(cap: u32) void;
    extern "gl" fn depthMask(flag: u8) void;
    extern "gl" fn blendFunc(sfactor: u32, dfactor: u32) void;
    extern "gl" fn polygonOffset(factor: f32, units: f32) void;
    extern "gl" fn createProgramFromSrc(vs_ptr: [*]const u8, vs_len: usize, fs_ptr: [*]const u8, fs_len: usize) u32;
    extern "gl" fn useProgram(prog: u32) void;
    extern "gl" fn getAttribLocation(prog: u32, name_ptr: [*]const u8, name_len: usize) i32;
    extern "gl" fn getUniformLocation(prog: u32, name_ptr: [*]const u8, name_len: usize) i32;
    extern "gl" fn createBuffer() u32;
    extern "gl" fn bindBuffer(target: u32, buf: u32) void;
    extern "gl" fn bufferData(target: u32, data_ptr: [*]const u8, byte_len: usize, usage: u32) void;
    extern "gl" fn enableVertexAttribArray(loc: u32) void;
    extern "gl" fn disableVertexAttribArray(loc: u32) void;
    extern "gl" fn vertexAttribPointer(loc: u32, size: i32, typ: u32, norm: u8, stride: i32, offset: usize) void;
    extern "gl" fn uniformMatrix4fv(loc: i32, mat_ptr: [*]const f32) void;
    extern "gl" fn uniform2f(loc: i32, x: f32, y: f32) void;
    extern "gl" fn uniform3f(loc: i32, x: f32, y: f32, z: f32) void;
    extern "gl" fn uniform4f(loc: i32, x: f32, y: f32, z: f32, w: f32) void;
    extern "gl" fn uniform1f(loc: i32, x: f32) void;
    extern "gl" fn uniform1i(loc: i32, x: i32) void;
    extern "gl" fn drawArrays(mode: u32, first: i32, count: i32) void;
    extern "gl" fn createTextureRGBA(w: i32, h: i32, data_ptr: [*]const u8, byte_len: usize) u32;
    extern "gl" fn bindTexture2D(slot: u32, tex: u32) void;
} else struct {
    extern fn glViewport(x: i32, y: i32, w: i32, h: i32) callconv(.c) void;
    extern fn glClearColor(r: f32, g: f32, b: f32, a: f32) callconv(.c) void;
    extern fn glClear(mask: u32) callconv(.c) void;
    extern fn glEnable(cap: u32) callconv(.c) void;
    extern fn glDisable(cap: u32) callconv(.c) void;
    extern fn glDepthMask(flag: u8) callconv(.c) void;
    extern fn glBlendFunc(sfactor: u32, dfactor: u32) callconv(.c) void;
    extern fn glPolygonOffset(factor: f32, units: f32) callconv(.c) void;
    extern fn glCreateShader(typ: u32) callconv(.c) u32;
    extern fn glShaderSource(shader: u32, count: i32, strings: [*]const [*]const u8, lengths: ?[*]const i32) callconv(.c) void;
    extern fn glCompileShader(shader: u32) callconv(.c) void;
    extern fn glCreateProgram() callconv(.c) u32;
    extern fn glAttachShader(prog: u32, shader: u32) callconv(.c) void;
    extern fn glLinkProgram(prog: u32) callconv(.c) void;
    extern fn glDeleteShader(shader: u32) callconv(.c) void;
    extern fn glUseProgram(prog: u32) callconv(.c) void;
    extern fn glGetAttribLocation(prog: u32, name: [*:0]const u8) callconv(.c) i32;
    extern fn glGetUniformLocation(prog: u32, name: [*:0]const u8) callconv(.c) i32;
    extern fn glGenBuffers(n: i32, bufs: [*]u32) callconv(.c) void;
    extern fn glBindBuffer(target: u32, buf: u32) callconv(.c) void;
    extern fn glBufferData(target: u32, size: isize, data: ?*const anyopaque, usage: u32) callconv(.c) void;
    extern fn glEnableVertexAttribArray(loc: u32) callconv(.c) void;
    extern fn glDisableVertexAttribArray(loc: u32) callconv(.c) void;
    extern fn glVertexAttribPointer(loc: u32, size: i32, typ: u32, norm: u8, stride: i32, offset: ?*const anyopaque) callconv(.c) void;
    extern fn glUniformMatrix4fv(loc: i32, count: i32, transpose: u8, val: [*]const f32) callconv(.c) void;
    extern fn glUniform2f(loc: i32, x: f32, y: f32) callconv(.c) void;
    extern fn glUniform3f(loc: i32, x: f32, y: f32, z: f32) callconv(.c) void;
    extern fn glUniform4f(loc: i32, x: f32, y: f32, z: f32, w: f32) callconv(.c) void;
    extern fn glUniform1f(loc: i32, x: f32) callconv(.c) void;
    extern fn glUniform1i(loc: i32, x: i32) callconv(.c) void;
    extern fn glDrawArrays(mode: u32, first: i32, count: i32) callconv(.c) void;
    extern fn glGenTextures(n: i32, tex: [*]u32) callconv(.c) void;
    extern fn glActiveTexture(tex: u32) callconv(.c) void;
    extern fn glBindTexture(target: u32, tex: u32) callconv(.c) void;
    extern fn glTexParameteri(target: u32, pname: u32, param: i32) callconv(.c) void;
    extern fn glTexImage2D(target: u32, level: i32, internal: i32, w: i32, h: i32, border: i32, fmt: u32, typ: u32, data: ?*const anyopaque) callconv(.c) void;
};

pub fn viewport(x: i32, y: i32, w: i32, h: i32) void {
    if (is_wasm) wasm_gl.viewport(x, y, w, h) else wasm_gl.glViewport(x, y, w, h);
}

pub fn clearColor(r: f32, g: f32, b: f32, a: f32) void {
    if (is_wasm) wasm_gl.clearColor(r, g, b, a) else wasm_gl.glClearColor(r, g, b, a);
}

pub fn clear(mask: u32) void {
    if (is_wasm) wasm_gl.clear(mask) else wasm_gl.glClear(mask);
}

pub fn enable(cap: u32) void {
    if (is_wasm) wasm_gl.enable(cap) else wasm_gl.glEnable(cap);
}

pub fn disable(cap: u32) void {
    if (is_wasm) wasm_gl.disable(cap) else wasm_gl.glDisable(cap);
}

pub fn depthMask(write: bool) void {
    const f: u8 = if (write) 1 else 0;
    if (is_wasm) wasm_gl.depthMask(f) else wasm_gl.glDepthMask(f);
}

pub fn blendFunc(s: u32, d: u32) void {
    if (is_wasm) wasm_gl.blendFunc(s, d) else wasm_gl.glBlendFunc(s, d);
}

pub fn polygonOffset(factor: f32, units: f32) void {
    if (is_wasm) wasm_gl.polygonOffset(factor, units) else wasm_gl.glPolygonOffset(factor, units);
}

pub fn createProgram(vs: []const u8, fs: []const u8) u32 {
    if (is_wasm) {
        return wasm_gl.createProgramFromSrc(vs.ptr, vs.len, fs.ptr, fs.len);
    } else {
        const vsh = wasm_gl.glCreateShader(VERTEX_SHADER);
        const v_ptrs = [_][*]const u8{vs.ptr};
        const v_lens = [_]i32{@intCast(vs.len)};
        wasm_gl.glShaderSource(vsh, 1, &v_ptrs, &v_lens);
        wasm_gl.glCompileShader(vsh);

        const fsh = wasm_gl.glCreateShader(FRAGMENT_SHADER);
        const f_ptrs = [_][*]const u8{fs.ptr};
        const f_lens = [_]i32{@intCast(fs.len)};
        wasm_gl.glShaderSource(fsh, 1, &f_ptrs, &f_lens);
        wasm_gl.glCompileShader(fsh);

        const prog = wasm_gl.glCreateProgram();
        wasm_gl.glAttachShader(prog, vsh);
        wasm_gl.glAttachShader(prog, fsh);
        wasm_gl.glLinkProgram(prog);
        wasm_gl.glDeleteShader(vsh);
        wasm_gl.glDeleteShader(fsh);
        return prog;
    }
}

pub fn useProgram(prog: u32) void {
    if (is_wasm) wasm_gl.useProgram(prog) else wasm_gl.glUseProgram(prog);
}

pub fn getAttribLocation(prog: u32, comptime name: [:0]const u8) i32 {
    if (is_wasm) return wasm_gl.getAttribLocation(prog, name.ptr, name.len);
    return wasm_gl.glGetAttribLocation(prog, name.ptr);
}

pub fn getUniformLocation(prog: u32, comptime name: [:0]const u8) i32 {
    if (is_wasm) return wasm_gl.getUniformLocation(prog, name.ptr, name.len);
    return wasm_gl.glGetUniformLocation(prog, name.ptr);
}

pub fn createBuffer() u32 {
    if (is_wasm) return wasm_gl.createBuffer();
    var id: u32 = 0;
    wasm_gl.glGenBuffers(1, @ptrCast(&id));
    return id;
}

pub fn bindBuffer(buf: u32) void {
    if (is_wasm) wasm_gl.bindBuffer(ARRAY_BUFFER, buf) else wasm_gl.glBindBuffer(ARRAY_BUFFER, buf);
}

pub fn bufferData(comptime T: type, slice: []const T, usage: u32) void {
    const bytes = slice.len * @sizeOf(T);
    if (is_wasm) {
        wasm_gl.bufferData(ARRAY_BUFFER, @ptrCast(slice.ptr), bytes, usage);
    } else {
        wasm_gl.glBufferData(ARRAY_BUFFER, @intCast(bytes), @ptrCast(slice.ptr), usage);
    }
}

pub fn enableVertexAttribArray(loc: i32) void {
    if (loc < 0) return;
    if (is_wasm) wasm_gl.enableVertexAttribArray(@intCast(loc)) else wasm_gl.glEnableVertexAttribArray(@intCast(loc));
}

pub fn disableVertexAttribArray(loc: i32) void {
    if (loc < 0) return;
    if (is_wasm) wasm_gl.disableVertexAttribArray(@intCast(loc)) else wasm_gl.glDisableVertexAttribArray(@intCast(loc));
}

pub fn vertexAttribPointer(loc: i32, size: i32, stride: i32, offset: usize) void {
    if (loc < 0) return;
    if (is_wasm) {
        wasm_gl.vertexAttribPointer(@intCast(loc), size, FLOAT, 0, stride, offset);
    } else {
        const ptr: ?*const anyopaque = if (offset == 0) null else @ptrFromInt(offset);
        wasm_gl.glVertexAttribPointer(@intCast(loc), size, FLOAT, 0, stride, ptr);
    }
}

pub fn uniformMat4(loc: i32, m: *const [16]f32) void {
    if (loc < 0) return;
    if (is_wasm) wasm_gl.uniformMatrix4fv(loc, m) else wasm_gl.glUniformMatrix4fv(loc, 1, 0, m);
}

pub fn uniform2f(loc: i32, x: f32, y: f32) void {
    if (loc < 0) return;
    if (is_wasm) wasm_gl.uniform2f(loc, x, y) else wasm_gl.glUniform2f(loc, x, y);
}

pub fn uniform3f(loc: i32, x: f32, y: f32, z: f32) void {
    if (loc < 0) return;
    if (is_wasm) wasm_gl.uniform3f(loc, x, y, z) else wasm_gl.glUniform3f(loc, x, y, z);
}

pub fn uniform4f(loc: i32, x: f32, y: f32, z: f32, w: f32) void {
    if (loc < 0) return;
    if (is_wasm) wasm_gl.uniform4f(loc, x, y, z, w) else wasm_gl.glUniform4f(loc, x, y, z, w);
}

pub fn uniform1f(loc: i32, x: f32) void {
    if (loc < 0) return;
    if (is_wasm) wasm_gl.uniform1f(loc, x) else wasm_gl.glUniform1f(loc, x);
}

pub fn uniform1i(loc: i32, x: i32) void {
    if (loc < 0) return;
    if (is_wasm) wasm_gl.uniform1i(loc, x) else wasm_gl.glUniform1i(loc, x);
}

pub fn drawArrays(count: usize) void {
    if (count == 0) return;
    if (is_wasm) wasm_gl.drawArrays(TRIANGLES, 0, @intCast(count)) else wasm_gl.glDrawArrays(TRIANGLES, 0, @intCast(count));
}

pub fn createTextureRGBA(w: i32, h: i32, rgba: []const u8) u32 {
    if (is_wasm) {
        return wasm_gl.createTextureRGBA(w, h, rgba.ptr, rgba.len);
    } else {
        var tex: u32 = 0;
        wasm_gl.glGenTextures(1, @ptrCast(&tex));
        wasm_gl.glBindTexture(TEXTURE_2D, tex);
        wasm_gl.glTexParameteri(TEXTURE_2D, TEXTURE_MIN_FILTER, LINEAR);
        wasm_gl.glTexParameteri(TEXTURE_2D, TEXTURE_MAG_FILTER, LINEAR);
        wasm_gl.glTexParameteri(TEXTURE_2D, TEXTURE_WRAP_S, CLAMP_TO_EDGE);
        wasm_gl.glTexParameteri(TEXTURE_2D, TEXTURE_WRAP_T, CLAMP_TO_EDGE);
        wasm_gl.glTexImage2D(TEXTURE_2D, 0, @intCast(RGBA), w, h, 0, RGBA, UNSIGNED_BYTE, @ptrCast(rgba.ptr));
        return tex;
    }
}

pub fn bindTexture2D(tex: u32) void {
    if (is_wasm) {
        wasm_gl.bindTexture2D(0, tex);
    } else {
        wasm_gl.glActiveTexture(TEXTURE0);
        wasm_gl.glBindTexture(TEXTURE_2D, tex);
    }
}
