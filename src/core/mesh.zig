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

    /// Axis-aligned solid 3D box (outward normals, zero coplanar overlaps).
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

        self.addQuad(v001, v101, v111, v011, col); // +Z front
        self.addQuad(v100, v000, v010, v110, col); // -Z back
        self.addQuad(v011, v111, v110, v010, col); // +Y top
        self.addQuad(v000, v100, v101, v001, col); // -Y bottom
        self.addQuad(v101, v100, v110, v111, col); // +X left
        self.addQuad(v000, v001, v011, v010, col); // -X right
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

        self.addQuad(t01, t11, t10, t00, col_top);
        self.addQuad(b00, b10, b11, b01, .{ .r = 0.08, .g = 0.09, .b = 0.11 });
        self.addQuad(b11, b10, t10, t11, col_side);
        self.addQuad(b00, b01, t01, t00, col_side);

        if (cap_front) self.addQuad(b01, b11, t11, t01, col_side);
        if (cap_back) self.addQuad(b10, b00, t00, t10, col_side);
    }

    /// Low-poly cylinder/cone along Y axis.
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

    /// Solid 3D beam connecting two 2D points (a -> b) at height [y0, y1] with real thickness!
    /// Eliminates coplanar double-sided flicker on overhead gantries & arches.
    pub fn addBeamSpan(self: *MeshBuilder, a: Vec2, b: Vec2, y0: f32, y1: f32, half_thick: f32, col: ColorRGB) void {
        const dir = b.sub(a).norm();
        const perp = Vec2.init(-dir.y, dir.x).scale(half_thick);

        const a_f = a.add(perp);
        const a_b = a.sub(perp);
        const b_f = b.add(perp);
        const b_b = b.sub(perp);

        const af0 = Vec3.init(a_f.x, y0, a_f.y);
        const bf0 = Vec3.init(b_f.x, y0, b_f.y);
        const bf1 = Vec3.init(b_f.x, y1, b_f.y);
        const af1 = Vec3.init(a_f.x, y1, a_f.y);

        const ab0 = Vec3.init(a_b.x, y0, a_b.y);
        const bb0 = Vec3.init(b_b.x, y0, b_b.y);
        const bb1 = Vec3.init(b_b.x, y1, b_b.y);
        const ab1 = Vec3.init(a_b.x, y1, a_b.y);

        self.addQuad(af0, bf0, bf1, af1, col); // front face
        self.addQuad(bb0, ab0, ab1, bb1, col); // back face
        self.addQuad(af1, bf1, bb1, ab1, col); // top face
        self.addQuad(ab0, bb0, bf0, af0, col); // bottom face
    }
};

