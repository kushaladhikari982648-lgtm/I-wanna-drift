const std = @import("std");
const math = @import("math.zig");
const cars = @import("cars.zig");
const track_mod = @import("track.zig");

const Vec3 = math.Vec3;
const Vec2 = math.Vec2;
const ColorRGB = cars.ColorRGB;
const Track = track_mod.Track;

/// Flat-shaded low-poly 3D vertex (36 bytes, tightly packed for GLES2 / WebGL).
pub const Vertex = extern struct {
    px: f32,
    py: f32,
    pz: f32,
    nx: f32,
    ny: f32,
    nz: f32,
    r: f32,
    g: f32,
    b: f32,
};

pub const MeshBuilder = struct {
    buf: []Vertex,
    len: usize = 0,

    pub fn init(buf: []Vertex) MeshBuilder {
        return .{ .buf = buf, .len = 0 };
    }

    pub fn slice(self: *const MeshBuilder) []const Vertex {
        return self.buf[0..self.len];
    }

    pub fn addTri(self: *MeshBuilder, a: Vec3, b: Vec3, c: Vec3, col: ColorRGB) void {
        if (self.len + 3 > self.buf.len) return;
        const n = b.sub(a).cross(c.sub(a)).norm();
        self.buf[self.len + 0] = .{ .px = a.x, .py = a.y, .pz = a.z, .nx = n.x, .ny = n.y, .nz = n.z, .r = col.r, .g = col.g, .b = col.b };
        self.buf[self.len + 1] = .{ .px = b.x, .py = b.y, .pz = b.z, .nx = n.x, .ny = n.y, .nz = n.z, .r = col.r, .g = col.g, .b = col.b };
        self.buf[self.len + 2] = .{ .px = c.x, .py = c.y, .pz = c.z, .nx = n.x, .ny = n.y, .nz = n.z, .r = col.r, .g = col.g, .b = col.b };
        self.len += 3;
    }

    pub fn addQuad(self: *MeshBuilder, a: Vec3, b: Vec3, c: Vec3, d: Vec3, col: ColorRGB) void {
        self.addTri(a, b, c, col);
        self.addTri(a, c, d, col);
    }

    /// Axis-aligned box centered at `center` with full dimensions `size`.
    pub fn addBox(self: *MeshBuilder, center: Vec3, size: Vec3, col: ColorRGB) void {
        const hx = size.x * 0.5;
        const hy = size.y * 0.5;
        const hz = size.z * 0.5;
        self.addPrism(
            center.x - hx, center.x + hx,
            center.y - hy, center.y + hy,
            center.z - hz, center.z + hz,
            col,
        );
    }

    pub fn addPrism(self: *MeshBuilder, x0: f32, x1: f32, y0: f32, y1: f32, z0: f32, z1: f32, col: ColorRGB) void {
        const v000 = Vec3.init(x0, y0, z0);
        const v100 = Vec3.init(x1, y0, z0);
        const v110 = Vec3.init(x1, y1, z0);
        const v010 = Vec3.init(x0, y1, z0);
        const v001 = Vec3.init(x0, y0, z1);
        const v101 = Vec3.init(x1, y0, z1);
        const v111 = Vec3.init(x1, y1, z1);
        const v011 = Vec3.init(x0, y1, z1);

        // +Z front
        self.addQuad(v001, v101, v111, v011, col);
        // -Z back
        self.addQuad(v100, v000, v010, v110, col);
        // +Y top
        self.addQuad(v011, v111, v110, v010, col);
        // -Y bottom
        self.addQuad(v000, v100, v101, v001, col);
        // +X left
        self.addQuad(v101, v100, v110, v111, col);
        // -X right
        self.addQuad(v000, v001, v011, v010, col);
    }

    /// Tapered low-poly loft between two rectangular cross-sections along Z (z0 -> z1).
    pub fn addLoftZ(
        self: *MeshBuilder,
        z0: f32, w0: f32, yb0: f32, yt0: f32,
        z1: f32, w1: f32, yb1: f32, yt1: f32,
        col_top: ColorRGB,
        col_side: ColorRGB,
        cap_back: bool,
        cap_front: bool,
    ) void {
        const b00 = Vec3.init(-w0, yb0, z0);
        const b10 = Vec3.init(w0, yb0, z0);
        const t10 = Vec3.init(w0, yt0, z0);
        const t00 = Vec3.init(-w0, yt0, z0);

        const b01 = Vec3.init(-w1, yb1, z1);
        const b11 = Vec3.init(w1, yb1, z1);
        const t11 = Vec3.init(w1, yt1, z1);
        const t01 = Vec3.init(-w1, yt1, z1);

        // Top
        self.addQuad(t01, t11, t10, t00, col_top);
        // Bottom
        self.addQuad(b00, b10, b11, b01, .{ .r = 0.08, .g = 0.09, .b = 0.11 });
        // +X side
        self.addQuad(b11, b10, t10, t11, col_side);
        // -X side
        self.addQuad(b00, b01, t01, t00, col_side);

        if (cap_front) self.addQuad(b01, b11, t11, t01, col_side);
        if (cap_back) self.addQuad(b10, b00, t00, t10, col_side);
    }

    /// Low-poly cylinder along Y axis (for trees, tires, cones, columns).
    pub fn addCylinderY(self: *MeshBuilder, cx: f32, cy0: f32, cy1: f32, cz: f32, r0: f32, r1: f32, segs: usize, col: ColorRGB) void {
        const fsegs: f32 = @floatFromInt(segs);
        for (0..segs) |i| {
            const a0 = (@as(f32, @floatFromInt(i)) / fsegs) * math.TAU;
            const a1 = (@as(f32, @floatFromInt(i + 1)) / fsegs) * math.TAU;
            const c0 = @cos(a0);
            const s0 = @sin(a0);
            const c1 = @cos(a1);
            const s1 = @sin(a1);

            const p00 = Vec3.init(cx + c0 * r0, cy0, cz + s0 * r0);
            const p10 = Vec3.init(cx + c1 * r0, cy0, cz + s1 * r0);
            const p11 = Vec3.init(cx + c1 * r1, cy1, cz + s1 * r1);
            const p01 = Vec3.init(cx + c0 * r1, cy1, cz + s0 * r1);

            self.addQuad(p00, p01, p11, p10, col);
            if (r1 > 0.001) {
                self.addTri(Vec3.init(cx, cy1, cz), p01, p11, col);
            }
        }
    }
};

