const std = @import("std");
const math = @import("../core/math.zig");
const cars = @import("../core/cars.zig");
const mesh_mod = @import("../core/mesh.zig");
const font = @import("../core/font.zig");
const input_mod = @import("../core/input.zig");
const game_mod = @import("../core/game.zig");
const gl = @import("gl_api.zig");

const Vec3 = math.Vec3;
const Mat4 = math.Mat4;
const Vertex = mesh_mod.Vertex;
const Rect = input_mod.Rect;
const GameState = game_mod.GameState;

const LOGO_RGBA: []const u8 = @embedFile("../core/logo_128.rgba");

// =========================================================================
// GLSL ES 1.00 Shaders (100% compatible with OpenGL ES 2.0 & WebGL 1.0)
// =========================================================================
const VS_3D =
    \\precision mediump float;
    \\attribute vec3 aPos;
    \\attribute vec3 aNorm;
    \\attribute vec3 aCol;
    \\uniform mat4 uMVP;
    \\uniform mat4 uModel;
    \\varying vec3 vNorm;
    \\varying vec3 vCol;
    \\varying float vDist;
    \\void main() {
    \\    vec4 worldPos = uModel * vec4(aPos, 1.0);
    \\    vec4 clipPos = uMVP * vec4(aPos, 1.0);
    \\    gl_Position = clipPos;
    \\    vNorm = normalize((uModel * vec4(aNorm, 0.0)).xyz);
    \\    vCol = aCol;
    \\    vDist = clipPos.z;
    \\}
;

const FS_3D =
    \\precision mediump float;
    \\varying vec3 vNorm;
    \\varying vec3 vCol;
    \\varying float vDist;
    \\uniform vec4 uTint;
    \\uniform vec3 uFogCol;
    \\uniform float uUnlit;
    \\void main() {
    \\    vec3 n = normalize(vNorm);
    \\    vec3 sunDir = normalize(vec3(0.45, 0.82, 0.35));
    \\    float ndl = dot(n, sunDir);
    \\    // FR-Legends-inspired crisp stylized 2-tone cel + hemisphere low-poly shading!
    \\    float cel = smoothstep(-0.08, 0.08, ndl) * 0.42 + smoothstep(0.48, 0.62, ndl) * 0.22;
    \\    float hemi = clamp(n.y * 0.5 + 0.5, 0.0, 1.0);
    \\    vec3 lit = vCol * (0.48 + cel) + vec3(0.05, 0.08, 0.14) * hemi;
    \\    vec3 baseCol = mix(lit, vCol, uUnlit) * uTint.rgb;
    \\    float fog = clamp((vDist - 130.0) / 210.0, 0.0, 0.85);
    \\    vec3 finalCol = mix(baseCol, uFogCol, fog);
    \\    gl_FragColor = vec4(finalCol, uTint.a);
    \\}
;

const VS_2D =
    \\precision mediump float;
    \\attribute vec2 aPos;
    \\attribute vec2 aUV;
    \\attribute vec4 aCol;
    \\uniform vec2 uScreen;
    \\varying vec2 vUV;
    \\varying vec4 vCol;
    \\void main() {
    \\    vec2 ndc = vec2((aPos.x / uScreen.x) * 2.0 - 1.0, 1.0 - (aPos.y / uScreen.y) * 2.0);
    \\    gl_Position = vec4(ndc, 0.0, 1.0);
    \\    vUV = aUV;
    \\    vCol = aCol;
    \\}
;

const FS_2D =
    \\precision mediump float;
    \\varying vec2 vUV;
    \\varying vec4 vCol;
    \\uniform sampler2D uTex;
    \\uniform float uUseTex;
    \\void main() {
    \\    vec4 texCol = texture2D(uTex, vUV);
    \\    gl_FragColor = mix(vCol, texCol * vCol, uUseTex);
    \\}
;

const HudVert = extern struct {
    x: f32,
    y: f32,
    u: f32,
    v: f32,
    r: f32,
    g: f32,
    b: f32,
    a: f32,
};

const MAX_HUD_VERTS: usize = 24576;
const MAX_SKID_VERTS: usize = game_mod.MAX_SKIDS * 6;

// Static scratch buffers (ZERO heap allocation for ultra-fast low-end mobile performance!)
var s_track_verts: [32768]Vertex = undefined;
var s_car_verts: [2048]Vertex = undefined;
var s_wheel_verts: [512]Vertex = undefined;
var s_brake_verts: [128]Vertex = undefined;
var s_smoke_verts: [128]Vertex = undefined;
var s_skid_verts: [MAX_SKID_VERTS]Vertex = undefined;
var s_hud_verts: [MAX_HUD_VERTS]HudVert = undefined;