/// Build stylized FR-Legends-inspired low-poly car body mesh (ZERO coplanar Z-fighting!).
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
    const light_f = ColorRGB{ .r = 0.98, .g = 0.98, .b = 0.94 };
    const amber = ColorRGB{ .r = 0.98, .g = 0.62, .b = 0.12 };
    const tail_r = ColorRGB{ .r = 0.88, .g = 0.12, .b = 0.18 };

    if (!sp.is_boxy_chassis) {
        // ============================================================
        // KURODA S15 VIPERA — Sleek Widebody Late-90s JDM Drift Coupe
        // ============================================================
        // Lower aero chassis (strictly non-overlapping segments along Z)
        mb.addLoftZ(-2.16, 0.84, 0.18, 0.42, -1.65, 0.89, 0.17, 0.44, p2, p2, true, false);
        mb.addLoftZ(-1.65, 0.89, 0.17, 0.44, 1.58, 0.89, 0.17, 0.44, p1, p2, false, false);
        mb.addLoftZ(1.58, 0.89, 0.17, 0.44, 2.22, 0.82, 0.16, 0.39, p1, p1, false, true);

        // Upper sculpted beltline & sleek sloping nose
        mb.addLoftZ(-2.14, 0.82, 0.42, 0.80, -1.30, 0.87, 0.44, 0.84, p1, p1, true, false);
        mb.addLoftZ(-1.30, 0.87, 0.44, 0.84, 0.90, 0.87, 0.44, 0.82, p1, p1, false, false);
        mb.addLoftZ(0.90, 0.87, 0.44, 0.82, 1.85, 0.84, 0.42, 0.72, p1, p1, false, false);
        mb.addLoftZ(1.85, 0.84, 0.42, 0.72, 2.22, 0.78, 0.39, 0.56, p1, p1, false, true);

        // Widebody front & rear overfender flares + proud non-overlapping door trim
        for ([_]f32{ -1.0, 1.0 }) |sx| {
            mb.addBox(Vec3.init(sx * 0.90, 0.46, 1.24), Vec3.init(0.14, 0.32, 0.88), p1);
            mb.addBox(Vec3.init(sx * 0.92, 0.48, -1.26), Vec3.init(0.16, 0.36, 0.96), p2);
            // Red aero side-skirt lip (sits cleanly outside lower edge)
            mb.addBox(Vec3.init(sx * 0.93, 0.20, -0.02), Vec3.init(0.08, 0.08, 1.54), p2);
            // White drift number plate cleanly proud (+0.04m outside 0.87 body!)
            mb.addBox(Vec3.init(sx * 0.915, 0.63, 0.22), Vec3.init(0.04, 0.24, 0.44), acc);
            // Crimson rear racing accent cleanly proud
            mb.addBox(Vec3.init(sx * 0.915, 0.62, -0.45), Vec3.init(0.04, 0.18, 0.72), p2);
        }

        // Sleek Fastback Greenhouse / Cabin
        mb.addLoftZ(0.28, 0.67, 0.82, 1.24, 0.92, 0.76, 0.82, 0.84, glass, glass, false, false);
        mb.addLoftZ(-0.72, 0.66, 0.84, 1.25, 0.28, 0.67, 0.82, 1.24, p1, glass, false, false);
        mb.addLoftZ(-1.56, 0.74, 0.83, 0.86, -0.72, 0.66, 0.84, 1.25, glass, glass, false, false);

        // Roof crimson racing stripe (sits cleanly +0.035m proud above roof y=1.25)
        mb.addBox(Vec3.init(0.0, 1.275, -0.22), Vec3.init(0.52, 0.04, 0.92), p2);

        // Sloped hood vent & decal quad cleanly offset +0.035m above the sloped hood surface!
        // Hood slopes from (z=0.90, y=0.82) to (z=1.85, y=0.72) -> dy/dz = -0.1053
        {
            const hy = struct {
                fn at(z: f32) f32 {
                    return 0.82 + (z - 0.90) * (-0.1053) + 0.035;
                }
            }.at;
            mb.addQuad(
                Vec3.init(-0.24, hy(1.66), 1.66),
                Vec3.init(0.24, hy(1.66), 1.66),
                Vec3.init(0.24, hy(1.24), 1.24),
                Vec3.init(-0.24, hy(1.24), 1.24),
                acc,
            );
            mb.addQuad(
                Vec3.init(-0.22, hy(1.18), 1.18),
                Vec3.init(0.22, hy(1.18), 1.18),
                Vec3.init(0.22, hy(1.00), 1.00),
                Vec3.init(-0.22, hy(1.00), 1.00),
                carbon,
            );
        }

        // Front aero splitter + intercooler grille + aggressive swept headlights (cleanly proud!)
        mb.addBox(Vec3.init(0.0, 0.16, 2.28), Vec3.init(1.64, 0.07, 0.18), p2);
        mb.addBox(Vec3.init(0.0, 0.30, 2.25), Vec3.init(0.96, 0.18, 0.06), dark);
        mb.addBox(Vec3.init(0.0, 0.29, 2.295), Vec3.init(0.74, 0.13, 0.04), chrome);
        for ([_]f32{ -1.0, 1.0 }) |sx| {
            mb.addBox(Vec3.init(sx * 0.56, 0.54, 2.25), Vec3.init(0.36, 0.10, 0.08), light_f);
            mb.addBox(Vec3.init(sx * 0.78, 0.54, 2.16), Vec3.init(0.08, 0.09, 0.12), amber);
            mb.addBox(Vec3.init(sx * 0.86, 0.90, 0.48), Vec3.init(0.20, 0.10, 0.14), p1);
        }

        // Tall Low-Poly Carbon GT Drift Wing
        mb.addBox(Vec3.init(0.0, 1.12, -2.02), Vec3.init(1.68, 0.05, 0.30), carbon);
        for ([_]f32{ -1.0, 1.0 }) |sx| {
            mb.addBox(Vec3.init(sx * 0.48, 0.95, -1.96), Vec3.init(0.05, 0.32, 0.16), dark);
            mb.addBox(Vec3.init(sx * 0.86, 1.12, -2.02), Vec3.init(0.04, 0.20, 0.34), p2);
        }

        // Rear diffuser, twin exhaust cannons & swept taillights (cleanly proud at -2.20!)
        mb.addBox(Vec3.init(0.0, 0.22, -2.21), Vec3.init(1.26, 0.15, 0.08), dark);
        mb.addBox(Vec3.init(-0.46, 0.22, -2.28), Vec3.init(0.11, 0.11, 0.16), chrome);
        mb.addBox(Vec3.init(-0.30, 0.22, -2.28), Vec3.init(0.11, 0.11, 0.16), chrome);
        for ([_]f32{ -1.0, 1.0 }) |sx| {
            mb.addBox(Vec3.init(sx * 0.54, 0.65, -2.19), Vec3.init(0.42, 0.13, 0.06), tail_r);
        }
    } else {
        // ============================================================
        // KURODA S13 KAZE — Classic Boxy 90s Notchback JDM Drift Coupe
        // ============================================================
        // Lower two-tone cladding (Gunmetal Slate)
        mb.addLoftZ(-2.16, 0.84, 0.19, 0.48, -1.55, 0.86, 0.18, 0.49, p2, p2, true, false);
        mb.addLoftZ(-1.55, 0.86, 0.18, 0.49, 1.55, 0.86, 0.18, 0.48, p2, p2, false, false);
        mb.addLoftZ(1.55, 0.86, 0.18, 0.48, 2.20, 0.82, 0.18, 0.45, p2, p2, false, true);

        // Upper two-tone body (Seafoam Jade)
        mb.addLoftZ(-2.14, 0.82, 0.48, 0.83, -1.20, 0.84, 0.49, 0.85, p1, p1, true, false);
        mb.addLoftZ(-1.20, 0.84, 0.49, 0.85, 0.88, 0.84, 0.48, 0.84, p1, p1, false, false);
        mb.addLoftZ(0.88, 0.84, 0.48, 0.84, 2.18, 0.81, 0.45, 0.68, p1, p1, false, true);

        // Gold two-tone beltline pinstripe & flared fenders cleanly proud (ZERO coplanar overlap!)
        for ([_]f32{ -1.0, 1.0 }) |sx| {
            mb.addBox(Vec3.init(sx * 0.89, 0.49, 0.0), Vec3.init(0.04, 0.045, 3.80), acc);
            mb.addBox(Vec3.init(sx * 0.89, 0.44, 1.20), Vec3.init(0.11, 0.28, 0.82), p2);
            mb.addBox(Vec3.init(sx * 0.90, 0.45, -1.24), Vec3.init(0.12, 0.30, 0.86), p2);
        }

        // Classic Upright S13 Notchback Greenhouse
        mb.addLoftZ(0.32, 0.68, 0.84, 1.26, 0.86, 0.76, 0.84, 0.86, glass, glass, false, false);
        mb.addLoftZ(-0.84, 0.68, 0.85, 1.26, 0.32, 0.68, 0.84, 1.26, p1, glass, false, false);
        mb.addLoftZ(-1.26, 0.75, 0.85, 0.87, -0.84, 0.68, 0.85, 1.26, glass, glass, false, false);

        // Front brick headlights, recessed dark slatted grille, chin lip, intercooler
        mb.addBox(Vec3.init(0.0, 0.18, 2.25), Vec3.init(1.60, 0.08, 0.14), dark);
        mb.addBox(Vec3.init(0.0, 0.32, 2.24), Vec3.init(1.04, 0.16, 0.06), dark);
        mb.addBox(Vec3.init(0.0, 0.31, 2.28), Vec3.init(0.70, 0.11, 0.04), chrome);
        mb.addBox(Vec3.init(0.0, 0.58, 2.22), Vec3.init(0.50, 0.12, 0.06), dark);
        for ([_]f32{ -1.0, 1.0 }) |sx| {
            mb.addBox(Vec3.init(sx * 0.50, 0.58, 2.22), Vec3.init(0.34, 0.12, 0.06), light_f);
            mb.addBox(Vec3.init(sx * 0.75, 0.58, 2.18), Vec3.init(0.10, 0.11, 0.10), amber);
            mb.addBox(Vec3.init(sx * 0.84, 0.90, 0.42), Vec3.init(0.18, 0.10, 0.12), p1);
        }

        // Clean Low-Poly Ducktail Lip Spoiler
        mb.addBox(Vec3.init(0.0, 0.89, -2.04), Vec3.init(1.56, 0.11, 0.20), p1);
        mb.addBox(Vec3.init(0.0, 0.95, -2.14), Vec3.init(1.54, 0.06, 0.09), p2);

        // Classic S13 wide rear light bar & big angled street exhaust cannon
        mb.addBox(Vec3.init(0.0, 0.65, -2.18), Vec3.init(1.48, 0.16, 0.05), dark);
        for ([_]f32{ -1.0, 1.0 }) |sx| {
            mb.addBox(Vec3.init(sx * 0.50, 0.66, -2.215), Vec3.init(0.42, 0.11, 0.04), tail_r);
            mb.addBox(Vec3.init(sx * 0.68, 0.60, -2.215), Vec3.init(0.12, 0.05, 0.04), amber);
        }
        mb.addBox(Vec3.init(-0.50, 0.23, -2.28), Vec3.init(0.14, 0.14, 0.20), chrome);
    }

    return mb.slice();
}