/// Build stylized FR-Legends-inspired low-poly car body mesh (centered at ground y=0, facing +Z).
pub fn buildCarBodyMesh(car_id: cars.CarId, out_buf: []Vertex) []const Vertex {
    var mb = MeshBuilder.init(out_buf);
    const sp = cars.getCar(car_id);

    const p1 = sp.body_primary;
    const p2 = sp.body_secondary;
    const acc = sp.accent_color;
    const dark = ColorRGB{ .r = 0.11, .g = 0.12, .b = 0.15 };
    const carbon = ColorRGB{ .r = 0.16, .g = 0.17, .b = 0.21 };
    const glass = ColorRGB{ .r = 0.10, .g = 0.16, .b = 0.26 };
    const chrome = ColorRGB{ .r = 0.80, .g = 0.84, .b = 0.89 };
    const light_f = ColorRGB{ .r = 0.96, .g = 0.98, .b = 1.00 };
    const amber = ColorRGB{ .r = 0.98, .g = 0.62, .b = 0.12 };
    const tail_r = ColorRGB{ .r = 0.86, .g = 0.12, .b = 0.18 };

    if (!sp.is_boxy_chassis) {
        // ============================================================
        // KURODA S15 VIPERA — Sleek Widebody Late-90s JDM Drift Coupe
        // ============================================================
        // Lower aero chassis (front splitter -> side skirts -> rear diffuser)
        mb.addLoftZ(-2.18, 0.84, 0.18, 0.42, -1.65, 0.90, 0.17, 0.45, p2, p2, true, false);
        mb.addLoftZ(-1.65, 0.90, 0.17, 0.45, 1.58, 0.90, 0.17, 0.44, p1, p2, false, false);
        mb.addLoftZ(1.58, 0.90, 0.17, 0.44, 2.24, 0.82, 0.16, 0.39, p1, p1, false, true);

        // Upper sculpted beltline & sleek sloping nose
        mb.addLoftZ(-2.14, 0.82, 0.42, 0.80, -1.30, 0.88, 0.45, 0.84, p1, p1, true, false);
        mb.addLoftZ(-1.30, 0.88, 0.45, 0.84, 0.90, 0.88, 0.44, 0.82, p1, p1, false, false);
        mb.addLoftZ(0.90, 0.88, 0.44, 0.82, 1.85, 0.85, 0.42, 0.72, p1, p1, false, false);
        mb.addLoftZ(1.85, 0.85, 0.42, 0.72, 2.24, 0.78, 0.39, 0.56, p1, p1, false, true);

        // Widebody front & rear overfender flares
        for ([_]f32{ -1.0, 1.0 }) |sx| {
            mb.addBox(Vec3.init(sx * 0.88, 0.46, 1.24), Vec3.init(0.14, 0.34, 0.92), p1);
            mb.addBox(Vec3.init(sx * 0.90, 0.48, -1.26), Vec3.init(0.16, 0.38, 1.02), p2);
            // Red aero side-skirt lip
            mb.addBox(Vec3.init(sx * 0.91, 0.19, -0.02), Vec3.init(0.08, 0.08, 1.62), p2);
            // Side racing diagonal stripe
            mb.addBox(Vec3.init(sx * 0.895, 0.58, -0.45), Vec3.init(0.03, 0.20, 0.95), p2);
            // White drift number plate on doors
            mb.addBox(Vec3.init(sx * 0.895, 0.62, 0.22), Vec3.init(0.03, 0.24, 0.44), acc);
        }

        // Sleek Fastback Greenhouse / Cabin
        // Windshield + Roof + Sloped Rear Glass
        mb.addLoftZ(0.28, 0.67, 0.82, 1.24, 0.94, 0.76, 0.81, 0.84, glass, glass, false, false); // front glass
        mb.addLoftZ(-0.72, 0.66, 0.84, 1.25, 0.28, 0.67, 0.82, 1.24, p1, glass, false, false); // main cabin
        mb.addLoftZ(-1.58, 0.74, 0.83, 0.86, -0.72, 0.66, 0.84, 1.25, glass, glass, false, false); // fastback rear glass
        // Crimson windshield sunstrip + roof racing stripe
        mb.addBox(Vec3.init(0.0, 1.255, -0.18), Vec3.init(0.54, 0.03, 0.94), p2);
        mb.addBox(Vec3.init(0.0, 1.18, 0.44), Vec3.init(1.24, 0.08, 0.16), p2);
        // Hood vent + racing hood decal
        mb.addBox(Vec3.init(0.0, 0.78, 1.44), Vec3.init(0.56, 0.04, 0.52), acc);
        mb.addBox(Vec3.init(0.0, 0.80, 1.18), Vec3.init(0.46, 0.03, 0.16), carbon);

        // Front aero splitter + intercooler grille + aggressive swept S15 headlights
        mb.addBox(Vec3.init(0.0, 0.16, 2.26), Vec3.init(1.66, 0.07, 0.22), p2);
        mb.addBox(Vec3.init(0.0, 0.30, 2.23), Vec3.init(0.96, 0.20, 0.08), dark);
        mb.addBox(Vec3.init(0.0, 0.29, 2.26), Vec3.init(0.76, 0.14, 0.05), chrome); // FMIC intercooler!
        for ([_]f32{ -1.0, 1.0 }) |sx| {
            mb.addBox(Vec3.init(sx * 0.58, 0.55, 2.21), Vec3.init(0.38, 0.11, 0.10), light_f);
            mb.addBox(Vec3.init(sx * 0.74, 0.54, 2.15), Vec3.init(0.09, 0.09, 0.14), amber);
            // Side aero mirrors
            mb.addBox(Vec3.init(sx * 0.84, 0.90, 0.48), Vec3.init(0.20, 0.11, 0.14), p1);
        }

        // Tall Low-Poly Carbon GT Drift Wing
        mb.addBox(Vec3.init(0.0, 1.12, -2.02), Vec3.init(1.68, 0.05, 0.30), carbon);
        for ([_]f32{ -1.0, 1.0 }) |sx| {
            mb.addBox(Vec3.init(sx * 0.48, 0.95, -1.96), Vec3.init(0.05, 0.32, 0.16), dark);
            // Wing endplates
            mb.addBox(Vec3.init(sx * 0.85, 1.12, -2.02), Vec3.init(0.04, 0.20, 0.34), p2);
        }

        // Rear diffuser, twin exhaust cannons & swept S15 taillights
        mb.addBox(Vec3.init(0.0, 0.22, -2.20), Vec3.init(1.30, 0.16, 0.10), dark);
        mb.addBox(Vec3.init(-0.46, 0.22, -2.26), Vec3.init(0.11, 0.11, 0.18), chrome);
        mb.addBox(Vec3.init(-0.30, 0.22, -2.26), Vec3.init(0.11, 0.11, 0.18), chrome);
        for ([_]f32{ -1.0, 1.0 }) |sx| {
            mb.addBox(Vec3.init(sx * 0.55, 0.65, -2.17), Vec3.init(0.42, 0.14, 0.08), tail_r);
        }
    } else {
        // ============================================================
        // KURODA S13 KAZE — Classic Boxy 90s Notchback JDM Drift Coupe
        // ============================================================
        // Signature Two-Tone lower cladding (Gunmetal Slate)
        mb.addLoftZ(-2.16, 0.84, 0.19, 0.48, -1.55, 0.86, 0.18, 0.49, p2, p2, true, false);
        mb.addLoftZ(-1.55, 0.86, 0.18, 0.49, 1.55, 0.86, 0.18, 0.48, p2, p2, false, false);
        mb.addLoftZ(1.55, 0.86, 0.18, 0.48, 2.20, 0.82, 0.18, 0.45, p2, p2, false, true);

        // Signature Two-Tone upper body (Seafoam Jade) — boxy crisp wedge!
        mb.addLoftZ(-2.14, 0.82, 0.48, 0.83, -1.20, 0.84, 0.49, 0.85, p1, p1, true, false);
        mb.addLoftZ(-1.20, 0.84, 0.49, 0.85, 0.88, 0.84, 0.48, 0.84, p1, p1, false, false);
        mb.addLoftZ(0.88, 0.84, 0.48, 0.84, 2.18, 0.81, 0.45, 0.68, p1, p1, false, true);

        // Gold two-tone beltline pinstripe + subtle flared fenders
        for ([_]f32{ -1.0, 1.0 }) |sx| {
            mb.addBox(Vec3.init(sx * 0.855, 0.485, 0.0), Vec3.init(0.03, 0.04, 4.18), acc);
            mb.addBox(Vec3.init(sx * 0.86, 0.46, 1.20), Vec3.init(0.11, 0.30, 0.86), p2);
            mb.addBox(Vec3.init(sx * 0.87, 0.47, -1.24), Vec3.init(0.12, 0.32, 0.90), p2);
        }

        // Classic Upright S13 Notchback Greenhouse + Flat Rear Trunk Deck
        mb.addLoftZ(0.32, 0.68, 0.84, 1.26, 0.86, 0.76, 0.84, 0.86, glass, glass, false, false);
        mb.addLoftZ(-0.84, 0.68, 0.85, 1.26, 0.32, 0.68, 0.84, 1.26, p1, glass, false, false);
        mb.addLoftZ(-1.26, 0.75, 0.85, 0.87, -0.84, 0.68, 0.85, 1.26, glass, glass, false, false);
        // Dark pillar trim
        mb.addBox(Vec3.init(0.0, 1.265, -0.26), Vec3.init(1.26, 0.03, 1.12), p1);

        // Front classic JDM brick headlights, recessed dark slatted grille, chin lip, intercooler
        mb.addBox(Vec3.init(0.0, 0.18, 2.22), Vec3.init(1.62, 0.08, 0.16), dark);
        mb.addBox(Vec3.init(0.0, 0.32, 2.21), Vec3.init(1.06, 0.17, 0.07), dark);
        mb.addBox(Vec3.init(0.0, 0.31, 2.24), Vec3.init(0.72, 0.12, 0.04), chrome);
        mb.addBox(Vec3.init(0.0, 0.58, 2.19), Vec3.init(0.52, 0.13, 0.06), dark); // center grille
        for ([_]f32{ -1.0, 1.0 }) |sx| {
            // Iconic S13 brick headlights + amber corner lamps
            mb.addBox(Vec3.init(sx * 0.50, 0.58, 2.19), Vec3.init(0.36, 0.13, 0.07), light_f);
            mb.addBox(Vec3.init(sx * 0.74, 0.58, 2.16), Vec3.init(0.11, 0.12, 0.12), amber);
            // Boxy side mirrors
            mb.addBox(Vec3.init(sx * 0.82, 0.90, 0.42), Vec3.init(0.18, 0.10, 0.12), p1);
        }

        // Clean Low-Poly Ducktail Lip Spoiler on flat notchback trunk
        mb.addBox(Vec3.init(0.0, 0.88, -2.06), Vec3.init(1.58, 0.11, 0.22), p1);
        mb.addBox(Vec3.init(0.0, 0.93, -2.13), Vec3.init(1.56, 0.06, 0.10), p2);

        // Classic S13 wide rear light bar & big angled street exhaust cannon
        mb.addBox(Vec3.init(0.0, 0.65, -2.16), Vec3.init(1.48, 0.16, 0.06), dark);
        for ([_]f32{ -1.0, 1.0 }) |sx| {
            mb.addBox(Vec3.init(sx * 0.50, 0.66, -2.175), Vec3.init(0.42, 0.12, 0.05), tail_r);
            mb.addBox(Vec3.init(sx * 0.68, 0.61, -2.175), Vec3.init(0.12, 0.06, 0.05), amber);
        }
        mb.addBox(Vec3.init(-0.50, 0.23, -2.25), Vec3.init(0.14, 0.14, 0.22), chrome);
    }

    return mb.slice();
}

