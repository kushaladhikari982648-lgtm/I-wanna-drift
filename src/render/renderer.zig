const std = @import("std");
const math = @import("../core/math.zig");
const cars = @import("../core/cars.zig");
const track_mod = @import("../core/track.zig");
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
// GLSL ES 1.00 Shaders (highp in VS eliminates mobile vertex/depth jitter!)
// =========================================================================
const VS_3D =
    \\precision highp float;
    \\attribute vec3 aPos;
    \\attribute vec3 aNorm;
    \\attribute vec3 aCol;
    \\uniform mat4 uMVP;
    \\uniform mat4 uModel;
    \\varying vec3 vNorm;
    \\varying vec3 vCol;
    \\varying vec3 vWorldPos;
    \\varying float vDist;
    \\void main() {
    \\    vec4 worldPos = uModel * vec4(aPos, 1.0);
    \\    vec4 clipPos = uMVP * vec4(aPos, 1.0);
    \\    gl_Position = clipPos;
    \\    vWorldPos = worldPos.xyz;
    \\    vNorm = normalize((uModel * vec4(aNorm, 0.0)).xyz);
    \\    vCol = aCol;
    \\    vDist = clipPos.w;
    \\}
;

const FS_3D =
    \\precision mediump float;
    \\varying vec3 vNorm;
    \\varying vec3 vCol;
    \\varying vec3 vWorldPos;
    \\varying float vDist;
    \\uniform vec4 uTint;
    \\uniform vec3 uFogCol;
    \\uniform vec3 uCamPos;
    \\uniform float uUnlit;
    \\void main() {
    \\    vec3 n = normalize(vNorm);
    \\    vec3 sunDir = normalize(vec3(0.45, 0.80, 0.38));
    \\    vec3 viewDir = normalize(uCamPos - vWorldPos);
    \\    float ndl = dot(n, sunDir);
    \\    // Smooth FR-Legends stylized 2-tone cel + subtle glossy clearcoat highlight!
    \\    float cel = smoothstep(-0.14, 0.16, ndl) * 0.40 + smoothstep(0.45, 0.68, ndl) * 0.20;
    \\    float hemi = clamp(n.y * 0.5 + 0.5, 0.0, 1.0);
    \\    vec3 halfVec = normalize(sunDir + viewDir);
    \\    float spec = pow(max(dot(n, halfVec), 0.0), 28.0);
    \\    float specStep = smoothstep(0.35, 0.55, spec) * 0.22;
    \\    float fres = pow(1.0 - max(dot(n, viewDir), 0.0), 3.0) * 0.09;
    \\    vec3 lit = vCol * (0.48 + cel) + vec3(0.05, 0.08, 0.14) * hemi + vec3(specStep + fres);
    \\    vec3 baseCol = mix(lit, vCol, uUnlit) * uTint.rgb;
    \\    float fog = clamp((vDist - 160.0) / 260.0, 0.0, 0.85);
    \\    vec3 finalCol = mix(baseCol, uFogCol, fog);
    \\    gl_FragColor = vec4(finalCol, uTint.a);
    \\}
;

const VS_2D =
    \\precision highp float;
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

const MAX_HUD_VERTS: usize = 32768;
const MAX_SKID_VERTS: usize = game_mod.MAX_SKIDS * 6;