/// Glowing brake-light overlay cleanly separated at z = -2.255 (ZERO overlap with taillights!).
pub fn buildBrakeLightMesh(out_buf: []Vertex) []const Vertex {
    var mb = MeshBuilder.init(out_buf);
    const glow = ColorRGB{ .r = 1.0, .g = 0.14, .b = 0.18 };
    for ([_]f32{ -1.0, 1.0 }) |sx| {
        mb.addBox(Vec3.init(sx * 0.52, 0.66, -2.255), Vec3.init(0.42, 0.12, 0.03), glow);
    }
    return mb.slice();
}

/// Deep-dish low-poly JDM drift wheel.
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

        const o0l = Vec3.init(hw, c0 * r_outer, s0 * r_outer);
        const o1l = Vec3.init(hw, c1 * r_outer, s1 * r_outer);
        const o0r = Vec3.init(-hw, c0 * r_outer, s0 * r_outer);
        const o1r = Vec3.init(-hw, c1 * r_outer, s1 * r_outer);
        mb.addQuad(o0l, o0r, o1r, o1l, tire_col);

        const i0l = Vec3.init(hw, c0 * r_rim, s0 * r_rim);
        const i1l = Vec3.init(hw, c1 * r_rim, s1 * r_rim);
        const i0r = Vec3.init(-hw, c0 * r_rim, s0 * r_rim);
        const i1r = Vec3.init(-hw, c1 * r_rim, s1 * r_rim);
        mb.addQuad(i0l, o0l, o1l, i1l, tire_col);
        mb.addQuad(o0r, i0r, i1r, o1r, tire_col);

        const d0l = Vec3.init(hw * 0.62, c0 * (r_rim * 0.88), s0 * (r_rim * 0.88));
        const d1l = Vec3.init(hw * 0.62, c1 * (r_rim * 0.88), s1 * (r_rim * 0.88));
        const d0r = Vec3.init(-hw * 0.62, c0 * (r_rim * 0.88), s0 * (r_rim * 0.88));
        const d1r = Vec3.init(-hw * 0.62, c1 * (r_rim * 0.88), s1 * (r_rim * 0.88));
        mb.addQuad(d0l, i0l, i1l, d1l, dish_col);
        mb.addQuad(i0r, d0r, d1r, i1r, dish_col);

        const face_col = if (i % 2 == 0) rim_color else hub_col;
        mb.addTri(Vec3.init(hw * 0.68, 0, 0), d0l, d1l, face_col);
        mb.addTri(Vec3.init(-hw * 0.68, 0, 0), d1r, d0r, face_col);
    }
    return mb.slice();
}