/// Build glowing brake-light overlay quad (drawn brightly when braking or handbraking).
pub fn buildBrakeLightMesh(out_buf: []Vertex) []const Vertex {
    var mb = MeshBuilder.init(out_buf);
    const glow = ColorRGB{ .r = 1.0, .g = 0.12, .b = 0.16 };
    for ([_]f32{ -1.0, 1.0 }) |sx| {
        mb.addBox(Vec3.init(sx * 0.52, 0.66, -2.20), Vec3.init(0.44, 0.14, 0.04), glow);
    }
    return mb.slice();
}

/// Build a stylized low-poly deep-dish JDM drift wheel (centered at origin, axle along X).
pub fn buildWheelMesh(rim_color: ColorRGB, out_buf: []Vertex) []const Vertex {
    var mb = MeshBuilder.init(out_buf);
    const tire_col = ColorRGB{ .r = 0.11, .g = 0.11, .b = 0.13 };
    const dish_col = ColorRGB{ .r = 0.78, .g = 0.80, .b = 0.84 };
    const hub_col = ColorRGB{ .r = 0.18, .g = 0.19, .b = 0.22 };

    const segs: usize = 12;
    const fsegs: f32 = @floatFromInt(segs);
    const r_outer: f32 = 0.315;
    const r_rim: f32 = 0.215;
    const hw: f32 = 0.135;

    for (0..segs) |i| {
        const a0 = (@as(f32, @floatFromInt(i)) / fsegs) * math.TAU;
        const a1 = (@as(f32, @floatFromInt(i + 1)) / fsegs) * math.TAU;
        const c0 = @cos(a0);
        const s0 = @sin(a0);
        const c1 = @cos(a1);
        const s1 = @sin(a1);

        // Tire tread outer band
        const o0l = Vec3.init(hw, c0 * r_outer, s0 * r_outer);
        const o1l = Vec3.init(hw, c1 * r_outer, s1 * r_outer);
        const o0r = Vec3.init(-hw, c0 * r_outer, s0 * r_outer);
        const o1r = Vec3.init(-hw, c1 * r_outer, s1 * r_outer);
        mb.addQuad(o0l, o0r, o1r, o1l, tire_col);

        // Sidewalls (+X and -X)
        const i0l = Vec3.init(hw, c0 * r_rim, s0 * r_rim);
        const i1l = Vec3.init(hw, c1 * r_rim, s1 * r_rim);
        const i0r = Vec3.init(-hw, c0 * r_rim, s0 * r_rim);
        const i1r = Vec3.init(-hw, c1 * r_rim, s1 * r_rim);
        mb.addQuad(i0l, o0l, o1l, i1l, tire_col);
        mb.addQuad(o0r, i0r, i1r, o1r, tire_col);

        // Deep-dish metallic lip & recessed rim face (both sides so left/right wheels both look clean!)
        const d0l = Vec3.init(hw * 0.62, c0 * (r_rim * 0.88), s0 * (r_rim * 0.88));
        const d1l = Vec3.init(hw * 0.62, c1 * (r_rim * 0.88), s1 * (r_rim * 0.88));
        const d0r = Vec3.init(-hw * 0.62, c0 * (r_rim * 0.88), s0 * (r_rim * 0.88));
        const d1r = Vec3.init(-hw * 0.62, c1 * (r_rim * 0.88), s1 * (r_rim * 0.88));
        mb.addQuad(d0l, i0l, i1l, d1l, dish_col);
        mb.addQuad(i0r, d0r, d1r, i1r, dish_col);

        // Alternating spoke / dark cutout pattern so wheel spin is super visible!
        const face_col = if (i % 2 == 0) rim_color else hub_col;
        mb.addTri(Vec3.init(hw * 0.68, 0, 0), d0l, d1l, face_col);
        mb.addTri(Vec3.init(-hw * 0.68, 0, 0), d1r, d0r, face_col);
    }
    return mb.slice();
}