pub const Renderer = struct {
    // 3D Shader
    prog3d: u32 = 0,
    a3_pos: i32 = -1,
    a3_norm: i32 = -1,
    a3_col: i32 = -1,
    u3_mvp: i32 = -1,
    u3_model: i32 = -1,
    u3_tint: i32 = -1,
    u3_fog: i32 = -1,
    u3_unlit: i32 = -1,

    // 2D HUD Shader
    prog2d: u32 = 0,
    a2_pos: i32 = -1,
    a2_uv: i32 = -1,
    a2_col: i32 = -1,
    u2_screen: i32 = -1,
    u2_tex: i32 = -1,
    u2_use_tex: i32 = -1,

    // VBOs
    vbo_track: u32 = 0,
    count_track: usize = 0,

    vbo_cars: [cars.CarId.COUNT]u32 = .{ 0, 0 },
    count_cars: [cars.CarId.COUNT]usize = .{ 0, 0 },
    vbo_wheels: [cars.CarId.COUNT]u32 = .{ 0, 0 },
    count_wheels: [cars.CarId.COUNT]usize = .{ 0, 0 },

    vbo_brake: u32 = 0,
    count_brake: usize = 0,
    vbo_smoke: u32 = 0,
    count_smoke: usize = 0,
    vbo_skids: u32 = 0,
    vbo_hud: u32 = 0,

    tex_logo: u32 = 0,
    hud_len: usize = 0,
    initialized: bool = false,

    pub fn init(self: *Renderer, gs: *const GameState) void {
        self.* = .{};

        // 1. Compile 3D & 2D shaders
        self.prog3d = gl.createProgram(VS_3D, FS_3D);
        self.a3_pos = gl.getAttribLocation(self.prog3d, "aPos");
        self.a3_norm = gl.getAttribLocation(self.prog3d, "aNorm");
        self.a3_col = gl.getAttribLocation(self.prog3d, "aCol");
        self.u3_mvp = gl.getUniformLocation(self.prog3d, "uMVP");
        self.u3_model = gl.getUniformLocation(self.prog3d, "uModel");
        self.u3_tint = gl.getUniformLocation(self.prog3d, "uTint");
        self.u3_fog = gl.getUniformLocation(self.prog3d, "uFogCol");
        self.u3_unlit = gl.getUniformLocation(self.prog3d, "uUnlit");

        self.prog2d = gl.createProgram(VS_2D, FS_2D);
        self.a2_pos = gl.getAttribLocation(self.prog2d, "aPos");
        self.a2_uv = gl.getAttribLocation(self.prog2d, "aUV");
        self.a2_col = gl.getAttribLocation(self.prog2d, "aCol");
        self.u2_screen = gl.getUniformLocation(self.prog2d, "uScreen");
        self.u2_tex = gl.getUniformLocation(self.prog2d, "uTex");
        self.u2_use_tex = gl.getUniformLocation(self.prog2d, "uUseTex");

        // 2. Upload static track mesh
        const t_slice = mesh_mod.buildTrackMesh(&gs.track, &s_track_verts);
        self.vbo_track = gl.createBuffer();
        gl.bindBuffer(self.vbo_track);
        gl.bufferData(Vertex, t_slice, gl.STATIC_DRAW);
        self.count_track = t_slice.len;

        // 3. Upload BOTH cars (Kuroda S15 Vipera & Kuroda S13 Kaze) and their custom rims
        for ([_]cars.CarId{ .s15_vipera, .s13_kaze }) |cid| {
            const idx = @intFromEnum(cid);
            const car_slice = mesh_mod.buildCarBodyMesh(cid, &s_car_verts);
            self.vbo_cars[idx] = gl.createBuffer();
            gl.bindBuffer(self.vbo_cars[idx]);
            gl.bufferData(Vertex, car_slice, gl.STATIC_DRAW);
            self.count_cars[idx] = car_slice.len;

            const wh_slice = mesh_mod.buildWheelMesh(cars.getCar(cid).rim_color, &s_wheel_verts);
            self.vbo_wheels[idx] = gl.createBuffer();
            gl.bindBuffer(self.vbo_wheels[idx]);
            gl.bufferData(Vertex, wh_slice, gl.STATIC_DRAW);
            self.count_wheels[idx] = wh_slice.len;
        }

        // 4. Upload brake light & low-poly smoke puff meshes
        const brk_slice = mesh_mod.buildBrakeLightMesh(&s_brake_verts);
        self.vbo_brake = gl.createBuffer();
        gl.bindBuffer(self.vbo_brake);
        gl.bufferData(Vertex, brk_slice, gl.STATIC_DRAW);
        self.count_brake = brk_slice.len;

        const smk_slice = mesh_mod.buildSmokePuffMesh(&s_smoke_verts);
        self.vbo_smoke = gl.createBuffer();
        gl.bindBuffer(self.vbo_smoke);
        gl.bufferData(Vertex, smk_slice, gl.STATIC_DRAW);
        self.count_smoke = smk_slice.len;

        // 5. Dynamic VBOs for skidmarks & 2D HUD
        self.vbo_skids = gl.createBuffer();
        self.vbo_hud = gl.createBuffer();

        // 6. Upload embedded 128x128 I WANNA DRIFT mock logo texture!
        self.tex_logo = gl.createTextureRGBA(128, 128, LOGO_RGBA);
        self.initialized = true;
    }

    pub fn render(self: *Renderer, gs: *const GameState) void {
        if (!self.initialized) return;

        const w: i32 = @intFromFloat(gs.screen_w);
        const h: i32 = @intFromFloat(gs.screen_h);
        gl.viewport(0, 0, w, h);

        // Crisp stylized FR-Legends Japanese sky blue!
        const sky_r: f32 = 0.44;
        const sky_g: f32 = 0.72;
        const sky_b: f32 = 0.96;
        gl.clearColor(sky_r, sky_g, sky_b, 1.0);
        gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);

        // ============================================================
        // PASS 1: 3D LOW-POLY WORLD
        // ============================================================
        gl.enable(gl.DEPTH_TEST);
        gl.depthMask(true);
        gl.disable(gl.CULL_FACE);
        gl.enable(gl.BLEND);
        gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);

        gl.useProgram(self.prog3d);
        gl.uniform3f(self.u3_fog, sky_r, sky_g, sky_b);

        const aspect = gs.screen_w / @max(gs.screen_h, 1.0);
        const fov: f32 = if (gs.mode == .garage) 46.0 * math.DEG2RAD else 58.0 * math.DEG2RAD;
        const proj = Mat4.perspective(fov, aspect, 0.25, 420.0);
        const view = Mat4.lookAt(gs.cam_pos, gs.cam_target, Vec3.init(0, 1, 0));
        const vp = Mat4.mul(proj, view);

        // 1A. Static Track & Scenery
        const id_mat = Mat4.identity();
        self.drawMesh3D(self.vbo_track, self.count_track, &vp, &id_mat, 1, 1, 1, 1, 0.0);

        // 1B. Persistent Rubber Skidmarks on Asphalt
        self.drawSkidmarks(gs, &vp);

        // 1C. Player Car (Body + 4 Animated Cambered Drift Wheels + Glowing Brake Lights)
        self.drawCar(gs, &vp);

        // 1D. Geometric Puffy Tire Smoke & Exhaust Backfire Flames
        gl.depthMask(false);
        for (gs.smoke) |p| {
            if (!p.active) continue;
            const t = math.clamp(p.age / @max(p.life, 0.01), 0.0, 1.0);
            const m = Mat4.mul(
                Mat4.translate(p.x, p.y, p.z),
                Mat4.mul(Mat4.rotateY(p.rot_y), Mat4.scale(p.scale, p.scale * 0.78, p.scale)),
            );
            if (p.is_flame) {
                self.drawMesh3D(self.vbo_smoke, self.count_smoke, &vp, &m, 1.0, 0.48, 0.12, 1.0 - t, 1.0);
            } else {
                const alpha = (1.0 - t) * (1.0 - t) * 0.78;
                self.drawMesh3D(self.vbo_smoke, self.count_smoke, &vp, &m, 0.98, 0.99, 1.0, alpha, 0.15);
            }
        }
        gl.depthMask(true);
        gl.disableVertexAttribArray(self.a3_pos);
        gl.disableVertexAttribArray(self.a3_norm);
        gl.disableVertexAttribArray(self.a3_col);

        // ============================================================
        // PASS 2: 2D MOBILE HUD & MOCK LOGO
        // ============================================================
        self.renderHud(gs);
    }

    fn bindMeshAttribs3D(self: *const Renderer) void {
        const stride: i32 = @sizeOf(Vertex);
        gl.enableVertexAttribArray(self.a3_pos);
        gl.enableVertexAttribArray(self.a3_norm);
        gl.enableVertexAttribArray(self.a3_col);
        gl.vertexAttribPointer(self.a3_pos, 3, stride, 0);
        gl.vertexAttribPointer(self.a3_norm, 3, stride, 12);
        gl.vertexAttribPointer(self.a3_col, 3, stride, 24);
    }

    fn drawMesh3D(
        self: *const Renderer,
        vbo: u32,
        count: usize,
        vp: *const Mat4,
        model: *const Mat4,
        tr: f32,
        tg: f32,
        tb: f32,
        ta: f32,
        unlit: f32,
    ) void {
        if (count == 0) return;
        const mvp = Mat4.mul(vp.*, model.*);
        gl.uniformMat4(self.u3_mvp, &mvp.m);
        gl.uniformMat4(self.u3_model, &model.m);
        gl.uniform4f(self.u3_tint, tr, tg, tb, ta);
        gl.uniform1f(self.u3_unlit, unlit);
        gl.bindBuffer(vbo);
        self.bindMeshAttribs3D();
        gl.drawArrays(count);
    }

    fn drawSkidmarks(self: *const Renderer, gs: *const GameState, vp: *const Mat4) void {
        var n: usize = 0;
        for (gs.skids) |sk| {
            if (!sk.active) continue;
            if (n + 6 > MAX_SKID_VERTS) break;
            const y: f32 = 0.025;
            const c: f32 = 0.07;
            const a0 = Vertex{ .px = sk.x0 - sk.rx, .py = y, .pz = sk.z0 - sk.rz, .nx = 0, .ny = 1, .nz = 0, .r = c, .g = c, .b = c };
            const a1 = Vertex{ .px = sk.x0 + sk.rx, .py = y, .pz = sk.z0 + sk.rz, .nx = 0, .ny = 1, .nz = 0, .r = c, .g = c, .b = c };
            const b1 = Vertex{ .px = sk.x1 + sk.rx, .py = y, .pz = sk.z1 + sk.rz, .nx = 0, .ny = 1, .nz = 0, .r = c, .g = c, .b = c };
            const b0 = Vertex{ .px = sk.x1 - sk.rx, .py = y, .pz = sk.z1 - sk.rz, .nx = 0, .ny = 1, .nz = 0, .r = c, .g = c, .b = c };
            s_skid_verts[n + 0] = a0;
            s_skid_verts[n + 1] = a1;
            s_skid_verts[n + 2] = b1;
            s_skid_verts[n + 3] = a0;
            s_skid_verts[n + 4] = b1;
            s_skid_verts[n + 5] = b0;
            n += 6;
        }
        if (n == 0) return;
        gl.bindBuffer(self.vbo_skids);
        gl.bufferData(Vertex, s_skid_verts[0..n], gl.DYNAMIC_DRAW);
        const id = Mat4.identity();
        self.drawMesh3D(self.vbo_skids, n, vp, &id, 1, 1, 1, 0.72, 1.0);
    }

    fn drawCar(self: *const Renderer, gs: *const GameState, vp: *const Mat4) void {
        const car = &gs.car;
        const cid = @intFromEnum(car.spec.id);

        // Base world chassis transform
        const car_base = Mat4.mul(Mat4.translate(car.x, 0.0, car.z), Mat4.rotateY(car.yaw));

        // Body transform with live realistic suspension pitch & roll!
        const susp = Mat4.mul(
            Mat4.translate(0.0, 0.04, 0.0),
            Mat4.mul(Mat4.rotateZ(car.body_roll), Mat4.rotateX(-car.body_pitch)),
        );
        const body_mat = Mat4.mul(car_base, susp);

        // Hide body in hood cam? Actually seeing the sculpted low-poly hood in hood cam looks awesome!
        self.drawMesh3D(self.vbo_cars[cid], self.count_cars[cid], vp, &body_mat, 1, 1, 1, 1, 0.0);

        // Glowing brake lights when braking or pulling handbrake!
        if (car.brake_light) {
            self.drawMesh3D(self.vbo_brake, self.count_brake, vp, &body_mat, 1.0, 0.15, 0.18, 1.0, 1.0);
        }

        // 4 Animated Drift Wheels (front wheels steer + subtle JDM -5 deg negative drift camber!)
        const hw = car.spec.track_width * 0.5 + 0.06;
        const wheel_defs = [_]struct { x: f32, z: f32, is_front: bool, side_sign: f32 }{
            .{ .x = hw, .z = 1.24, .is_front = true, .side_sign = 1.0 }, // Front Left (+X)
            .{ .x = -hw, .z = 1.24, .is_front = true, .side_sign = -1.0 }, // Front Right (-X)
            .{ .x = hw, .z = -1.26, .is_front = false, .side_sign = 1.0 }, // Rear Left (+X)
            .{ .x = -hw, .z = -1.26, .is_front = false, .side_sign = -1.0 }, // Rear Right (-X)
        };

        for (wheel_defs) |wd| {
            const steer = if (wd.is_front) -car.steer_angle else 0.0;
            const camber = wd.side_sign * (if (wd.is_front) @as(f32, -0.09) else @as(f32, -0.04));
            const spin = if (wd.is_front) car.front_wheel_spin else car.rear_wheel_spin;

            const w_local = Mat4.mul(
                Mat4.translate(wd.x, car.spec.wheel_radius, wd.z),
                Mat4.mul(
                    Mat4.rotateY(steer),
                    Mat4.mul(Mat4.rotateZ(camber), Mat4.rotateX(spin)),
                ),
            );
            const w_mat = Mat4.mul(car_base, w_local);
            self.drawMesh3D(self.vbo_wheels[cid], self.count_wheels[cid], vp, &w_mat, 1, 1, 1, 1, 0.0);
        }
    }

    // =========================================================================
    // 2D BATCHED HUD RENDERER
    // =========================================================================
    fn hudReset(self: *Renderer) void {
        self.hud_len = 0;
    }

    fn hudFlush(self: *Renderer, gs: *const GameState, use_tex: bool) void {
        if (self.hud_len == 0) return;
        gl.useProgram(self.prog2d);
        gl.uniform2f(self.u2_screen, gs.screen_w, gs.screen_h);
        gl.uniform1f(self.u2_use_tex, if (use_tex) 1.0 else 0.0);
        if (use_tex) {
            gl.bindTexture2D(self.tex_logo);
            gl.uniform1i(self.u2_tex, 0);
        }
        gl.bindBuffer(self.vbo_hud);
        gl.bufferData(HudVert, s_hud_verts[0..self.hud_len], gl.DYNAMIC_DRAW);

        const stride: i32 = @sizeOf(HudVert);
        gl.enableVertexAttribArray(self.a2_pos);
        gl.enableVertexAttribArray(self.a2_uv);
        gl.enableVertexAttribArray(self.a2_col);
        gl.vertexAttribPointer(self.a2_pos, 2, stride, 0);
        gl.vertexAttribPointer(self.a2_uv, 2, stride, 8);
        gl.vertexAttribPointer(self.a2_col, 4, stride, 16);
        gl.drawArrays(self.hud_len);
        gl.disableVertexAttribArray(self.a2_pos);
        gl.disableVertexAttribArray(self.a2_uv);
        gl.disableVertexAttribArray(self.a2_col);
        self.hud_len = 0;
    }

    fn pushQuad2D(self: *Renderer, x: f32, y: f32, w: f32, h: f32, r: f32, g: f32, b: f32, a: f32) void {
        if (self.hud_len + 6 > MAX_HUD_VERTS) return;
        const x1 = x + w;
        const y1 = y + h;
        s_hud_verts[self.hud_len + 0] = .{ .x = x, .y = y, .u = 0, .v = 0, .r = r, .g = g, .b = b, .a = a };
        s_hud_verts[self.hud_len + 1] = .{ .x = x1, .y = y, .u = 1, .v = 0, .r = r, .g = g, .b = b, .a = a };
        s_hud_verts[self.hud_len + 2] = .{ .x = x1, .y = y1, .u = 1, .v = 1, .r = r, .g = g, .b = b, .a = a };
        s_hud_verts[self.hud_len + 3] = .{ .x = x, .y = y, .u = 0, .v = 0, .r = r, .g = g, .b = b, .a = a };
        s_hud_verts[self.hud_len + 4] = .{ .x = x1, .y = y1, .u = 1, .v = 1, .r = r, .g = g, .b = b, .a = a };
        s_hud_verts[self.hud_len + 5] = .{ .x = x, .y = y1, .u = 0, .v = 1, .r = r, .g = g, .b = b, .a = a };
        self.hud_len += 6;
    }

    fn pushBorderRect(self: *Renderer, rect: Rect, border: f32, bg: [4]f32, bd: [4]f32) void {
        self.pushQuad2D(rect.x, rect.y, rect.w, rect.h, bg[0], bg[1], bg[2], bg[3]);
        self.pushQuad2D(rect.x, rect.y, rect.w, border, bd[0], bd[1], bd[2], bd[3]);
        self.pushQuad2D(rect.x, rect.y + rect.h - border, rect.w, border, bd[0], bd[1], bd[2], bd[3]);
        self.pushQuad2D(rect.x, rect.y, border, rect.h, bd[0], bd[1], bd[2], bd[3]);
        self.pushQuad2D(rect.x + rect.w - border, rect.y, border, rect.h, bd[0], bd[1], bd[2], bd[3]);
    }

    fn pushLineSeg(self: *Renderer, x0: f32, y0: f32, x1: f32, y1: f32, thick: f32, col: [4]f32) void {
        if (self.hud_len + 6 > MAX_HUD_VERTS) return;
        const dx = x1 - x0;
        const dy = y1 - y0;
        const len = @max(@sqrt(dx * dx + dy * dy), 0.001);
        const nx = (-dy / len) * (thick * 0.5);
        const ny = (dx / len) * (thick * 0.5);

        const p0x = x0 + nx;
        const p0y = y0 + ny;
        const p1x = x0 - nx;
        const p1y = y0 - ny;
        const p2x = x1 - nx;
        const p2y = y1 - ny;
        const p3x = x1 + nx;
        const p3y = y1 + ny;

        s_hud_verts[self.hud_len + 0] = .{ .x = p0x, .y = p0y, .u = 0, .v = 0, .r = col[0], .g = col[1], .b = col[2], .a = col[3] };
        s_hud_verts[self.hud_len + 1] = .{ .x = p1x, .y = p1y, .u = 0, .v = 0, .r = col[0], .g = col[1], .b = col[2], .a = col[3] };
        s_hud_verts[self.hud_len + 2] = .{ .x = p2x, .y = p2y, .u = 0, .v = 0, .r = col[0], .g = col[1], .b = col[2], .a = col[3] };
        s_hud_verts[self.hud_len + 3] = .{ .x = p0x, .y = p0y, .u = 0, .v = 0, .r = col[0], .g = col[1], .b = col[2], .a = col[3] };
        s_hud_verts[self.hud_len + 4] = .{ .x = p2x, .y = p2y, .u = 0, .v = 0, .r = col[0], .g = col[1], .b = col[2], .a = col[3] };
        s_hud_verts[self.hud_len + 5] = .{ .x = p3x, .y = p3y, .u = 0, .v = 0, .r = col[0], .g = col[1], .b = col[2], .a = col[3] };
        self.hud_len += 6;
    }

    fn drawText(self: *Renderer, text: []const u8, x: f32, y: f32, px: f32, col: [4]f32) void {
        var cx = x;
        for (text) |ch| {
            const g = font.getGlyph(ch);
            for (0..7) |row| {
                const bits = g[row];
                if (bits == 0) continue;
                for (0..5) |col_i| {
                    const mask: u8 = @as(u8, 1) << @intCast(4 - col_i);
                    if ((bits & mask) != 0) {
                        self.pushQuad2D(
                            cx + @as(f32, @floatFromInt(col_i)) * px,
                            y + @as(f32, @floatFromInt(row)) * px,
                            px * 0.96,
                            px * 0.96,
                            col[0],
                            col[1],
                            col[2],
                            col[3],
                        );
                    }
                }
            }
            cx += px * 6.0;
        }
    }

    fn drawTextCentered(self: *Renderer, text: []const u8, cx: f32, cy: f32, px: f32, col: [4]f32) void {
        const tw = @as(f32, @floatFromInt(text.len)) * px * 6.0 - px;
        const th = px * 7.0;
        self.drawText(text, cx - tw * 0.5, cy - th * 0.5, px, col);
    }

    fn renderHud(self: *Renderer, gs: *const GameState) void {
        gl.disable(gl.DEPTH_TEST);
        gl.enable(gl.BLEND);
        gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);

        self.hudReset();
        if (gs.mode == .garage) {
            self.buildGarageHud(gs);
        } else {
            self.buildDrivingHud(gs);
        }
    }

    fn buildGarageHud(self: *Renderer, gs: *const GameState) void {
        const lay = gs.layout;
        const u = @min(lay.w / 16.0, lay.h / 9.0);
        const pad = u * 0.35;

        const cyan = [4]f32{ 0.08, 0.85, 0.96, 1.0 };
        const red = [4]f32{ 0.95, 0.16, 0.32, 1.0 };
        const white = [4]f32{ 0.96, 0.97, 0.99, 1.0 };
        const muted = [4]f32{ 0.68, 0.74, 0.82, 1.0 };
        const dark_bg = [4]f32{ 0.06, 0.08, 0.12, 0.84 };

        // Left garage backdrop strip
        self.pushQuad2D(0, 0, lay.car_s15_rect.w + pad * 2.2, lay.h, 0.04, 0.06, 0.10, 0.68);

        // Subtle title tagline beside logo
        const logo_size = u * 2.25;
        const logo_x = pad + u * 0.15;
        const logo_y = pad * 0.8;
        self.drawText("LOW-POLY", logo_x + logo_size + u * 0.2, logo_y + u * 0.45, u * 0.042, cyan);
        self.drawText("DRIFT SIM", logo_x + logo_size + u * 0.2, logo_y + u * 0.88, u * 0.042, white);
        self.drawText("ZIG NATIVE", logo_x + logo_size + u * 0.2, logo_y + u * 1.38, u * 0.028, red);
        self.drawText("SELECT CAR (2)", lay.car_s15_rect.x, lay.car_s15_rect.y - u * 0.34, u * 0.032, muted);

        // Only 2 Car Cards: Kuroda S15 Vipera & Kuroda S13 Kaze
        const car_rects = [2]Rect{ lay.car_s15_rect, lay.car_s13_rect };
        const car_ids = [2]cars.CarId{ .s15_vipera, .s13_kaze };
        for (0..2) |i| {
            const spec = cars.getCar(car_ids[i]);
            const r = car_rects[i];
            const sel = gs.selected_car == car_ids[i];
            const bd = if (sel) cyan else [4]f32{ 0.28, 0.33, 0.42, 0.9 };
            const bg = if (sel) [4]f32{ 0.10, 0.18, 0.26, 0.92 } else dark_bg;
            self.pushBorderRect(r, if (sel) 3.0 else 1.5, bg, bd);

            // Color swatch bar matching the car's signature livery!
            self.pushQuad2D(r.x + 8, r.y + 8, u * 0.18, r.h - 16, spec.body_primary.r, spec.body_primary.g, spec.body_primary.b, 1.0);
            self.pushQuad2D(r.x + 8, r.y + r.h * 0.58, u * 0.18, r.h * 0.42 - 8, spec.body_secondary.r, spec.body_secondary.g, spec.body_secondary.b, 1.0);

            self.drawText(spec.name, r.x + u * 0.38, r.y + u * 0.18, u * 0.036, if (sel) white else muted);
            self.drawText(spec.tagline, r.x + u * 0.38, r.y + u * 0.56, u * 0.025, if (sel) cyan else muted);
            self.drawText(spec.engine_code, r.x + u * 0.38, r.y + u * 0.84, u * 0.022, muted);
        }

        // Gear Mode & Steering Style toggles right below car cards
        const tx_is_man = gs.car.tx_mode == .manual;
        self.pushBorderRect(lay.menu_tx_rect, 2.0, dark_bg, if (tx_is_man) red else cyan);
        self.drawTextCentered(
            if (tx_is_man) "GEAR:MANUAL" else "GEAR:AUTO",
            lay.menu_tx_rect.cx(),
            lay.menu_tx_rect.cy(),
            u * 0.028,
            if (tx_is_man) red else cyan,
        );

        const is_whl = gs.input.steer_style == .wheel;
        self.pushBorderRect(lay.menu_steer_rect, 2.0, dark_bg, cyan);
        self.drawTextCentered(
            if (is_whl) "STEER:WHEEL" else "STEER:BTNS",
            lay.menu_steer_rect.cx(),
            lay.menu_steer_rect.cy(),
            u * 0.028,
            white,
        );

        // Right-top Selected Car Specs & Stat Bars panel!
        const sp = gs.car.spec;
        const spec_w = u * 4.4;
        const spec_h = u * 2.15;
        const spec_r = Rect{ .x = lay.w - pad - spec_w, .y = pad, .w = spec_w, .h = spec_h };
        self.pushBorderRect(spec_r, 2.0, dark_bg, [4]f32{ 0.25, 0.32, 0.44, 0.85 });
        self.drawText(sp.name, spec_r.x + u * 0.22, spec_r.y + u * 0.18, u * 0.036, white);
        var hp_buf: [24]u8 = undefined;
        const hp_txt = std.fmt.bufPrint(&hp_buf, "{d} HP // {d}-SPEED", .{ sp.horsepower_display, sp.num_gears }) catch "TURBO RWD";
        self.drawText(hp_txt, spec_r.x + u * 0.22, spec_r.y + u * 0.56, u * 0.024, cyan);

        const bar_labels = [3][]const u8{ "PWR", "ANG", "AGL" };
        const bar_vals = [3]u8{ sp.stat_power, sp.stat_angle, sp.stat_agility };
        const bar_cols = [3][4]f32{ red, cyan, [4]f32{ 0.24, 0.90, 0.56, 1.0 } };
        for (0..3) |bi| {
            const by = spec_r.y + u * (0.98 + @as(f32, @floatFromInt(bi)) * 0.34);
            self.drawText(bar_labels[bi], spec_r.x + u * 0.22, by, u * 0.024, muted);
            const bx = spec_r.x + u * 0.92;
            const bw = spec_w - u * 1.15;
            const bh = u * 0.17;
            self.pushQuad2D(bx, by, bw, bh, 0.16, 0.19, 0.25, 0.95);
            const fill = (@as(f32, @floatFromInt(bar_vals[bi])) / 100.0) * bw;
            self.pushQuad2D(bx, by, fill, bh, bar_cols[bi][0], bar_cols[bi][1], bar_cols[bi][2], 1.0);
        }

        // Big Crimson PLAY / DRIFT button (bottom-right)
        self.pushBorderRect(lay.play_rect, 3.0, red, white);
        self.drawTextCentered("DRIFT!", lay.play_rect.cx(), lay.play_rect.cy(), u * 0.072, white);

        // Flush solid HUD shapes first, then draw our textured I WANNA DRIFT mock logo!
        self.hudFlush(gs, false);
        self.pushQuad2D(logo_x, logo_y, logo_size, logo_size, 1, 1, 1, 1);
        self.hudFlush(gs, true);
    }

    fn buildDrivingHud(self: *Renderer, gs: *const GameState) void {
        const lay = gs.layout;
        const u = @min(lay.w / 16.0, lay.h / 9.0);
        const car = &gs.car;

        const cyan = [4]f32{ 0.08, 0.85, 0.96, 1.0 };
        const red = [4]f32{ 0.96, 0.18, 0.32, 1.0 };
        const amber = [4]f32{ 0.98, 0.72, 0.16, 1.0 };
        const green = [4]f32{ 0.16, 0.92, 0.56, 1.0 };
        const white = [4]f32{ 0.96, 0.97, 0.99, 1.0 };
        const dark = [4]f32{ 0.06, 0.08, 0.13, 0.76 };
        const dim_bd = [4]f32{ 0.35, 0.42, 0.54, 0.85 };

        // 1. TOP-LEFT QUICK TOGGLES (AUTO/MANUAL & STEERING STYLE)
        const is_man = car.tx_mode == .manual;
        self.pushBorderRect(lay.tx_toggle_rect, 2.0, if (is_man) [4]f32{ 0.34, 0.07, 0.14, 0.88 } else dark, if (is_man) red else cyan);
        self.drawTextCentered(
            if (is_man) "GEAR:MANUAL" else "GEAR:AUTO",
            lay.tx_toggle_rect.cx(),
            lay.tx_toggle_rect.cy(),
            u * 0.028,
            if (is_man) red else cyan,
        );

        const is_whl = gs.input.steer_style == .wheel;
        self.pushBorderRect(lay.steer_style_rect, 2.0, dark, dim_bd);
        self.drawTextCentered(
            if (is_whl) "STR:WHEEL" else "STR:BTNS",
            lay.steer_style_rect.cx(),
            lay.steer_style_rect.cy(),
            u * 0.028,
            white,
        );

        // 2. TOP-RIGHT QUICK BUTTONS (CAM, RESET, GARAGE)
        const cam_label = switch (gs.cam_mode) {
            .drift_cam => "CAM:DRF",
            .chase_cam => "CAM:CHS",
            .hood_cam => "CAM:HOD",
        };
        self.pushBorderRect(lay.cam_rect, 1.5, dark, dim_bd);
        self.drawTextCentered(cam_label, lay.cam_rect.cx(), lay.cam_rect.cy(), u * 0.024, white);

        self.pushBorderRect(lay.reset_rect, 1.5, dark, dim_bd);
        self.drawTextCentered("RESET", lay.reset_rect.cx(), lay.reset_rect.cy(), u * 0.025, amber);

        self.pushBorderRect(lay.garage_rect, 1.5, dark, red);
        self.drawTextCentered("GARAGE", lay.garage_rect.cx(), lay.garage_rect.cy(), u * 0.025, white);

        // 3. TOP-CENTER DRIFT SCOREBOARD & LIVE ANGLE METER
        var buf: [48]u8 = undefined;
        const score_box = Rect{ .x = lay.w * 0.5 - u * 2.5, .y = u * 0.22, .w = u * 5.0, .h = u * 1.05 };
        self.pushBorderRect(score_box, 1.5, dark, if (car.is_drifting) cyan else dim_bd);

        const tot_txt = std.fmt.bufPrint(&buf, "SCORE {d}", .{gs.total_score}) catch "SCORE 0";
        self.drawTextCentered(tot_txt, lay.w * 0.5, score_box.y + u * 0.26, u * 0.032, white);

        if (gs.combo_score > 1.0 or car.is_drifting) {
            const combo_int: u32 = @intFromFloat(@max(0.0, gs.combo_score));
            const mult_int: u32 = @intFromFloat(@max(1.0, gs.combo_mult));
            const ang_int: i32 = @intFromFloat(@abs(car.drift_angle_deg));
            const c_txt = std.fmt.bufPrint(&buf, "+{d} X{d}  {d} DEG", .{ combo_int, mult_int, ang_int }) catch "DRIFT!";
            self.drawTextCentered(c_txt, lay.w * 0.5, score_box.y + u * 0.72, u * 0.036, if (ang_int > 32) red else cyan);
        } else {
            const best_txt = std.fmt.bufPrint(&buf, "BEST {d}  {s}", .{ gs.best_drift, car.spec.short_name }) catch "READY";
            self.drawTextCentered(best_txt, lay.w * 0.5, score_box.y + u * 0.72, u * 0.024, [4]f32{ 0.65, 0.72, 0.82, 1.0 });
        }

        // Event Pop-up Banner (CLIP ZONE / WALL TAP / GEAR MODE SWITCH)
        if (gs.banner_timer > 0.0) {
            const btxt = switch (gs.banner_kind) {
                1 => "CLIP ZONE BONUS!",
                2 => "WALL TAP +300!",
                3 => "MANUAL GEAR MODE",
                4 => "AUTO GEAR MODE",
                else => "",
            };
            if (btxt.len > 0) {
                const bcol = if (gs.banner_kind == 2 or gs.banner_kind == 3) red else cyan;
                self.drawTextCentered(btxt, lay.w * 0.5, score_box.y + score_box.h + u * 0.35, u * 0.040, bcol);
            }
        }

        // 4. BOTTOM-CENTER DIGITAL MOTORSPORT DASH (RPM, BOOST, GEAR, KM/H)
        const dash_w = u * 4.7;
        const dash_h = u * 1.48;
        const dash_r = Rect{ .x = lay.w * 0.5 - dash_w * 0.5, .y = lay.h - dash_h - u * 0.28, .w = dash_w, .h = dash_h };
        self.pushBorderRect(dash_r, 2.0, [4]f32{ 0.05, 0.07, 0.11, 0.84 }, dim_bd);

        // Segmented RPM Tachometer Bar (20 crisp LEDs)
        const rpm_norm = math.clamp((car.rpm - car.spec.idle_rpm) / (car.spec.redline_rpm - car.spec.idle_rpm), 0.0, 1.0);
        const segs: usize = 20;
        const seg_area_w = dash_w - u * 0.36;
        const seg_w = seg_area_w / @as(f32, @floatFromInt(segs));
        const rpm_y = dash_r.y + u * 0.14;
        const rpm_h = u * 0.24;
        for (0..segs) |si| {
            const frac = @as(f32, @floatFromInt(si + 1)) / @as(f32, @floatFromInt(segs));
            const lit = rpm_norm >= (frac - 0.03);
            const col = if (!lit)
                [4]f32{ 0.16, 0.19, 0.26, 0.9 }
            else if (frac > 0.86)
                red
            else if (frac > 0.68)
                amber
            else
                cyan;
            self.pushQuad2D(dash_r.x + u * 0.18 + @as(f32, @floatFromInt(si)) * seg_w, rpm_y, seg_w - 2.0, rpm_h, col[0], col[1], col[2], col[3]);
        }

        // Turbo Boost Bar right below RPM
        const boost_norm = math.clamp(car.boost_bar / @max(car.spec.max_boost_bar, 0.1), 0.0, 1.0);
        const bst_y = rpm_y + rpm_h + u * 0.09;
        self.pushQuad2D(dash_r.x + u * 0.18, bst_y, seg_area_w, u * 0.09, 0.15, 0.18, 0.24, 0.9);
        self.pushQuad2D(dash_r.x + u * 0.18, bst_y, seg_area_w * boost_norm, u * 0.09, 0.96, 0.34, 0.14, 1.0);

        // Large Digital KM/H + Big Gear Badge
        const spd_i: u32 = @intFromFloat(@max(0.0, car.speed_kmh));
        const spd_txt = std.fmt.bufPrint(&buf, "{d}", .{spd_i}) catch "0";
        self.drawText(spd_txt, dash_r.x + u * 0.24, dash_r.y + u * 0.62, u * 0.075, white);
        self.drawText("KMH", dash_r.x + u * 0.26, dash_r.y + u * 1.22, u * 0.022, [4]f32{ 0.62, 0.70, 0.80, 1.0 });

        // Gear Indicator Box
        const gear_box = Rect{ .x = dash_r.x + dash_w - u * 1.32, .y = dash_r.y + u * 0.56, .w = u * 1.12, .h = u * 0.80 };
        self.pushBorderRect(gear_box, 2.0, [4]f32{ 0.10, 0.14, 0.22, 0.95 }, if (car.rev_limiter_active) red else cyan);
        const g_str: []const u8 = switch (car.gear) {
            -1 => "R",
            0 => "N",
            1 => "1",
            2 => "2",
            3 => "3",
            4 => "4",
            5 => "5",
            else => "6",
        };
        self.drawTextCentered(g_str, gear_box.cx(), gear_box.cy() - u * 0.04, u * 0.072, if (car.rev_limiter_active) red else white);
        self.drawTextCentered(if (is_man) "MAN" else "AUTO", gear_box.cx(), gear_box.y + gear_box.h - u * 0.12, u * 0.018, if (is_man) red else cyan);

        // 5. BOTTOM-LEFT STEERING CONTROLS (WHEEL OR LEFT/RIGHT BUTTONS)
        if (gs.input.steer_style == .wheel) {
            self.drawSteeringWheel(lay.wheel_cx, lay.wheel_cy, lay.wheel_r, car.steer_angle * 2.1, gs.input.wheel_pointer_id != -1);
        } else {
            const l_down = gs.input.ui_steer_val < -0.1;
            const r_down = gs.input.ui_steer_val > 0.1;
            self.pushBorderRect(lay.steer_left_rect, 2.5, if (l_down) [4]f32{ 0.08, 0.45, 0.56, 0.86 } else dark, if (l_down) cyan else dim_bd);
            self.drawTextCentered("<", lay.steer_left_rect.cx(), lay.steer_left_rect.cy(), u * 0.085, white);

            self.pushBorderRect(lay.steer_right_rect, 2.5, if (r_down) [4]f32{ 0.08, 0.45, 0.56, 0.86 } else dark, if (r_down) cyan else dim_bd);
            self.drawTextCentered(">", lay.steer_right_rect.cx(), lay.steer_right_rect.cy(), u * 0.085, white);
        }

        // 6. BOTTOM-RIGHT PEDALS (GAS, BRAKE, HANDBRAKE) + MANUAL SHIFT PADDLES (+/-)
        // Gas Pedal
        const gas_on = gs.input.ui_gas_pressed;
        self.pushBorderRect(lay.gas_rect, 2.5, if (gas_on) [4]f32{ 0.08, 0.46, 0.34, 0.88 } else dark, if (gas_on) green else dim_bd);
        // Pedal grip horizontal grooves
        for (0..4) |gi| {
            const gy = lay.gas_rect.y + u * (0.35 + @as(f32, @floatFromInt(gi)) * 0.35);
            self.pushQuad2D(lay.gas_rect.x + u * 0.22, gy, lay.gas_rect.w - u * 0.44, u * 0.08, 0.35, 0.45, 0.52, 0.65);
        }
        self.drawTextCentered("GAS", lay.gas_rect.cx(), lay.gas_rect.y + lay.gas_rect.h - u * 0.35, u * 0.036, if (gas_on) green else white);

        // Brake Pedal
        const brk_on = gs.input.ui_brake_pressed;
        self.pushBorderRect(lay.brake_rect, 2.5, if (brk_on) [4]f32{ 0.52, 0.24, 0.08, 0.88 } else dark, if (brk_on) amber else dim_bd);
        for (0..3) |gi| {
            const gy = lay.brake_rect.y + u * (0.28 + @as(f32, @floatFromInt(gi)) * 0.32);
            self.pushQuad2D(lay.brake_rect.x + u * 0.22, gy, lay.brake_rect.w - u * 0.44, u * 0.08, 0.48, 0.38, 0.30, 0.65);
        }
        self.drawTextCentered("BRK", lay.brake_rect.cx(), lay.brake_rect.y + lay.brake_rect.h - u * 0.32, u * 0.034, if (brk_on) amber else white);

        // Handbrake (E-Brake) Lever Button
        const hb_on = gs.input.ui_hb_pressed;
        self.pushBorderRect(lay.handbrake_rect, 2.5, if (hb_on) [4]f32{ 0.72, 0.10, 0.22, 0.92 } else [4]f32{ 0.22, 0.07, 0.11, 0.80 }, red);
        self.drawTextCentered("E-BRK", lay.handbrake_rect.cx(), lay.handbrake_rect.cy(), u * 0.032, white);

        // Manual Shift Paddles (+ / -) — ONLY shown when MANUAL mode is active!
        if (is_man) {
            const up_hi = gs.input.ui_shift_up_flash > 0.0;
            const dn_hi = gs.input.ui_shift_down_flash > 0.0;

            self.pushBorderRect(lay.shift_up_rect, 2.5, if (up_hi) [4]f32{ 0.08, 0.48, 0.62, 0.92 } else dark, cyan);
            self.drawTextCentered("+", lay.shift_up_rect.cx(), lay.shift_up_rect.cy() - u * 0.08, u * 0.068, white);
            self.drawTextCentered("UP", lay.shift_up_rect.cx(), lay.shift_up_rect.y + lay.shift_up_rect.h - u * 0.18, u * 0.020, cyan);

            self.pushBorderRect(lay.shift_down_rect, 2.5, if (dn_hi) [4]f32{ 0.58, 0.12, 0.22, 0.92 } else dark, red);
            self.drawTextCentered("-", lay.shift_down_rect.cx(), lay.shift_down_rect.cy() - u * 0.08, u * 0.068, white);
            self.drawTextCentered("DN", lay.shift_down_rect.cx(), lay.shift_down_rect.y + lay.shift_down_rect.h - u * 0.18, u * 0.020, red);
        }

        self.hudFlush(gs, false);
    }

    fn drawSteeringWheel(self: *Renderer, cx: f32, cy: f32, radius: f32, angle: f32, active: bool) void {
        const segs: usize = 24;
        const fsegs: f32 = @floatFromInt(segs);
        const rim_col = if (active) [4]f32{ 0.12, 0.82, 0.96, 0.92 } else [4]f32{ 0.80, 0.85, 0.92, 0.72 };
        const dark_rim = [4]f32{ 0.08, 0.10, 0.15, 0.78 };
        const red_mark = [4]f32{ 0.98, 0.16, 0.30, 1.0 };

        // Outer ring segments
        for (0..segs) |i| {
            const a0 = (@as(f32, @floatFromInt(i)) / fsegs) * math.TAU;
            const a1 = (@as(f32, @floatFromInt(i + 1)) / fsegs) * math.TAU;
            const x0 = cx + @cos(a0) * radius;
            const y0 = cy + @sin(a0) * radius;
            const x1 = cx + @cos(a1) * radius;
            const y1 = cy + @sin(a1) * radius;
            self.pushLineSeg(x0, y0, x1, y1, radius * 0.19, dark_rim);
            self.pushLineSeg(x0, y0, x1, y1, radius * 0.08, rim_col);
        }

        // 3 Motorsport Spokes rotating smoothly with steering & counter-steer angle!
        const spoke_angles = [3]f32{ angle, angle + math.PI, angle + math.PI * 0.5 };
        for (spoke_angles) |sa| {
            const sx = cx + @cos(sa) * (radius * 0.92);
            const sy = cy + @sin(sa) * (radius * 0.92);
            self.pushLineSeg(cx, cy, sx, sy, radius * 0.14, [4]f32{ 0.22, 0.26, 0.34, 0.88 });
        }

        // Red Top-Center Drift Alignment Stripe (rotates live so you instantly read wheel lock!)
        const top_a = angle - math.PI * 0.5;
        const m0x = cx + @cos(top_a) * (radius * 0.80);
        const m0y = cy + @sin(top_a) * (radius * 0.80);
        const m1x = cx + @cos(top_a) * (radius * 1.12);
        const m1y = cy + @sin(top_a) * (radius * 1.12);
        self.pushLineSeg(m0x, m0y, m1x, m1y, radius * 0.16, red_mark);

        // Center Horn Hub
        const hub = radius * 0.24;
        self.pushQuad2D(cx - hub, cy - hub, hub * 2.0, hub * 2.0, 0.10, 0.12, 0.18, 0.92);
        self.pushQuad2D(cx - hub * 0.5, cy - hub * 0.5, hub, hub, 0.95, 0.16, 0.32, 0.95);
    }
};