/// Chunky FR-Legends-style geometric low-poly tire smoke puff mesh.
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

/// Helper: add one contiguous side-by-side road strip between cross-section offsets `off_l` and `off_r`.
/// Because strips share exact edge vertices, there is ZERO coplanar overlap and ZERO Z-fighting!
inline fn addRoadStrip(
    mb: *MeshBuilder,
    p0: track_mod.TrackPoint,
    p1: track_mod.TrackPoint,
    off_l: f32,
    y_off_l: f32,
    off_r: f32,
    y_off_r: f32,
    col: ColorRGB,
) void {
    const l0 = p0.pos.add(p0.right.scale(off_l));
    const r0 = p0.pos.add(p0.right.scale(off_r));
    const r1 = p1.pos.add(p1.right.scale(off_r));
    const l1 = p1.pos.add(p1.right.scale(off_l));
    mb.addQuad(
        Vec3.init(l0.x, p0.y + y_off_l, l0.y),
        Vec3.init(r0.x, p0.y + y_off_r, r0.y),
        Vec3.init(r1.x, p1.y + y_off_r, r1.y),
        Vec3.init(l1.x, p1.y + y_off_l, l1.y),
        col,
    );
}

/// Build the entire 3D Mount Haruna Touge (image-1.jpeg) with ZERO overlapping road layers!
pub fn buildTrackMesh(track: *const Track, out_buf: []Vertex) []const Vertex {
    var mb = MeshBuilder.init(out_buf);

    // 1. Deep valley floor sitting cleanly 28m BELOW the lowest road point (never Z-fights!)
    const valley_a = ColorRGB{ .r = 0.11, .g = 0.24, .b = 0.17 };
    const valley_b = ColorRGB{ .r = 0.09, .g = 0.20, .b = 0.15 };
    const vn: usize = 6;
    const v_ext: f32 = 1200.0;
    const v_cell = (v_ext * 2.0) / @as(f32, @floatFromInt(vn));
    for (0..vn) |gx| {
        for (0..vn) |gz| {
            const x0 = -v_ext + @as(f32, @floatFromInt(gx)) * v_cell;
            const z0 = -v_ext + @as(f32, @floatFromInt(gz)) * v_cell;
            const col = if ((gx + gz) % 2 == 0) valley_a else valley_b;
            mb.addQuad(
                Vec3.init(x0, -28.0, z0),
                Vec3.init(x0, -28.0, z0 + v_cell),
                Vec3.init(x0 + v_cell, -28.0, z0 + v_cell),
                Vec3.init(x0 + v_cell, -28.0, z0),
                col,
            );
        }
    }

    // Palette — authentic Japanese Gunma Route 33 / Mount Haruna dusk-touge vibe
    const asphalt_a = ColorRGB{ .r = 0.17, .g = 0.18, .b = 0.21 };
    const asphalt_b = ColorRGB{ .r = 0.155, .g = 0.165, .b = 0.195 };
    const center_yellow = ColorRGB{ .r = 0.94, .g = 0.68, .b = 0.12 };
    const line_white = ColorRGB{ .r = 0.88, .g = 0.90, .b = 0.94 };
    const gutter_conc = ColorRGB{ .r = 0.44, .g = 0.46, .b = 0.48 };
    const shoulder_c = ColorRGB{ .r = 0.26, .g = 0.28, .b = 0.26 };
    const cliff_rock = ColorRGB{ .r = 0.24, .g = 0.25, .b = 0.23 };
    const slope_moss = ColorRGB{ .r = 0.16, .g = 0.34, .b = 0.21 };
    const rail_white = ColorRGB{ .r = 0.86, .g = 0.89, .b = 0.92 };
    const rail_post = ColorRGB{ .r = 0.32, .g = 0.35, .b = 0.40 };
    const refl_amber = ColorRGB{ .r = 0.98, .g = 0.56, .b = 0.10 };
    const sign_yellow = ColorRGB{ .r = 0.96, .g = 0.78, .b = 0.12 };
    const sign_dark = ColorRGB{ .r = 0.12, .g = 0.13, .b = 0.16 };

    const rw = track_mod.ROAD_HALF_WIDTH; // 6.2
    const gw = rw + track_mod.GUTTER_WIDTH; // 7.05
    const ww = track_mod.WALL_HALF_WIDTH; // 8.4

    // 2. Contiguous side-by-side non-overlapping cross-section strips (ZERO Z-fighting!)
    for (0..track_mod.TRACK_SAMPLES - 1) |i| {
        const p0 = track.points[i];
        const p1 = track.points[i + 1];
        const a_col = if (i % 2 == 0) asphalt_a else asphalt_b;
        const c_col = if (i % 2 == 0) center_yellow else ColorRGB{ .r = 0.88, .g = 0.62, .b = 0.10 };

        // Left hillside cliff rising up from left shoulder (or embankment)
        addRoadStrip(&mb, p0, p1, -(ww + 9.0), 4.8, -ww, 0.05, if (i % 2 == 0) cliff_rock else slope_moss);
        // Left shoulder
        addRoadStrip(&mb, p0, p1, -ww, 0.05, -gw, 0.04, shoulder_c);
        // Left concrete drainage gutter (recessed Haruna gutter!)
        addRoadStrip(&mb, p0, p1, -gw, 0.04, -rw, -0.10, gutter_conc);
        // Left crisp white shoulder line (contiguous!)
        addRoadStrip(&mb, p0, p1, -rw, 0.0, -rw + 0.24, 0.0, line_white);
        // Left asphalt lane
        addRoadStrip(&mb, p0, p1, -rw + 0.24, 0.0, -0.15, 0.0, a_col);
        // Center Japanese Touge yellow divider (contiguous — zero overlap!)
        addRoadStrip(&mb, p0, p1, -0.15, 0.0, 0.15, 0.0, c_col);
        // Right asphalt lane
        addRoadStrip(&mb, p0, p1, 0.15, 0.0, rw - 0.24, 0.0, a_col);
        // Right crisp white shoulder line
        addRoadStrip(&mb, p0, p1, rw - 0.24, 0.0, rw, 0.0, line_white);
        // Right concrete drainage gutter
        addRoadStrip(&mb, p0, p1, rw, -0.10, gw, 0.04, gutter_conc);
        // Right shoulder
        addRoadStrip(&mb, p0, p1, gw, 0.04, ww, 0.05, shoulder_c);
        // Right mountainside drop-off slope toward valley
        addRoadStrip(&mb, p0, p1, ww, 0.05, ww + 11.0, -6.5, if (i % 2 == 0) slope_moss else cliff_rock);

        // Guardrails along BOTH sides (solid vertical ribbon + periodic posts)
        for ([_]f32{ -1.0, 1.0 }) |side| {
            const w0 = p0.pos.add(p0.right.scale(side * ww));
            const w1 = p1.pos.add(p1.right.scale(side * ww));
            const r_col = if (@abs(p0.curvature) > 0.055 and (i % 2 == 0)) refl_amber else rail_white;
            if (side > 0.0) {
                mb.addQuad(
                    Vec3.init(w0.x, p0.y + 0.34, w0.y),
                    Vec3.init(w0.x, p0.y + 0.88, w0.y),
                    Vec3.init(w1.x, p1.y + 0.88, w1.y),
                    Vec3.init(w1.x, p1.y + 0.34, w1.y),
                    r_col,
                );
            } else {
                mb.addQuad(
                    Vec3.init(w1.x, p1.y + 0.34, w1.y),
                    Vec3.init(w1.x, p1.y + 0.88, w1.y),
                    Vec3.init(w0.x, p0.y + 0.88, w0.y),
                    Vec3.init(w0.x, p0.y + 0.34, w0.y),
                    r_col,
                );
            }

            if (i % 5 == 0) {
                const post = p0.pos.add(p0.right.scale(side * (ww + 0.25)));
                mb.addBox(Vec3.init(post.x, p0.y + 0.45, post.y), Vec3.init(0.22, 0.90, 0.22), rail_post);
            }
        }

        // Hairpin Yellow/Black Chevron Warning Signs on outside of tight bends!
        if (@abs(p0.curvature) > 0.058 and (i % 3 == 0)) {
            const outside_side: f32 = if (p0.curvature > 0.0) -1.0 else 1.0;
            const sp = p0.pos.add(p0.right.scale(outside_side * (ww + 0.85)));
            mb.addBox(Vec3.init(sp.x, p0.y + 1.0, sp.y), Vec3.init(0.16, 2.0, 0.16), rail_post);
            mb.addBox(Vec3.init(sp.x, p0.y + 1.95, sp.y), Vec3.init(0.85, 0.72, 0.18), if ((i / 3) % 2 == 0) sign_yellow else sign_dark);
        }

        // Glowing Touge Streetlamps spaced along the mountain pass!
        if (i % 24 == 8) {
            const lamp_side: f32 = if ((i / 24) % 2 == 0) 1.0 else -1.0;
            const lp = p0.pos.add(p0.right.scale(lamp_side * (ww + 0.9)));
            const arm = p0.pos.add(p0.right.scale(lamp_side * (rw - 0.5)));
            mb.addBox(Vec3.init(lp.x, p0.y + 3.2, lp.y), Vec3.init(0.26, 6.4, 0.26), rail_post);
            mb.addBeamSpan(lp, arm, p0.y + 6.1, p0.y + 6.32, 0.12, rail_post);
            mb.addBox(Vec3.init(arm.x, p0.y + 5.95, arm.y), Vec3.init(0.75, 0.24, 0.45), .{ .r = 1.0, .g = 0.86, .b = 0.55 });
        }
    }

    // 3. Iconic Mount Haruna Downhill Start Water Tower & Start Gantry (bottom-left summit plaza!)
    {
        const gp = track.points[6];
        const tower_pos = gp.pos.add(gp.right.scale(-(ww + 7.5)));
        const steel = ColorRGB{ .r = 0.62, .g = 0.67, .b = 0.74 };
        const tank_col = ColorRGB{ .r = 0.76, .g = 0.80, .b = 0.86 };
        const red_band = ColorRGB{ .r = 0.90, .g = 0.18, .b = 0.26 };

        // 4 Water tower support legs + elevated cylindrical tank
        for ([_]Vec2{ Vec2.init(-1.6, -1.6), Vec2.init(1.6, -1.6), Vec2.init(1.6, 1.6), Vec2.init(-1.6, 1.6) }) |off| {
            mb.addBox(Vec3.init(tower_pos.x + off.x, gp.y + 5.0, tower_pos.y + off.y), Vec3.init(0.45, 10.0, 0.45), steel);
        }
        mb.addCylinderY(tower_pos.x, gp.y + 9.6, gp.y + 13.8, tower_pos.y, 3.0, 3.0, 8, tank_col);
        mb.addCylinderY(tower_pos.x, gp.y + 13.8, gp.y + 15.2, tower_pos.y, 3.1, 0.3, 8, red_band);

        // Start Gantry (solid 3D beams — ZERO coplanar flicker!)
        addGantry(&mb, gp, ww, .{ .r = 0.10, .g = 0.84, .b = 0.96 }, .{ .r = 0.95, .g = 0.16, .b = 0.34 });
    }

    // 4. Three Red/White Checkpoint Arches (matching チェックポイント 1, 2, 3 on image-1.jpeg!)
    for (track.checkpoints) |cp_idx| {
        const cp = track.points[cp_idx];
        addGantry(&mb, cp, ww, .{ .r = 0.95, .g = 0.18, .b = 0.24 }, .{ .r = 0.96, .g = 0.96, .b = 0.98 });
    }

    // 5. Finish / Uphill Start Gantry (top-right on image-1.jpeg!)
    {
        const fp = track.points[track_mod.TRACK_SAMPLES - 14];
        addGantry(&mb, fp, ww, .{ .r = 0.96, .g = 0.78, .b = 0.12 }, .{ .r = 0.10, .g = 0.86, .b = 0.96 });
    }

    // 6. 8 Drift Clipping Zone Trackside Totems (elevated beside the road — zero road overlap!)
    const clip_cyan = ColorRGB{ .r = 0.08, .g = 0.92, .b = 0.98 };
    const clip_pink = ColorRGB{ .r = 0.96, .g = 0.18, .b = 0.42 };
    for (0..track.clip_zones.len) |ci| {
        const cz = track.clip_zones[ci];
        const pt = track.points[cz.sample_idx];
        const totem = pt.pos.add(pt.right.scale(cz.side * (ww + 0.35)));
        mb.addCylinderY(totem.x, pt.y + 0.05, pt.y + 2.1, totem.y, 0.42, 0.14, 6, clip_pink);
        mb.addCylinderY(totem.x, pt.y + 2.1, pt.y + 2.65, totem.y, 0.32, 0.32, 6, clip_cyan);
    }

    // 7. Dense Japanese Mountain Forest (Cedar Pines, Autumn Maples & Sakura Trees!)
    const trunk_c = ColorRGB{ .r = 0.30, .g = 0.20, .b = 0.15 };
    const pine_a = ColorRGB{ .r = 0.10, .g = 0.32, .b = 0.20 };
    const pine_b = ColorRGB{ .r = 0.14, .g = 0.40, .b = 0.24 };
    const maple_c = ColorRGB{ .r = 0.86, .g = 0.30, .b = 0.16 };
    const sakura_c = ColorRGB{ .r = 0.95, .g = 0.62, .b = 0.76 };

    var ti: usize = 4;
    while (ti < track_mod.TRACK_SAMPLES - 4) : (ti += 4) {
        const pt = track.points[ti];
        const side: f32 = if ((ti / 4) % 2 == 0) -1.0 else 1.0;
        const dist_out: f32 = ww + 3.2 + @as(f32, @floatFromInt((ti * 7) % 7));
        const cand = pt.pos.add(pt.right.scale(side * dist_out));

        // Ensure tree never encroaches on another nearby hairpin road segment
        const tq = track.query(cand.x, cand.y);
        if (@abs(tq.lateral_offset) < ww + 2.2) continue;

        // Place base cleanly on local hillside height
        const base_y = pt.y + (if (side < 0.0) @as(f32, 1.8) else @as(f32, -2.0));
        const kind = (ti / 4) % 7;
        if (kind == 0) {
            // Autumn Japanese Maple
            mb.addCylinderY(cand.x, base_y, base_y + 2.8, cand.y, 0.34, 0.22, 5, trunk_c);
            mb.addCylinderY(cand.x, base_y + 2.4, base_y + 5.6, cand.y, 2.3, 0.4, 5, maple_c);
        } else if (kind == 3) {
            // Mountain Sakura Blossom
            mb.addCylinderY(cand.x, base_y, base_y + 2.8, cand.y, 0.34, 0.22, 5, trunk_c);
            mb.addCylinderY(cand.x, base_y + 2.4, base_y + 5.4, cand.y, 2.2, 0.6, 5, sakura_c);
        } else {
            // Tall Gunma Mountain Cedar Pine
            mb.addCylinderY(cand.x, base_y, base_y + 2.2, cand.y, 0.30, 0.20, 5, trunk_c);
            mb.addCylinderY(cand.x, base_y + 1.8, base_y + 6.4, cand.y, 2.2, 0.15, 5, pine_a);
            mb.addCylinderY(cand.x, base_y + 4.4, base_y + 8.8, cand.y, 1.5, 0.10, 5, pine_b);
        }
    }

    // 8. Distant Volcanic Peaks (Haruna-Fuji & Gunma Mountain Range Ring!)
    const mtn_a = ColorRGB{ .r = 0.18, .g = 0.24, .b = 0.38 };
    const mtn_b = ColorRGB{ .r = 0.23, .g = 0.29, .b = 0.44 };
    const snow_c = ColorRGB{ .r = 0.84, .g = 0.88, .b = 0.95 };
    const peaks: usize = 18;
    for (0..peaks) |p| {
        const a = (@as(f32, @floatFromInt(p)) / @as(f32, @floatFromInt(peaks))) * math.TAU;
        const dist: f32 = 760.0 + @as(f32, @floatFromInt((p * 37) % 140));
        const mx = @cos(a) * dist;
        const mz = @sin(a) * dist;
        const h: f32 = 120.0 + @as(f32, @floatFromInt((p * 23) % 90));
        const rad: f32 = 110.0 + @as(f32, @floatFromInt((p * 17) % 60));
        const mc = if (p % 2 == 0) mtn_a else mtn_b;
        mb.addCylinderY(mx, -30.0, h * 0.78, mz, rad, rad * 0.25, 5, mc);
        mb.addCylinderY(mx, h * 0.78, h, mz, rad * 0.25, 1.0, 5, snow_c);
    }

    return mb.slice();
}