/// Build chunky FR-Legends-style geometric low-poly tire smoke puff mesh.
pub fn buildSmokePuffMesh(out_buf: []Vertex) []const Vertex {
    var mb = MeshBuilder.init(out_buf);
    const col_top = ColorRGB{ .r = 0.96, .g = 0.97, .b = 0.99 };
    const col_bot = ColorRGB{ .r = 0.82, .g = 0.86, .b = 0.91 };
    const top = Vec3.init(0, 1.0, 0);
    const bot = Vec3.init(0, -0.85, 0);
    const segs: usize = 6;
    const fsegs: f32 = @floatFromInt(segs);
    for (0..segs) |i| {
        const a0 = (@as(f32, @floatFromInt(i)) / fsegs) * math.TAU;
        const a1 = (@as(f32, @floatFromInt(i + 1)) / fsegs) * math.TAU;
        const r0: f32 = if (i % 2 == 0) 1.0 else 0.88;
        const r1: f32 = if ((i + 1) % 2 == 0) 1.0 else 0.88;
        const p0 = Vec3.init(@cos(a0) * r0, 0.1, @sin(a0) * r0);
        const p1 = Vec3.init(@cos(a1) * r1, 0.1, @sin(a1) * r1);
        mb.addTri(top, p1, p0, col_top);
        mb.addTri(bot, p0, p1, col_bot);
    }
    return mb.slice();
}