// Static scratch buffers (ZERO heap allocation for low-end mobile!)
var s_track_verts: [131072]Vertex = undefined;
var s_car_verts: [8192]Vertex = undefined;
var s_wheel_verts: [2048]Vertex = undefined;
var s_brake_verts: [128]Vertex = undefined;
var s_smoke_verts: [512]Vertex = undefined;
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
    u3_cam_pos: i32 = -1,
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

        self.prog3d = gl.createProgram(VS_3D, FS_3D);
        self.a3_pos = gl.getAttribLocation(self.prog3d, "aPos");
        self.a3_norm = gl.getAttribLocation(self.prog3d, "aNorm");
        self.a3_col = gl.getAttribLocation(self.prog3d, "aCol");
        self.u3_mvp = gl.getUniformLocation(self.prog3d, "uMVP");
        self.u3_model = gl.getUniformLocation(self.prog3d, "uModel");
        self.u3_tint = gl.getUniformLocation(self.prog3d, "uTint");
        self.u3_fog = gl.getUniformLocation(self.prog3d, "uFogCol");
        self.u3_cam_pos = gl.getUniformLocation(self.prog3d, "uCamPos");
        self.u3_unlit = gl.getUniformLocation(self.prog3d, "uUnlit");

        self.prog2d = gl.createProgram(VS_2D, FS_2D);
        self.a2_pos = gl.getAttribLocation(self.prog2d, "aPos");
        self.a2_uv = gl.getAttribLocation(self.prog2d, "aUV");
        self.a2_col = gl.getAttribLocation(self.prog2d, "aCol");
        self.u2_screen = gl.getUniformLocation(self.prog2d, "uScreen");
        self.u2_tex = gl.getUniformLocation(self.prog2d, "uTex");
        self.u2_use_tex = gl.getUniformLocation(self.prog2d, "uUseTex");

        // Upload static Mount Haruna Touge mesh
        const t_slice = mesh_mod.buildTrackMesh(&gs.track, &s_track_verts);
        self.vbo_track = gl.createBuffer();
        gl.bindBuffer(self.vbo_track);
        gl.bufferData(Vertex, t_slice, gl.STATIC_DRAW);
        self.count_track = t_slice.len;

        // Upload ONLY our 2 cars (Kuroda S15 Vipera & Kuroda S13 Kaze) and their rims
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

        self.vbo_skids = gl.createBuffer();
        self.vbo_hud = gl.createBuffer();
        self.tex_logo = gl.createTextureRGBA(128, 128, LOGO_RGBA);
        self.initialized = true;
    }

    pub fn render(self: *Renderer, gs: *const GameState) void {
        if (!self.initialized) return;

        const w: i32 = @intFromFloat(gs.screen_w);
        const h: i32 = @intFromFloat(gs.screen_h);
        gl.viewport(0, 0, w, h);

        // Crisp stylized Japanese mountain touge twilight-blue sky
        const sky_r: f32 = 0.28;
        const sky_g: f32 = 0.44;
        const sky_b: f32 = 0.68;
        gl.clearColor(sky_r, sky_g, sky_b, 1.0);
        gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);

        // ============================================================
        // PASS 1: 3D LOW-POLY WORLD (near=0.70 for crisp depth precision!)
        // ============================================================
        gl.enable(gl.DEPTH_TEST);
        gl.depthMask(true);
        gl.disable(gl.CULL_FACE);
        gl.enable(gl.BLEND);
        gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);

        gl.useProgram(self.prog3d);
        gl.uniform3f(self.u3_fog, sky_r, sky_g, sky_b);
        gl.uniform3f(self.u3_cam_pos, gs.cam_pos.x, gs.cam_pos.y, gs.cam_pos.z);

        const aspect = gs.screen_w / @max(gs.screen_h, 1.0);
        const speed_fov = if (gs.mode == .driving and !gs.settings_open) math.clamp(gs.car.speed_kmh * 0.04, 0.0, 6.0) else 0.0;
        const base_fov_deg: f32 = if (gs.mode == .garage and !gs.settings_open)
            math.clamp(gs.fov_deg - 12.0, 38.0, 74.0)
        else
            gs.fov_deg;
        const fov: f32 = math.clamp(base_fov_deg + speed_fov, 38.0, 92.0) * math.DEG2RAD;
        const proj = Mat4.perspective(fov, aspect, 0.70, 440.0);
        const view = Mat4.lookAt(gs.cam_pos, gs.cam_target, Vec3.init(0, 1, 0));
        const vp = Mat4.mul(proj, view);

        // 1A. Static Mount Haruna Touge & Scenery
        const id_mat = Mat4.identity();
        self.drawMesh3D(self.vbo_track, self.count_track, &vp, &id_mat, 1, 1, 1, 1, 0.0);

        // 1B. Persistent Rubber Skidmarks (with hardware polygonOffset -> ZERO Z-fighting!)
        self.drawSkidmarks(gs, &vp);

        // 1C. Player Car (Body + 4 Animated Cambered Drift Wheels + Brake Lights)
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
        // PASS 2: 2D MOBILE HUD, MINI-MAP & MOCK LOGO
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
            const y0 = sk.y0 + 0.045;
            const y1 = sk.y1 + 0.045;
            const c: f32 = 0.06;
            const a0 = Vertex{ .px = sk.x0 - sk.rx, .py = y0, .pz = sk.z0 - sk.rz, .nx = 0, .ny = 1, .nz = 0, .r = c, .g = c, .b = c };
            const a1 = Vertex{ .px = sk.x0 + sk.rx, .py = y0, .pz = sk.z0 + sk.rz, .nx = 0, .ny = 1, .nz = 0, .r = c, .g = c, .b = c };
            const b1 = Vertex{ .px = sk.x1 + sk.rx, .py = y1, .pz = sk.z1 + sk.rz, .nx = 0, .ny = 1, .nz = 0, .r = c, .g = c, .b = c };
            const b0 = Vertex{ .px = sk.x1 - sk.rx, .py = y1, .pz = sk.z1 - sk.rz, .nx = 0, .ny = 1, .nz = 0, .r = c, .g = c, .b = c };
            s_skid_verts[n + 0] = a0;
            s_skid_verts[n + 1] = a1;
            s_skid_verts[n + 2] = b1;
            s_skid_verts[n + 3] = a0;
            s_skid_verts[n + 4] = b1;
            s_skid_verts[n + 5] = b0;
            n += 6;
        }
        if (n == 0) return;
        gl.enable(gl.POLYGON_OFFSET_FILL);
        gl.polygonOffset(-2.0, -2.0);
        gl.depthMask(false);
        gl.bindBuffer(self.vbo_skids);
        gl.bufferData(Vertex, s_skid_verts[0..n], gl.DYNAMIC_DRAW);
        const id = Mat4.identity();
        self.drawMesh3D(self.vbo_skids, n, vp, &id, 1, 1, 1, 0.75, 1.0);
        gl.depthMask(true);
        gl.disable(gl.POLYGON_OFFSET_FILL);
    }

    fn drawCar(self: *const Renderer, gs: *const GameState, vp: *const Mat4) void {
        const car = &gs.car;
        const cid = @intFromEnum(car.spec.id);

        // Base world chassis transform following real 3D Mount Haruna elevation & grade!
        const car_base = Mat4.mul(
            Mat4.translate(car.x, car.y, car.z),
            Mat4.mul(Mat4.rotateY(car.yaw), Mat4.rotateX(-car.road_pitch)),
        );

        const susp = Mat4.mul(
            Mat4.translate(0.0, 0.04, 0.0),
            Mat4.mul(Mat4.rotateZ(car.body_roll), Mat4.rotateX(-car.body_pitch)),
        );
        const body_mat = Mat4.mul(car_base, susp);

        self.drawMesh3D(self.vbo_cars[cid], self.count_cars[cid], vp, &body_mat, 1, 1, 1, 1, 0.0);

        if (car.brake_light) {
            self.drawMesh3D(self.vbo_brake, self.count_brake, vp, &body_mat, 1.0, 0.15, 0.18, 1.0, 1.0);
        }

        const hw = car.spec.track_width * 0.5 + 0.06;
        const wheel_defs = [_]struct { x: f32, z: f32, is_front: bool, side_sign: f32 }{
            .{ .x = hw, .z = 1.24, .is_front = true, .side_sign = 1.0 },
            .{ .x = -hw, .z = 1.24, .is_front = true, .side_sign = -1.0 },
            .{ .x = hw, .z = -1.26, .is_front = false, .side_sign = 1.0 },
            .{ .x = -hw, .z = -1.26, .is_front = false, .side_sign = -1.0 },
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

        s_hud_verts[self.hud_len + 0] = .{ .x = x0 + nx, .y = y0 + ny, .u = 0, .v = 0, .r = col[0], .g = col[1], .b = col[2], .a = col[3] };
        s_hud_verts[self.hud_len + 1] = .{ .x = x0 - nx, .y = y0 - ny, .u = 0, .v = 0, .r = col[0], .g = col[1], .b = col[2], .a = col[3] };
        s_hud_verts[self.hud_len + 2] = .{ .x = x1 - nx, .y = y1 - ny, .u = 0, .v = 0, .r = col[0], .g = col[1], .b = col[2], .a = col[3] };
        s_hud_verts[self.hud_len + 3] = .{ .x = x0 + nx, .y = y0 + ny, .u = 0, .v = 0, .r = col[0], .g = col[1], .b = col[2], .a = col[3] };
        s_hud_verts[self.hud_len + 4] = .{ .x = x1 - nx, .y = y1 - ny, .u = 0, .v = 0, .r = col[0], .g = col[1], .b = col[2], .a = col[3] };
        s_hud_verts[self.hud_len + 5] = .{ .x = x1 + nx, .y = y1 + ny, .u = 0, .v = 0, .r = col[0], .g = col[1], .b = col[2], .a = col[3] };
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

    /// Crisp vector Mini-Map displaying the exact Mount Haruna Touge layout (image-1.jpeg),
    /// 3 red Checkpoints, Start/Finish markers, and live moving car dot!
    fn drawMiniMap(self: *Renderer, gs: *const GameState, box: Rect) void {
        const tr = &gs.track;
        const dark_bg = [4]f32{ 0.05, 0.07, 0.12, 0.78 };
        const bd = [4]f32{ 0.25, 0.36, 0.48, 0.85 };
        self.pushBorderRect(box, 1.5, dark_bg, bd);

        const pad = box.w * 0.08;
        const inner_w = box.w - pad * 2.0;
        const inner_h = box.h - pad * 2.0;
        const span_x = @max(tr.max_x - tr.min_x, 1.0);
        const span_z = @max(tr.max_z - tr.min_z, 1.0);

        const mapX = struct {
            fn f(wx: f32, b: Rect, p: f32, iw: f32, minx: f32, sx: f32) f32 {
                return b.x + p + ((wx - minx) / sx) * iw;
            }
        }.f;
        const mapY = struct {
            fn f(wz: f32, b: Rect, p: f32, ih: f32, maxz: f32, sz: f32) f32 {
                // North (+Z) is top of map matching image-1.jpeg!
                return b.y + p + ((maxz - wz) / sz) * ih;
            }
        }.f;

        // Draw touge spline every 4th sample (120 crisp segments)
        const road_col = [4]f32{ 0.78, 0.84, 0.90, 0.90 };
        const step: usize = 4;
        var i: usize = 0;
        while (i + step < track_mod.TRACK_SAMPLES) : (i += step) {
            const p0 = tr.points[i].pos;
            const p1 = tr.points[i + step].pos;
            const x0 = mapX(p0.x, box, pad, inner_w, tr.min_x, span_x);
            const y0 = mapY(p0.y, box, pad, inner_h, tr.max_z, span_z);
            const x1 = mapX(p1.x, box, pad, inner_w, tr.min_x, span_x);
            const y1 = mapY(p1.y, box, pad, inner_h, tr.max_z, span_z);
            self.pushLineSeg(x0, y0, x1, y1, 2.8, road_col);
        }

        // Red Checkpoint dots matching チェックポイント on image-1.jpeg
        for (tr.checkpoints, 0..) |cp_idx, ci| {
            const cp = tr.points[cp_idx].pos;
            const cx = mapX(cp.x, box, pad, inner_w, tr.min_x, span_x);
            const cy = mapY(cp.y, box, pad, inner_h, tr.max_z, span_z);
            const done = gs.cp_passed[ci];
            self.pushQuad2D(cx - 3.5, cy - 3.5, 7.0, 7.0, if (done) 0.16 else 0.96, if (done) 0.92 else 0.18, if (done) 0.56 else 0.24, 1.0);
        }

        // Start & Finish green/amber squares
        const s_pt = tr.points[6].pos;
        const f_pt = tr.points[track_mod.TRACK_SAMPLES - 14].pos;
        const sx = mapX(s_pt.x, box, pad, inner_w, tr.min_x, span_x);
        const sy = mapY(s_pt.y, box, pad, inner_h, tr.max_z, span_z);
        const fx = mapX(f_pt.x, box, pad, inner_w, tr.min_x, span_x);
        const fy = mapY(f_pt.y, box, pad, inner_h, tr.max_z, span_z);
        self.pushQuad2D(sx - 4.0, sy - 4.0, 8.0, 8.0, 0.96, 0.22, 0.28, 1.0);
        self.pushQuad2D(fx - 4.0, fy - 4.0, 8.0, 8.0, 0.98, 0.78, 0.14, 1.0);

        // Live glowing Cyan Player Dot!
        const px = mapX(gs.car.x, box, pad, inner_w, tr.min_x, span_x);
        const py = mapY(gs.car.z, box, pad, inner_h, tr.max_z, span_z);
        self.pushQuad2D(px - 5.5, py - 5.5, 11.0, 11.0, 1.0, 1.0, 1.0, 1.0);
        self.pushQuad2D(px - 4.0, py - 4.0, 8.0, 8.0, 0.08, 0.90, 1.0, 1.0);
    }

    fn renderHud(self: *Renderer, gs: *const GameState) void {
        gl.disable(gl.DEPTH_TEST);
        gl.enable(gl.BLEND);
        gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);

        self.hudReset();
        if (gs.edit_controls_open) {
            self.drawControlEditorOverlay(gs);
            return;
        }
        if (gs.mode == .garage) {
            self.buildGarageHud(gs);
        } else {
            self.buildDrivingHud(gs);
        }
        if (gs.settings_open) {
            self.drawSettingsOverlay(gs);
        }
    }

    fn buildGarageHud(self: *Renderer, gs: *const GameState) void {
        const lay = gs.layout;
        const u = @min(lay.w / 16.0, lay.h / 9.0);
        const pad = u * 0.35;

        const cyan = [4]f32{ 0.08, 0.85, 0.96, 1.0 };
        const red = [4]f32{ 0.95, 0.16, 0.32, 1.0 };
        const amber = [4]f32{ 0.98, 0.74, 0.16, 1.0 };
        const white = [4]f32{ 0.96, 0.97, 0.99, 1.0 };
        const muted = [4]f32{ 0.68, 0.74, 0.82, 1.0 };
        const dark_bg = [4]f32{ 0.06, 0.08, 0.12, 0.84 };

        self.pushQuad2D(0, 0, lay.car_s15_rect.w + pad * 2.2, lay.h, 0.04, 0.06, 0.10, 0.68);

        const logo_size = u * 2.15;
        const logo_x = pad + u * 0.15;
        const logo_y = pad * 0.7;
        self.drawText("MT. HARUNA", logo_x + logo_size + u * 0.18, logo_y + u * 0.40, u * 0.038, cyan);
        self.drawText("TOUGE SIM", logo_x + logo_size + u * 0.18, logo_y + u * 0.82, u * 0.038, white);
        self.drawText("ZIG NATIVE", logo_x + logo_size + u * 0.18, logo_y + u * 1.32, u * 0.026, red);
        self.drawText("SELECT CAR (2)", lay.car_s15_rect.x, lay.car_s15_rect.y - u * 0.30, u * 0.030, muted);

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

            self.pushQuad2D(r.x + 8, r.y + 8, u * 0.18, r.h - 16, spec.body_primary.r, spec.body_primary.g, spec.body_primary.b, 1.0);
            self.pushQuad2D(r.x + 8, r.y + r.h * 0.58, u * 0.18, r.h * 0.42 - 8, spec.body_secondary.r, spec.body_secondary.g, spec.body_secondary.b, 1.0);

            self.drawText(spec.name, r.x + u * 0.38, r.y + u * 0.16, u * 0.034, if (sel) white else muted);
            self.drawText(spec.tagline, r.x + u * 0.38, r.y + u * 0.52, u * 0.024, if (sel) cyan else muted);
            self.drawText(spec.engine_code, r.x + u * 0.38, r.y + u * 0.78, u * 0.021, muted);
        }

        // Gear Mode, Steering Style & Touge Direction (Downhill / Uphill!) toggles
        const tx_is_man = gs.car.tx_mode == .manual;
        self.pushBorderRect(lay.menu_tx_rect, 2.0, dark_bg, if (tx_is_man) red else cyan);
        self.drawTextCentered(
            if (tx_is_man) "GEAR:MANUAL" else "GEAR:AUTO",
            lay.menu_tx_rect.cx(),
            lay.menu_tx_rect.cy(),
            u * 0.026,
            if (tx_is_man) red else cyan,
        );

        const is_whl = gs.input.steer_style == .wheel;
        self.pushBorderRect(lay.menu_steer_rect, 2.0, dark_bg, cyan);
        self.drawTextCentered(
            if (is_whl) "STEER:WHEEL" else "STEER:BTNS",
            lay.menu_steer_rect.cx(),
            lay.menu_steer_rect.cy(),
            u * 0.026,
            white,
        );

        const is_dh = gs.direction == .downhill;
        self.pushBorderRect(lay.menu_dir_rect, 2.0, dark_bg, if (is_dh) amber else cyan);
        self.drawTextCentered(
            if (is_dh) "HARUNA: DOWNHILL" else "HARUNA: UPHILL",
            lay.menu_dir_rect.cx(),
            lay.menu_dir_rect.cy(),
            u * 0.028,
            if (is_dh) amber else cyan,
        );

        // Right-top Selected Car Specs + Mount Haruna Touge Mini-Map Preview!
        const sp = gs.car.spec;
        const spec_w = u * 4.4;
        const spec_h = u * 2.05;
        const spec_r = Rect{ .x = lay.w - pad - spec_w, .y = pad, .w = spec_w, .h = spec_h };
        self.pushBorderRect(spec_r, 2.0, dark_bg, [4]f32{ 0.25, 0.32, 0.44, 0.85 });
        self.drawText(sp.name, spec_r.x + u * 0.22, spec_r.y + u * 0.16, u * 0.035, white);
        var hp_buf: [28]u8 = undefined;
        const hp_txt = std.fmt.bufPrint(&hp_buf, "{d} HP // {d}-SPEED", .{ sp.horsepower_display, sp.num_gears }) catch "TURBO RWD";
        self.drawText(hp_txt, spec_r.x + u * 0.22, spec_r.y + u * 0.52, u * 0.024, cyan);

        const bar_labels = [3][]const u8{ "PWR", "ANG", "AGL" };
        const bar_vals = [3]u8{ sp.stat_power, sp.stat_angle, sp.stat_agility };
        const bar_cols = [3][4]f32{ red, cyan, [4]f32{ 0.24, 0.90, 0.56, 1.0 } };
        for (0..3) |bi| {
            const by = spec_r.y + u * (0.92 + @as(f32, @floatFromInt(bi)) * 0.33);
            self.drawText(bar_labels[bi], spec_r.x + u * 0.22, by, u * 0.023, muted);
            const bx = spec_r.x + u * 0.92;
            const bw = spec_w - u * 1.15;
            const bh = u * 0.16;
            self.pushQuad2D(bx, by, bw, bh, 0.16, 0.19, 0.25, 0.95);
            const fill = (@as(f32, @floatFromInt(bar_vals[bi])) / 100.0) * bw;
            self.pushQuad2D(bx, by, fill, bh, bar_cols[bi][0], bar_cols[bi][1], bar_cols[bi][2], 1.0);
        }

        // Touge Mini-Map preview right below Car Specs on Garage Screen!
        const mm_r = Rect{ .x = spec_r.x + u * 0.9, .y = spec_r.y + spec_h + u * 0.22, .w = spec_w - u * 0.9, .h = u * 2.15 };
        self.drawMiniMap(gs, mm_r);
        self.drawText("MT. HARUNA MAP", mm_r.x + u * 0.14, mm_r.y + u * 0.12, u * 0.020, amber);

        // Settings button next to DRIFT! play button
        self.pushBorderRect(lay.menu_settings_rect, 2.0, dark_bg, cyan);
        self.drawTextCentered("SETTINGS", lay.menu_settings_rect.cx(), lay.menu_settings_rect.cy(), u * 0.032, white);

        // Big Crimson DRIFT! play button
        self.pushBorderRect(lay.play_rect, 3.0, red, white);
        self.drawTextCentered("DRIFT!", lay.play_rect.cx(), lay.play_rect.cy(), u * 0.072, white);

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

        // 1. TOP-LEFT QUICK TOGGLES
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

        // 2. TOP-RIGHT QUICK BUTTONS + LIVE MOUNT HARUNA MINI-MAP!
        const cam_label = switch (gs.cam_mode) {
            .drift_cam => "CAM:DRF",
            .chase_cam => "CAM:CHS",
            .hood_cam => "CAM:HOD",
        };
        self.pushBorderRect(lay.cam_rect, 1.5, dark, dim_bd);
        self.drawTextCentered(cam_label, lay.cam_rect.cx(), lay.cam_rect.cy(), u * 0.024, white);

        self.pushBorderRect(lay.reset_rect, 1.5, dark, dim_bd);
        self.drawTextCentered("RESET", lay.reset_rect.cx(), lay.reset_rect.cy(), u * 0.025, amber);

        self.pushBorderRect(lay.settings_btn_rect, 1.5, dark, cyan);
        self.drawTextCentered("SET", lay.settings_btn_rect.cx(), lay.settings_btn_rect.cy(), u * 0.025, cyan);

        self.pushBorderRect(lay.garage_rect, 1.5, dark, red);
        self.drawTextCentered("GARAGE", lay.garage_rect.cx(), lay.garage_rect.cy(), u * 0.025, white);

        // Live Mount Haruna Touge Mini-Map (top-right below buttons!)
        const mm_w = u * 3.15;
        const mm_h = u * 1.95;
        const mm_rect = Rect{
            .x = lay.garage_rect.x + lay.garage_rect.w - mm_w,
            .y = lay.garage_rect.y + lay.garage_rect.h + u * 0.18,
            .w = mm_w,
            .h = mm_h,
        };
        self.drawMiniMap(gs, mm_rect);

        // 3. TOP-CENTER SCOREBOARD, SECTOR & RUN TIMER
        var buf: [56]u8 = undefined;
        const score_box = Rect{ .x = lay.w * 0.5 - u * 2.65, .y = u * 0.20, .w = u * 5.3, .h = u * 1.15 };
        self.pushBorderRect(score_box, 1.5, dark, if (car.is_drifting) cyan else dim_bd);

        const mins: u32 = @intFromFloat(@floor(gs.run_time_sec / 60.0));
        const secs: u32 = @intFromFloat(@floor(@rem(gs.run_time_sec, 60.0)));
        const tenths: u32 = @intFromFloat(@floor(@rem(gs.run_time_sec * 10.0, 10.0)));
        const top_txt = std.fmt.bufPrint(&buf, "SEC {d}/4  {d:0>2}:{d:0>2}.{d}  PTS {d}", .{ gs.current_section, mins, secs, tenths, gs.total_score }) catch "HARUNA";
        self.drawTextCentered(top_txt, lay.w * 0.5, score_box.y + u * 0.28, u * 0.026, white);

        if (gs.combo_score > 1.0 or car.is_drifting) {
            const combo_int: u32 = @intFromFloat(@max(0.0, gs.combo_score));
            const mult_int: u32 = @intFromFloat(@max(1.0, gs.combo_mult));
            const ang_int: i32 = @intFromFloat(@abs(car.drift_angle_deg));
            const c_txt = std.fmt.bufPrint(&buf, "+{d} X{d}  {d} DEG", .{ combo_int, mult_int, ang_int }) catch "DRIFT!";
            self.drawTextCentered(c_txt, lay.w * 0.5, score_box.y + u * 0.78, u * 0.036, if (ang_int > 32) red else cyan);
        } else {
            const dir_s = if (gs.direction == .downhill) "DOWNHILL" else "UPHILL";
            const sub_txt = std.fmt.bufPrint(&buf, "MT. HARUNA {s} // {s}", .{ dir_s, car.spec.short_name }) catch "MT. HARUNA";
            self.drawTextCentered(sub_txt, lay.w * 0.5, score_box.y + u * 0.78, u * 0.022, amber);
        }

        if (gs.banner_timer > 0.0) {
            const btxt = switch (gs.banner_kind) {
                1 => "CLIP ZONE +500!",
                2 => "WALL TAP +300!",
                3 => "MANUAL GEAR MODE",
                4 => "AUTO GEAR MODE",
                5 => "CHECKPOINT! +1000",
                6 => "TOUGE FINISH! +3000",
                7 => "GUTTER TECHNIQUE!",
                else => "",
            };
            if (btxt.len > 0) {
                const bcol = if (gs.banner_kind == 2 or gs.banner_kind == 3 or gs.banner_kind == 5) red else if (gs.banner_kind == 6 or gs.banner_kind == 7) amber else cyan;
                self.drawTextCentered(btxt, lay.w * 0.5, score_box.y + score_box.h + u * 0.35, u * 0.040, bcol);
            }
        }

        // 4. BOTTOM-CENTER DIGITAL MOTORSPORT DASH
        const dash_w = u * 4.7;
        const dash_h = u * 1.48;
        const dash_r = Rect{ .x = lay.w * 0.5 - dash_w * 0.5, .y = lay.h - dash_h - u * 0.28, .w = dash_w, .h = dash_h };
        self.pushBorderRect(dash_r, 2.0, [4]f32{ 0.05, 0.07, 0.11, 0.84 }, dim_bd);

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

        const boost_norm = math.clamp(car.boost_bar / @max(car.spec.max_boost_bar, 0.1), 0.0, 1.0);
        const bst_y = rpm_y + rpm_h + u * 0.09;
        self.pushQuad2D(dash_r.x + u * 0.18, bst_y, seg_area_w, u * 0.09, 0.15, 0.18, 0.24, 0.9);
        self.pushQuad2D(dash_r.x + u * 0.18, bst_y, seg_area_w * boost_norm, u * 0.09, 0.96, 0.34, 0.14, 1.0);

        const spd_i: u32 = @intFromFloat(@max(0.0, car.speed_kmh));
        const spd_txt = std.fmt.bufPrint(&buf, "{d}", .{spd_i}) catch "0";
        self.drawText(spd_txt, dash_r.x + u * 0.24, dash_r.y + u * 0.62, u * 0.075, white);
        self.drawText("KMH", dash_r.x + u * 0.26, dash_r.y + u * 1.22, u * 0.022, [4]f32{ 0.62, 0.70, 0.80, 1.0 });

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

        // 5. BOTTOM-LEFT STEERING CONTROLS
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

        // 6. BOTTOM-RIGHT PEDALS & HANDBRAKE + MANUAL PADDLES
        const gas_on = gs.input.ui_gas_pressed;
        self.pushBorderRect(lay.gas_rect, 2.5, if (gas_on) [4]f32{ 0.08, 0.46, 0.34, 0.88 } else dark, if (gas_on) green else dim_bd);
        for (0..4) |gi| {
            const gy = lay.gas_rect.y + u * (0.35 + @as(f32, @floatFromInt(gi)) * 0.35);
            self.pushQuad2D(lay.gas_rect.x + u * 0.22, gy, lay.gas_rect.w - u * 0.44, u * 0.08, 0.35, 0.45, 0.52, 0.65);
        }
        self.drawTextCentered("GAS", lay.gas_rect.cx(), lay.gas_rect.y + lay.gas_rect.h - u * 0.35, u * 0.036, if (gas_on) green else white);

        const brk_on = gs.input.ui_brake_pressed;
        self.pushBorderRect(lay.brake_rect, 2.5, if (brk_on) [4]f32{ 0.52, 0.24, 0.08, 0.88 } else dark, if (brk_on) amber else dim_bd);
        for (0..3) |gi| {
            const gy = lay.brake_rect.y + u * (0.28 + @as(f32, @floatFromInt(gi)) * 0.32);
            self.pushQuad2D(lay.brake_rect.x + u * 0.22, gy, lay.brake_rect.w - u * 0.44, u * 0.08, 0.48, 0.38, 0.30, 0.65);
        }
        self.drawTextCentered("BRK", lay.brake_rect.cx(), lay.brake_rect.y + lay.brake_rect.h - u * 0.32, u * 0.034, if (brk_on) amber else white);

        const hb_on = gs.input.ui_hb_pressed;
        self.pushBorderRect(lay.handbrake_rect, 2.5, if (hb_on) [4]f32{ 0.72, 0.10, 0.22, 0.92 } else [4]f32{ 0.22, 0.07, 0.11, 0.80 }, red);
        self.drawTextCentered("E-BRK", lay.handbrake_rect.cx(), lay.handbrake_rect.cy(), u * 0.032, white);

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

    fn drawSliderWidget(
        self: *Renderer,
        rect: Rect,
        norm_val: f32,
        default_norm: f32,
        label: []const u8,
        value_txt: []const u8,
        u: f32,
        active: bool,
        accent: [4]f32,
    ) void {
        const white = [4]f32{ 0.96, 0.97, 0.99, 1.0 };
        const muted = [4]f32{ 0.66, 0.72, 0.82, 1.0 };
        const track_bg = [4]f32{ 0.14, 0.18, 0.26, 0.95 };

        // Label on top-left & crisp numeric readout on top-right
        self.drawText(label, rect.x, rect.y - u * 0.34, u * 0.030, white);
        const val_w = @as(f32, @floatFromInt(value_txt.len)) * (u * 0.032) * 6.0;
        self.drawText(value_txt, rect.x + rect.w - val_w, rect.y - u * 0.36, u * 0.032, accent);

        // Slider groove
        const track_h = u * 0.22;
        const track_y = rect.cy() - track_h * 0.5;
        self.pushBorderRect(
            .{ .x = rect.x, .y = track_y, .w = rect.w, .h = track_h },
            1.5,
            track_bg,
            if (active) accent else [4]f32{ 0.30, 0.37, 0.48, 0.9 },
        );

        // Filled active bar
        const clamped = math.clamp(norm_val, 0.0, 1.0);
        const fill_w = clamped * rect.w;
        if (fill_w > 1.0) {
            self.pushQuad2D(rect.x + 1.5, track_y + 1.5, @max(0.0, fill_w - 3.0), track_h - 3.0, accent[0], accent[1], accent[2], 0.92);
        }

        // Default center tick mark
        const def_x = rect.x + math.clamp(default_norm, 0.0, 1.0) * rect.w;
        self.pushQuad2D(def_x - 1.5, track_y - u * 0.09, 3.0, track_h + u * 0.18, muted[0], muted[1], muted[2], 0.65);

        // Chunky finger-friendly glowing thumb handle
        const knob_w = u * 0.34;
        const knob_h = u * 0.62;
        const knob_x = rect.x + clamped * rect.w - knob_w * 0.5;
        const knob_y = rect.cy() - knob_h * 0.5;
        self.pushBorderRect(
            .{ .x = knob_x, .y = knob_y, .w = knob_w, .h = knob_h },
            2.0,
            if (active) accent else white,
            if (active) white else accent,
        );
    }

    fn drawSettingsOverlay(self: *Renderer, gs: *const GameState) void {
        const lay = gs.layout;
        const u = @min(lay.w / 16.0, lay.h / 9.0);
        const cyan = [4]f32{ 0.08, 0.85, 0.96, 1.0 };
        const red = [4]f32{ 0.96, 0.18, 0.32, 1.0 };
        const amber = [4]f32{ 0.98, 0.74, 0.16, 1.0 };
        const white = [4]f32{ 0.96, 0.97, 0.99, 1.0 };
        const muted = [4]f32{ 0.64, 0.72, 0.82, 1.0 };
        const btn_bg = [4]f32{ 0.10, 0.14, 0.22, 0.94 };

        self.hudReset();

        // Translucent backdrop (keeps 3D camera visible behind modal so FOV slider previews live!)
        self.pushQuad2D(0, 0, lay.w, lay.h, 0.02, 0.04, 0.08, 0.52);

        // Modal Panel
        const p = lay.settings_panel_rect;
        self.pushBorderRect(p, 2.5, [4]f32{ 0.05, 0.07, 0.12, 0.92 }, cyan);

        // Header bar
        self.pushQuad2D(p.x + 2.5, p.y + 2.5, p.w - 5.0, u * 0.84, 0.08, 0.13, 0.21, 0.96);
        self.drawTextCentered("SETTINGS", p.cx(), p.y + u * 0.44, u * 0.044, cyan);

        // 1. Steering Sensitivity Slider (0.40x .. 2.00x, default 1.00x)
        var sbuf: [24]u8 = undefined;
        const sens_cents: u32 = @intFromFloat(@round(gs.steer_sensitivity * 100.0));
        const sens_whole = sens_cents / 100;
        const sens_frac = sens_cents % 100;
        const sens_txt = std.fmt.bufPrint(&sbuf, "{d}.{d:0>2}X", .{ sens_whole, sens_frac }) catch "1.00X";
        const sens_norm = (gs.steer_sensitivity - game_mod.SENS_MIN) / (game_mod.SENS_MAX - game_mod.SENS_MIN);
        const sens_def = (1.00 - game_mod.SENS_MIN) / (game_mod.SENS_MAX - game_mod.SENS_MIN);
        self.drawSliderWidget(
            lay.sens_slider_rect,
            sens_norm,
            sens_def,
            "STEER SENSITIVITY",
            sens_txt,
            u,
            gs.input.active_slider == 1,
            cyan,
        );

        // 2. Camera FOV Slider (45 DEG .. 85 DEG, default 60 DEG)
        var fbuf: [24]u8 = undefined;
        const fov_i: u32 = @intFromFloat(@round(gs.fov_deg));
        const fov_txt = std.fmt.bufPrint(&fbuf, "{d} DEG", .{fov_i}) catch "60 DEG";
        const fov_norm = (gs.fov_deg - game_mod.FOV_MIN) / (game_mod.FOV_MAX - game_mod.FOV_MIN);
        const fov_def = (60.0 - game_mod.FOV_MIN) / (game_mod.FOV_MAX - game_mod.FOV_MIN);
        self.drawSliderWidget(
            lay.fov_slider_rect,
            fov_norm,
            fov_def,
            "CAMERA FOV",
            fov_txt,
            u,
            gs.input.active_slider == 2,
            amber,
        );

        // 3. Quick Gear Mode & Steering Style Toggles
        const is_man = gs.car.tx_mode == .manual;
        self.pushBorderRect(lay.set_tx_rect, 2.0, btn_bg, if (is_man) red else cyan);
        self.drawTextCentered(
            if (is_man) "GEAR: MANUAL" else "GEAR: AUTO",
            lay.set_tx_rect.cx(),
            lay.set_tx_rect.cy(),
            u * 0.028,
            if (is_man) red else cyan,
        );

        const is_whl = gs.input.steer_style == .wheel;
        self.pushBorderRect(lay.set_steer_rect, 2.0, btn_bg, cyan);
        self.drawTextCentered(
            if (is_whl) "STEER: WHEEL" else "STEER: BTNS",
            lay.set_steer_rect.cx(),
            lay.set_steer_rect.cy(),
            u * 0.028,
            white,
        );

        // 3B. Prominent Full-Width EDIT CONTROLS LAYOUT button!
        self.pushBorderRect(lay.set_edit_controls_rect, 2.5, [4]f32{ 0.12, 0.24, 0.34, 0.96 }, amber);
        self.drawTextCentered("EDIT CONTROLS LAYOUT", lay.set_edit_controls_rect.cx(), lay.set_edit_controls_rect.cy(), u * 0.032, amber);

        // 4. Footer: Reset Defaults + Done/Resume
        self.pushBorderRect(lay.set_reset_rect, 2.0, btn_bg, muted);
        self.drawTextCentered("RESET", lay.set_reset_rect.cx(), lay.set_reset_rect.cy(), u * 0.032, amber);

        self.pushBorderRect(lay.set_close_rect, 2.5, [4]f32{ 0.06, 0.44, 0.56, 0.96 }, white);
        self.drawTextCentered(
            if (gs.mode == .driving) "RESUME" else "DONE",
            lay.set_close_rect.cx(),
            lay.set_close_rect.cy(),
            u * 0.036,
            white,
        );

        self.hudFlush(gs, false);
    }

    fn drawEditorSelectionHighlight(self: *Renderer, r: Rect, col: [4]f32, u: f32) void {
        const pad: f32 = 5.0;
        const c_len: f32 = u * 0.32;
        const th: f32 = 3.5;
        const x0 = r.x - pad;
        const y0 = r.y - pad;
        const x1 = r.x + r.w + pad;
        const y1 = r.y + r.h + pad;

        // Crisp glowing 4 corner brackets
        self.pushQuad2D(x0, y0, c_len, th, col[0], col[1], col[2], col[3]);
        self.pushQuad2D(x0, y0, th, c_len, col[0], col[1], col[2], col[3]);

        self.pushQuad2D(x1 - c_len, y0, c_len, th, col[0], col[1], col[2], col[3]);
        self.pushQuad2D(x1 - th, y0, th, c_len, col[0], col[1], col[2], col[3]);

        self.pushQuad2D(x0, y1 - th, c_len, th, col[0], col[1], col[2], col[3]);
        self.pushQuad2D(x0, y1 - c_len, th, c_len, col[0], col[1], col[2], col[3]);

        self.pushQuad2D(x1 - c_len, y1 - th, c_len, th, col[0], col[1], col[2], col[3]);
        self.pushQuad2D(x1 - th, y1 - c_len, th, c_len, col[0], col[1], col[2], col[3]);
    }

    fn drawControlEditorOverlay(self: *Renderer, gs: *const GameState) void {
        const lay = gs.layout;
        const u = @min(lay.w / 16.0, lay.h / 9.0);
        const cyan = [4]f32{ 0.08, 0.85, 0.96, 1.0 };
        const red = [4]f32{ 0.96, 0.18, 0.32, 1.0 };
        const amber = [4]f32{ 0.98, 0.74, 0.16, 1.0 };
        const green = [4]f32{ 0.16, 0.92, 0.56, 1.0 };
        const white = [4]f32{ 0.96, 0.97, 0.99, 1.0 };
        const dark = [4]f32{ 0.06, 0.08, 0.13, 0.82 };
        const btn_bg = [4]f32{ 0.10, 0.14, 0.22, 0.94 };

        self.hudReset();

        // Dimmed backdrop + crisp alignment grid lines so player can position controls neatly!
        self.pushQuad2D(0, 0, lay.w, lay.h, 0.02, 0.04, 0.08, 0.42);
        const grid_col = [4]f32{ 0.40, 0.65, 0.85, 0.14 };
        for (1..8) |gx| {
            const x = (@as(f32, @floatFromInt(gx)) / 8.0) * lay.w;
            self.pushQuad2D(x, 0, 1.5, lay.h, grid_col[0], grid_col[1], grid_col[2], grid_col[3]);
        }
        for (1..5) |gy| {
            const y = (@as(f32, @floatFromInt(gy)) / 5.0) * lay.h;
            self.pushQuad2D(0, y, lay.w, 1.5, grid_col[0], grid_col[1], grid_col[2], grid_col[3]);
        }

        // Render ALL editable driving controls right at their live custom positions & sizes!
        const sel = gs.input.editor_selected;
        if (gs.input.steer_style == .wheel) {
            self.drawSteeringWheel(lay.wheel_cx, lay.wheel_cy, lay.wheel_r, 0.0, sel == .wheel);
            if (sel == .wheel) {
                self.drawEditorSelectionHighlight(lay.slotRect(.wheel), cyan, u);
            }
        } else {
            self.pushBorderRect(lay.steer_left_rect, 2.5, dark, if (sel == .steer_left) cyan else white);
            self.drawTextCentered("<", lay.steer_left_rect.cx(), lay.steer_left_rect.cy(), lay.steer_left_rect.h * 0.055, white);
            if (sel == .steer_left) self.drawEditorSelectionHighlight(lay.steer_left_rect, cyan, u);

            self.pushBorderRect(lay.steer_right_rect, 2.5, dark, if (sel == .steer_right) cyan else white);
            self.drawTextCentered(">", lay.steer_right_rect.cx(), lay.steer_right_rect.cy(), lay.steer_right_rect.h * 0.055, white);
            if (sel == .steer_right) self.drawEditorSelectionHighlight(lay.steer_right_rect, cyan, u);
        }

        // GAS Pedal
        self.pushBorderRect(lay.gas_rect, 2.5, [4]f32{ 0.06, 0.24, 0.18, 0.86 }, if (sel == .gas) cyan else green);
        self.drawTextCentered("GAS", lay.gas_rect.cx(), lay.gas_rect.cy(), lay.gas_rect.w * 0.028, green);
        if (sel == .gas) self.drawEditorSelectionHighlight(lay.gas_rect, cyan, u);

        // BRAKE Pedal
        self.pushBorderRect(lay.brake_rect, 2.5, [4]f32{ 0.28, 0.14, 0.06, 0.86 }, if (sel == .brake) cyan else amber);
        self.drawTextCentered("BRK", lay.brake_rect.cx(), lay.brake_rect.cy(), lay.brake_rect.w * 0.026, amber);
        if (sel == .brake) self.drawEditorSelectionHighlight(lay.brake_rect, cyan, u);

        // HANDBRAKE
        self.pushBorderRect(lay.handbrake_rect, 2.5, [4]f32{ 0.34, 0.08, 0.14, 0.86 }, if (sel == .handbrake) cyan else red);
        self.drawTextCentered("E-BRK", lay.handbrake_rect.cx(), lay.handbrake_rect.cy(), lay.handbrake_rect.w * 0.024, white);
        if (sel == .handbrake) self.drawEditorSelectionHighlight(lay.handbrake_rect, cyan, u);

        // MANUAL SHIFT PADDLES (+ UP & - DN always shown in editor so player can place them!)
        self.pushBorderRect(lay.shift_up_rect, 2.5, dark, if (sel == .shift_up) amber else cyan);
        self.drawTextCentered("+ UP", lay.shift_up_rect.cx(), lay.shift_up_rect.cy(), lay.shift_up_rect.h * 0.032, cyan);
        if (sel == .shift_up) self.drawEditorSelectionHighlight(lay.shift_up_rect, cyan, u);

        self.pushBorderRect(lay.shift_down_rect, 2.5, dark, if (sel == .shift_down) amber else red);
        self.drawTextCentered("- DN", lay.shift_down_rect.cx(), lay.shift_down_rect.cy(), lay.shift_down_rect.h * 0.032, red);
        if (sel == .shift_down) self.drawEditorSelectionHighlight(lay.shift_down_rect, cyan, u);

        // Top Floating Control Editor Toolbar
        const bar = lay.edit_bar_rect;
        self.pushBorderRect(bar, 2.0, [4]f32{ 0.05, 0.07, 0.12, 0.94 }, cyan);

        var tbuf: [64]u8 = undefined;
        const sc = gs.input.custom_controls[@intFromEnum(sel)].scale;
        const sc_c: u32 = @intFromFloat(@round(sc * 100.0));
        const header = std.fmt.bufPrint(&tbuf, "DRAG ANY CONTROL // {s} ({d}.{d:0>2}X)", .{ sel.label(), sc_c / 100, sc_c % 100 }) catch "DRAG CONTROLS";
        self.drawTextCentered(header, bar.cx(), bar.y + u * 0.24, u * 0.026, white);

        self.pushBorderRect(lay.edit_size_dn_rect, 1.5, btn_bg, cyan);
        self.drawTextCentered("SIZE -", lay.edit_size_dn_rect.cx(), lay.edit_size_dn_rect.cy(), u * 0.025, white);

        self.pushBorderRect(lay.edit_size_up_rect, 1.5, btn_bg, cyan);
        self.drawTextCentered("SIZE +", lay.edit_size_up_rect.cx(), lay.edit_size_up_rect.cy(), u * 0.025, white);

        const is_whl = gs.input.steer_style == .wheel;
        self.pushBorderRect(lay.edit_steer_rect, 1.5, btn_bg, amber);
        self.drawTextCentered(if (is_whl) "MODE: WHEEL" else "MODE: BTNS", lay.edit_steer_rect.cx(), lay.edit_steer_rect.cy(), u * 0.024, amber);

        self.pushBorderRect(lay.edit_reset_rect, 1.5, btn_bg, red);
        self.drawTextCentered("RESET", lay.edit_reset_rect.cx(), lay.edit_reset_rect.cy(), u * 0.026, amber);

        self.pushBorderRect(lay.edit_done_rect, 2.0, [4]f32{ 0.06, 0.48, 0.36, 0.96 }, white);
        self.drawTextCentered("SAVE", lay.edit_done_rect.cx(), lay.edit_done_rect.cy(), u * 0.030, white);

        self.hudFlush(gs, false);
    }

    fn drawSteeringWheel(self: *Renderer, cx: f32, cy: f32, radius: f32, angle: f32, active: bool) void {
        const segs: usize = 36;
        const fsegs: f32 = @floatFromInt(segs);
        const rim_col = if (active) [4]f32{ 0.12, 0.82, 0.96, 0.92 } else [4]f32{ 0.80, 0.85, 0.92, 0.72 };
        const dark_rim = [4]f32{ 0.08, 0.10, 0.15, 0.78 };
        const red_mark = [4]f32{ 0.98, 0.16, 0.30, 1.0 };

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

        const spoke_angles = [3]f32{ angle, angle + math.PI, angle + math.PI * 0.5 };
        for (spoke_angles) |sa| {
            const sx = cx + @cos(sa) * (radius * 0.92);
            const sy = cy + @sin(sa) * (radius * 0.92);
            self.pushLineSeg(cx, cy, sx, sy, radius * 0.14, [4]f32{ 0.22, 0.26, 0.34, 0.88 });
        }

        const top_a = angle - math.PI * 0.5;
        const m0x = cx + @cos(top_a) * (radius * 0.80);
        const m0y = cy + @sin(top_a) * (radius * 0.80);
        const m1x = cx + @cos(top_a) * (radius * 1.12);
        const m1y = cy + @sin(top_a) * (radius * 1.12);
        self.pushLineSeg(m0x, m0y, m1x, m1y, radius * 0.16, red_mark);

        const hub = radius * 0.24;
        self.pushQuad2D(cx - hub, cy - hub, hub * 2.0, hub * 2.0, 0.10, 0.12, 0.18, 0.92);
        self.pushQuad2D(cx - hub * 0.5, cy - hub * 0.5, hub, hub, 0.95, 0.16, 0.32, 0.95);
    }
};