fn addGantry(mb: *MeshBuilder, pt: track_mod.TrackPoint, ww: f32, trim_bot: ColorRGB, trim_top: ColorRGB) void {
    const gl_p = pt.pos.add(pt.right.scale(-(ww + 0.5)));
    const gr_p = pt.pos.add(pt.right.scale(ww + 0.5));
    const pillar_c = ColorRGB{ .r = 0.14, .g = 0.16, .b = 0.22 };

    mb.addBox(Vec3.init(gl_p.x, pt.y + 3.6, gl_p.y), Vec3.init(0.95, 7.2, 0.95), pillar_c);
    mb.addBox(Vec3.init(gr_p.x, pt.y + 3.6, gr_p.y), Vec3.init(0.95, 7.2, 0.95), pillar_c);

    // Solid 3D overhead beams (nonzero thickness -> ZERO Z-fighting!)
    mb.addBeamSpan(gl_p, gr_p, pt.y + 6.1, pt.y + 7.4, 0.42, pillar_c);
    mb.addBeamSpan(gl_p, gr_p, pt.y + 5.8, pt.y + 6.1, 0.48, trim_bot);
    mb.addBeamSpan(gl_p, gr_p, pt.y + 7.4, pt.y + 7.75, 0.48, trim_top);
}

test "Mount Haruna mesh builders fit cleanly in static budgets" {
    const tr = Track.init();
    var car_buf: [2048]Vertex = undefined;
    var wheel_buf: [512]Vertex = undefined;
    var smoke_buf: [128]Vertex = undefined;
    var track_buf: [98304]Vertex = undefined;

    const s15 = buildCarBodyMesh(.s15_vipera, &car_buf);
    const s13 = buildCarBodyMesh(.s13_kaze, &car_buf);
    const wh = buildWheelMesh(.{ .r = 0.9, .g = 0.9, .b = 0.9 }, &wheel_buf);
    const sm = buildSmokePuffMesh(&smoke_buf);
    const tm = buildTrackMesh(&tr, &track_buf);

    try std.testing.expect(s15.len > 150 and s15.len < car_buf.len);
    try std.testing.expect(s13.len > 150 and s13.len < car_buf.len);
    try std.testing.expect(wh.len > 60 and wh.len < wheel_buf.len);
    try std.testing.expect(sm.len == 36);
    try std.testing.expect(tm.len > 15000 and tm.len < track_buf.len);
}