/// Build the entire Kaze Drift Park low-poly circuit + scenery into a single static VBO!
pub fn buildTrackMesh(track: *const Track, out_buf: []Vertex) []const Vertex {
    var mb = MeshBuilder.init(out_buf);

    // 1. Stylized low-poly ground apron (lush Japanese Touge park emerald-sage)
    const grass_a = ColorRGB{ .r = 0.20, .g = 0.50, .b = 0.30 };
    const grass_b = ColorRGB{ .r = 0.17, .g = 0.44, .b = 0.27 };
    const grid_n: usize = 12;
    const extent: f32 = 360.0;
    const cell = (extent * 2.0) / @as(f32, @floatFromInt(grid_n));
    for (0..grid_n) |gx| {
        for (0..grid_n) |gz| {
            const x0 = -extent + @as(f32, @floatFromInt(gx)) * cell;
            const z0 = -extent + @as(f32, @floatFromInt(gz)) * cell;
            const x1 = x0 + cell;
            const z1 = z0 + cell;
            const col = if ((gx + gz) % 2 == 0) grass_a else grass_b;
            mb.addQuad(
                Vec3.init(x0, -0.06, z0),
                Vec3.init(x0, -0.06, z1),
                Vec3.init(x1, -0.06, z1),
                Vec3.init(x1, -0.06, z0),
                col,
            );
        }
    }

    // 2. Asphalt road ribbon, crisp edge lines, 3D red/white curbs & Armco guardrails
    const asphalt_a = ColorRGB{ .r = 0.18, .g = 0.19, .b = 0.23 };
    const asphalt_b = ColorRGB{ .r = 0.165, .g = 0.175, .b = 0.215 };
    const line_w = ColorRGB{ .r = 0.90, .g = 0.92, .b = 0.95 };
    const curb_r = ColorRGB{ .r = 0.90, .g = 0.18, .b = 0.22 };
    const curb_w = ColorRGB{ .r = 0.95, .g = 0.96, .b = 0.98 };
    const rail_col = ColorRGB{ .r = 0.80, .g = 0.84, .b = 0.89 };
    const rail_post = ColorRGB{ .r = 0.32, .g = 0.35, .b = 0.40 };
    const runoff_col = ColorRGB{ .r = 0.27, .g = 0.28, .b = 0.31 };

    const rw = track_mod.ROAD_HALF_WIDTH;
    const cw = rw + track_mod.CURB_WIDTH;
    const ww = track_mod.WALL_HALF_WIDTH;

    for (0..track_mod.TRACK_SAMPLES) |i| {
        const p0 = track.points[i];
        const p1 = track.points[(i + 1) % track_mod.TRACK_SAMPLES];

        // Outer runoff shoulder
        const ro_l0 = p0.pos.add(p0.right.scale(-ww));
        const ro_r0 = p0.pos.add(p0.right.scale(ww));
        const ro_l1 = p1.pos.add(p1.right.scale(-ww));
        const ro_r1 = p1.pos.add(p1.right.scale(ww));
        mb.addQuad(
            Vec3.init(ro_l0.x, -0.02, ro_l0.y),
            Vec3.init(ro_r0.x, -0.02, ro_r0.y),
            Vec3.init(ro_r1.x, -0.02, ro_r1.y),
            Vec3.init(ro_l1.x, -0.02, ro_l1.y),
            runoff_col,
        );

        // Main asphalt road
        const a_l0 = p0.pos.add(p0.right.scale(-rw));
        const a_r0 = p0.pos.add(p0.right.scale(rw));
        const a_l1 = p1.pos.add(p1.right.scale(-rw));
        const a_r1 = p1.pos.add(p1.right.scale(rw));
        const a_col = if (i % 2 == 0) asphalt_a else asphalt_b;
        mb.addQuad(
            Vec3.init(a_l0.x, 0.01, a_l0.y),
            Vec3.init(a_r0.x, 0.01, a_r0.y),
            Vec3.init(a_r1.x, 0.01, a_r1.y),
            Vec3.init(a_l1.x, 0.01, a_l1.y),
            a_col,
        );

        // Center dashed guide line
        if (i % 3 == 0) {
            const c_l0 = p0.pos.add(p0.right.scale(-0.14));
            const c_r0 = p0.pos.add(p0.right.scale(0.14));
            const c_l1 = p1.pos.add(p1.right.scale(-0.14));
            const c_r1 = p1.pos.add(p1.right.scale(0.14));
            mb.addQuad(
                Vec3.init(c_l0.x, 0.022, c_l0.y),
                Vec3.init(c_r0.x, 0.022, c_r0.y),
                Vec3.init(c_r1.x, 0.022, c_r1.y),
                Vec3.init(c_l1.x, 0.022, c_l1.y),
                line_w,
            );
        }

        // Start/Finish checkered pattern near index 16
        if (i == 16) {
            const checks: usize = 8;
            for (0..checks) |c| {
                const f0 = -rw + (@as(f32, @floatFromInt(c)) / @as(f32, @floatFromInt(checks))) * (rw * 2.0);
                const f1 = -rw + (@as(f32, @floatFromInt(c + 1)) / @as(f32, @floatFromInt(checks))) * (rw * 2.0);
                const q0 = p0.pos.add(p0.right.scale(f0));
                const q1 = p0.pos.add(p0.right.scale(f1));
                const q2 = p1.pos.add(p1.right.scale(f1));
                const q3 = p1.pos.add(p1.right.scale(f0));
                const ccol = if (c % 2 == 0) curb_w else ColorRGB{ .r = 0.08, .g = 0.09, .b = 0.11 };
                mb.addQuad(
                    Vec3.init(q0.x, 0.026, q0.y),
                    Vec3.init(q1.x, 0.026, q1.y),
                    Vec3.init(q2.x, 0.026, q2.y),
                    Vec3.init(q3.x, 0.026, q3.y),
                    ccol,
                );
            }
        }

        // Alternating Red & White 3D Curbstones on both sides
        const ccol = if ((i / 2) % 2 == 0) curb_r else curb_w;
        for ([_]f32{ -1.0, 1.0 }) |side| {
            const in0 = p0.pos.add(p0.right.scale(side * rw));
            const out0 = p0.pos.add(p0.right.scale(side * cw));
            const in1 = p1.pos.add(p1.right.scale(side * rw));
            const out1 = p1.pos.add(p1.right.scale(side * cw));
            if (side > 0.0) {
                mb.addQuad(
                    Vec3.init(in0.x, 0.03, in0.y),
                    Vec3.init(out0.x, 0.09, out0.y),
                    Vec3.init(out1.x, 0.09, out1.y),
                    Vec3.init(in1.x, 0.03, in1.y),
                    ccol,
                );
            } else {
                mb.addQuad(
                    Vec3.init(out0.x, 0.09, out0.y),
                    Vec3.init(in0.x, 0.03, in0.y),
                    Vec3.init(in1.x, 0.03, in1.y),
                    Vec3.init(out1.x, 0.09, out1.y),
                    ccol,
                );
            }

            // Continuous low-poly Armco guardrail wall along boundary
            const w0 = p0.pos.add(p0.right.scale(side * ww));
            const w1 = p1.pos.add(p1.right.scale(side * ww));
            const wall_c = if ((i / 3) % 2 == 0 and @abs(p0.curvature) > 0.035)
                (if ((i / 3) % 4 == 0) curb_r else curb_w)
            else
                rail_col;

            if (side > 0.0) {
                mb.addQuad(
                    Vec3.init(w0.x, 0.25, w0.y),
                    Vec3.init(w0.x, 0.92, w0.y),
                    Vec3.init(w1.x, 0.92, w1.y),
                    Vec3.init(w1.x, 0.25, w1.y),
                    wall_c,
                );
            } else {
                mb.addQuad(
                    Vec3.init(w1.x, 0.25, w1.y),
                    Vec3.init(w1.x, 0.92, w1.y),
                    Vec3.init(w0.x, 0.92, w0.y),
                    Vec3.init(w0.x, 0.25, w0.y),
                    wall_c,
                );
            }

            // Guardrail support post every 4 segments
            if (i % 4 == 0) {
                const post_pos = p0.pos.add(p0.right.scale(side * (ww + 0.25)));
                mb.addBox(Vec3.init(post_pos.x, 0.45, post_pos.y), Vec3.init(0.22, 0.95, 0.22), rail_post);
            }
        }
    }

    // 3. Start/Finish Overhead Drift Gantry Arch (vibrant cyan + crimson FR Legends touch!)
    {
        const gp = track.points[16];
        const gl = gp.pos.add(gp.right.scale(-(ww + 0.4)));
        const gr = gp.pos.add(gp.right.scale(ww + 0.4));
        const pillar_c = ColorRGB{ .r = 0.14, .g = 0.16, .b = 0.22 };
        const neon_c = ColorRGB{ .r = 0.10, .g = 0.84, .b = 0.96 };
        const neon_r = ColorRGB{ .r = 0.95, .g = 0.16, .b = 0.34 };

        mb.addBox(Vec3.init(gl.x, 3.6, gl.y), Vec3.init(1.1, 7.2, 1.1), pillar_c);
        mb.addBox(Vec3.init(gr.x, 3.6, gr.y), Vec3.init(1.1, 7.2, 1.1), pillar_c);

        // Overhead banner beam spanning left-to-right pillar
        const b0 = Vec3.init(gl.x, 6.2, gl.y);
        const b1 = Vec3.init(gr.x, 6.2, gr.y);
        const b2 = Vec3.init(gr.x, 7.6, gr.y);
        const b3 = Vec3.init(gl.x, 7.6, gl.y);
        mb.addQuad(b0, b1, b2, b3, pillar_c);
        mb.addQuad(b1, b0, b3, b2, pillar_c);
        // Neon top & bottom trim strips
        mb.addQuad(Vec3.init(gl.x, 6.0, gl.y), Vec3.init(gr.x, 6.0, gr.y), b1, b0, neon_c);
        mb.addQuad(b3, b2, Vec3.init(gr.x, 7.85, gr.y), Vec3.init(gl.x, 7.85, gl.y), neon_r);
    }

    // 4. 5 Drift Clipping Zone Markers (glowing cyan/crimson apex boxes!)
    const clip_cyan = ColorRGB{ .r = 0.08, .g = 0.92, .b = 0.98 };
    const clip_pink = ColorRGB{ .r = 0.96, .g = 0.18, .b = 0.42 };
    for (0..track.clip_zones.len) |ci| {
        const cz = track.clip_zones[ci];
        for (0..5) |k| {
            const idx = (cz.sample_idx + track_mod.TRACK_SAMPLES - 2 + k) % track_mod.TRACK_SAMPLES;
            const pt0 = track.points[idx];
            const pt1 = track.points[(idx + 1) % track_mod.TRACK_SAMPLES];
            const s_in = cz.side * (rw - 2.2);
            const s_out = cz.side * (rw - 0.15);
            const q0 = pt0.pos.add(pt0.right.scale(s_in));
            const q1 = pt0.pos.add(pt0.right.scale(s_out));
            const q2 = pt1.pos.add(pt1.right.scale(s_out));
            const q3 = pt1.pos.add(pt1.right.scale(s_in));
            const zc = if (k % 2 == 0) clip_cyan else clip_pink;
            mb.addQuad(
                Vec3.init(q0.x, 0.032, q0.y),
                Vec3.init(q1.x, 0.032, q1.y),
                Vec3.init(q2.x, 0.032, q2.y),
                Vec3.init(q3.x, 0.032, q3.y),
                zc,
            );
        }
        // Trackside clipping cone / totem pole
        const cp = track.clipZoneWorldPos(ci);
        mb.addCylinderY(cp.x, 0.0, 1.8, cp.y, 0.42, 0.12, 6, clip_pink);
        mb.addCylinderY(cp.x, 1.8, 2.3, cp.y, 0.30, 0.30, 6, clip_cyan);
    }

    // 5. Low-Poly Japanese Scenery: Sakura Cherry Blossom Trees & Pine Trees around track!
    const trunk_c = ColorRGB{ .r = 0.36, .g = 0.24, .b = 0.18 };
    const sakura_a = ColorRGB{ .r = 0.96, .g = 0.62, .b = 0.76 };
    const sakura_b = ColorRGB{ .r = 0.98, .g = 0.76, .b = 0.85 };
    const pine_a = ColorRGB{ .r = 0.12, .g = 0.36, .b = 0.24 };
    const pine_b = ColorRGB{ .r = 0.16, .g = 0.44, .b = 0.28 };

    var i: usize = 0;
    while (i < track_mod.TRACK_SAMPLES) : (i += 6) {
        const pt = track.points[i];
        const side: f32 = if ((i / 6) % 2 == 0) 1.0 else -1.0;
        const offset: f32 = ww + 6.5 + @as(f32, @floatFromInt((i * 7) % 11));
        const cand = pt.pos.add(pt.right.scale(side * offset));

        // Verify tree isn't accidentally inside another track loop segment!
        const tq = track.query(cand.x, cand.y);
        if (@abs(tq.lateral_offset) < ww + 4.0) continue;

        if ((i / 6) % 3 == 0) {
            // Stylized Low-Poly Sakura Tree (matches logo vibe!)
            mb.addCylinderY(cand.x, 0.0, 3.0, cand.y, 0.38, 0.26, 5, trunk_c);
            mb.addCylinderY(cand.x, 2.6, 5.2, cand.y, 2.4, 1.4, 6, sakura_a);
            mb.addCylinderY(cand.x, 4.6, 6.4, cand.y, 1.6, 0.3, 6, sakura_b);
        } else {
            // Stylized Low-Poly Japanese Pine
            mb.addCylinderY(cand.x, 0.0, 2.2, cand.y, 0.32, 0.22, 5, trunk_c);
            mb.addCylinderY(cand.x, 1.8, 5.4, cand.y, 2.2, 0.15, 5, pine_a);
            mb.addCylinderY(cand.x, 4.0, 7.6, cand.y, 1.5, 0.1, 5, pine_b);
        }
    }

    // 6. Spectator Grandstand beside the Start/Finish straight!
    {
        const gp = track.points[10];
        const base = gp.pos.add(gp.right.scale(-(ww + 8.5)));
        const stand_c = ColorRGB{ .r = 0.24, .g = 0.27, .b = 0.34 };
        const roof_c = ColorRGB{ .r = 0.92, .g = 0.18, .b = 0.32 };
        const seat_c = ColorRGB{ .r = 0.14, .g = 0.72, .b = 0.88 };
        mb.addBox(Vec3.init(base.x, 1.2, base.y), Vec3.init(5.5, 2.4, 24.0), stand_c);
        mb.addBox(Vec3.init(base.x + 0.8, 2.7, base.y), Vec3.init(3.5, 1.4, 23.0), seat_c);
        mb.addBox(Vec3.init(base.x - 0.5, 5.6, base.y), Vec3.init(6.6, 0.45, 25.0), roof_c);
    }

    // 7. Distant Stylized Low-Poly Mountain Range (360-degree horizon ring)
    const mtn_a = ColorRGB{ .r = 0.22, .g = 0.28, .b = 0.44 };
    const mtn_b = ColorRGB{ .r = 0.28, .g = 0.34, .b = 0.52 };
    const snow_c = ColorRGB{ .r = 0.86, .g = 0.90, .b = 0.96 };
    const peaks: usize = 20;
    for (0..peaks) |p| {
        const a = (@as(f32, @floatFromInt(p)) / @as(f32, @floatFromInt(peaks))) * math.TAU;
        const dist: f32 = 245.0 + @as(f32, @floatFromInt((p * 19) % 45));
        const mx = 45.0 + @cos(a) * dist;
        const mz = -10.0 + @sin(a) * dist;
        const h: f32 = 34.0 + @as(f32, @floatFromInt((p * 13) % 38));
        const rad: f32 = 34.0 + @as(f32, @floatFromInt((p * 11) % 20));
        const mc = if (p % 2 == 0) mtn_a else mtn_b;
        mb.addCylinderY(mx, -2.0, h * 0.78, mz, rad, rad * 0.26, 5, mc);
        mb.addCylinderY(mx, h * 0.78, h, mz, rad * 0.26, 0.2, 5, snow_c);
    }

    return mb.slice();
}

test "mesh builders fit cleanly in static budgets" {
    const tr = Track.init();
    var car_buf: [2048]Vertex = undefined;
    var wheel_buf: [512]Vertex = undefined;
    var smoke_buf: [128]Vertex = undefined;
    var track_buf: [32768]Vertex = undefined;

    const s15 = buildCarBodyMesh(.s15_vipera, &car_buf);
    const s13 = buildCarBodyMesh(.s13_kaze, &car_buf);
    const wh = buildWheelMesh(.{ .r = 0.9, .g = 0.9, .b = 0.9 }, &wheel_buf);
    const sm = buildSmokePuffMesh(&smoke_buf);
    const tm = buildTrackMesh(&tr, &track_buf);

    try std.testing.expect(s15.len > 150 and s15.len < car_buf.len);
    try std.testing.expect(s13.len > 150 and s13.len < car_buf.len);
    try std.testing.expect(wh.len > 60 and wh.len < wheel_buf.len);
    try std.testing.expect(sm.len == 36);
    try std.testing.expect(tm.len > 2000 and tm.len < track_buf.len);
}
