const std = @import("std");
const math = @import("math.zig");
const cars = @import("cars.zig");
const track_mod = @import("track.zig");

const Vec3 = math.Vec3;
const Vec2 = math.Vec2;
const ColorRGB = cars.ColorRGB;
const Track = track_mod.Track;

/// Stylized 3D vertex with explicit normal (supports both crisp panel creases & smooth curved shading).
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

/// Cross-section station for smoothly sculpted curved car bodywork along Z.
const BodyStation = struct {
    z: f32,
    w_bot: f32, // lower rocker half-width
    w_mid: f32, // widest door/fender bulge half-width
    w_top: f32, // upper beltline shoulder half-width
    y_bot: f32, // bottom edge
    y_mid: f32, // widest side bulge height
    y_edge: f32, // shoulder edge height
    y_crown: f32, // gentle center crown height (hood/trunk/deck)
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

    /// Smooth-shaded triangle with explicit per-vertex normals.
    pub fn addTriN(self: *MeshBuilder, a: Vec3, na: Vec3, b: Vec3, nb: Vec3, c: Vec3, nc: Vec3, col: ColorRGB) void {
        if (self.len + 3 > self.buf.len) return;
        self.buf[self.len + 0] = .{ .px = a.x, .py = a.y, .pz = a.z, .nx = na.x, .ny = na.y, .nz = na.z, .r = col.r, .g = col.g, .b = col.b };
        self.buf[self.len + 1] = .{ .px = b.x, .py = b.y, .pz = b.z, .nx = nb.x, .ny = nb.y, .nz = nb.z, .r = col.r, .g = col.g, .b = col.b };
        self.buf[self.len + 2] = .{ .px = c.x, .py = c.y, .pz = c.z, .nx = nc.x, .ny = nc.y, .nz = nc.z, .r = col.r, .g = col.g, .b = col.b };
        self.len += 3;
    }

    pub fn addQuad(self: *MeshBuilder, a: Vec3, b: Vec3, c: Vec3, d: Vec3, col: ColorRGB) void {
        self.addTri(a, b, c, col);
        self.addTri(a, c, d, col);
    }

    pub fn addQuadN(self: *MeshBuilder, a: Vec3, na: Vec3, b: Vec3, nb: Vec3, c: Vec3, nc: Vec3, d: Vec3, nd: Vec3, col: ColorRGB) void {
        self.addTriN(a, na, b, nb, c, nc, col);
        self.addTriN(a, na, c, nc, d, nd, col);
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

    /// Tapered loft between two rectangular cross-sections along Z (z0 -> z1) with optional curved crown.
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

    /// Smooth-sculpted multi-profile car hull loft between two stations along Z!
    /// Cross-section has 9 smooth profile vertices (lower rocker -> mid fender bulge -> beveled shoulder -> crowned deck)
    /// giving authentic smooth curved JDM bodywork instead of blocky boxes.
    fn addSculptedHull(
        self: *MeshBuilder,
        s0: BodyStation,
        s1: BodyStation,
        col_lower: ColorRGB,
        col_upper: ColorRGB,
        col_top: ColorRGB,
        cap_back: bool,
        cap_front: bool,
    ) void {
        const profile = struct {
            fn pts(s: BodyStation) [9]Vec3 {
                const w_sh = math.lerp(s.w_top, s.w_mid, 0.25);
                const y_sh = math.lerp(s.y_edge, s.y_mid, 0.22);
                const w_cr = s.w_top * 0.54;
                const y_cr = math.lerp(s.y_edge, s.y_crown, 0.72);
                return .{
                    Vec3.init(-s.w_bot, s.y_bot, s.z),   // 0: right bottom
                    Vec3.init(-s.w_mid, s.y_mid, s.z),   // 1: right mid bulge
                    Vec3.init(-w_sh, y_sh, s.z),         // 2: right shoulder curve
                    Vec3.init(-w_cr, y_cr, s.z),         // 3: right deck slope
                    Vec3.init(0.0, s.y_crown, s.z),      // 4: center crown
                    Vec3.init(w_cr, y_cr, s.z),          // 5: left deck slope
                    Vec3.init(w_sh, y_sh, s.z),          // 6: left shoulder curve
                    Vec3.init(s.w_mid, s.y_mid, s.z),    // 7: left mid bulge
                    Vec3.init(s.w_bot, s.y_bot, s.z),    // 8: left bottom
                };
            }
            fn normals(s: BodyStation, slope_z: f32) [9]Vec3 {
                _ = s;
                return .{
                    Vec3.init(-0.92, -0.39, 0.0).norm(),
                    Vec3.init(-0.98, 0.16, 0.0).norm(),
                    Vec3.init(-0.62, 0.78, slope_z * 0.35).norm(),
                    Vec3.init(-0.18, 0.98, slope_z).norm(),
                    Vec3.init(0.0, 1.0, slope_z).norm(),
                    Vec3.init(0.18, 0.98, slope_z).norm(),
                    Vec3.init(0.62, 0.78, slope_z * 0.35).norm(),
                    Vec3.init(0.98, 0.16, 0.0).norm(),
                    Vec3.init(0.92, -0.39, 0.0).norm(),
                };
            }
        };

        const dz = @max(@abs(s1.z - s0.z), 0.05);
        const slope_z = -(s1.y_crown - s0.y_crown) / dz;
        const p0 = profile.pts(s0);
        const p1 = profile.pts(s1);
        const n0 = profile.normals(s0, slope_z);
        const n1 = profile.normals(s1, slope_z);

        // Connect adjacent profile segments with smooth normals!
        for (0..8) |k| {
            const col = switch (k) {
                0, 7 => col_lower,
                1, 6 => col_upper,
                else => col_top,
            };
            self.addQuadN(p0[k], n0[k], p1[k], n1[k], p1[k + 1], n1[k + 1], p0[k + 1], n0[k + 1], col);
        }

        // Flat dark underbody pan
        self.addQuad(p0[0], p0[8], p1[8], p1[0], .{ .r = 0.07, .g = 0.08, .b = 0.10 });

        // Clean fan caps on rear / front bumpers
        if (cap_back) {
            const c = Vec3.init(0.0, (s0.y_bot + s0.y_edge) * 0.5, s0.z);
            for (0..8) |k| {
                const col = if (k == 0 or k == 7) col_lower else col_upper;
                self.addTri(c, p0[k + 1], p0[k], col);
            }
            self.addTri(c, p0[0], p0[8], col_lower);
        }
        if (cap_front) {
            const c = Vec3.init(0.0, (s1.y_bot + s1.y_edge) * 0.5, s1.z);
            for (0..8) |k| {
                const col = if (k == 0 or k == 7) col_lower else col_upper;
                self.addTri(c, p1[k], p1[k + 1], col);
            }
            self.addTri(c, p1[8], p1[0], col_lower);
        }
    }

    /// Curved 7-segment widebody JDM overfender arch hugging a wheel well!
    fn addCurvedArchFlare(
        self: *MeshBuilder,
        side: f32,
        x_inner: f32,
        x_outer: f32,
        cy: f32,
        cz: f32,
        r_inner: f32,
        r_outer: f32,
        col: ColorRGB,
    ) void {
        const segs: usize = 7;
        const fsegs: f32 = @floatFromInt(segs);
        for (0..segs) |i| {
            const a0 = -0.14 + (@as(f32, @floatFromInt(i)) / fsegs) * (math.PI + 0.28);
            const a1 = -0.14 + (@as(f32, @floatFromInt(i + 1)) / fsegs) * (math.PI + 0.28);
            const c0 = @cos(a0);
            const s0 = @sin(a0);
            const c1 = @cos(a1);
            const s1 = @sin(a1);

            // Inner lip (sits near body) -> outer lip (flared outward)
            const in0 = Vec3.init(side * x_inner, cy + s0 * r_outer, cz + c0 * r_outer);
            const in1 = Vec3.init(side * x_inner, cy + s1 * r_outer, cz + c1 * r_outer);
            const out0 = Vec3.init(side * x_outer, cy + s0 * r_inner, cz + c0 * r_inner);
            const out1 = Vec3.init(side * x_outer, cy + s1 * r_inner, cz + c1 * r_inner);
            const lip0 = Vec3.init(side * (x_inner + 0.02), cy + s0 * (r_inner - 0.02), cz + c0 * (r_inner - 0.02));
            const lip1 = Vec3.init(side * (x_inner + 0.02), cy + s1 * (r_inner - 0.02), cz + c1 * (r_inner - 0.02));

            const n_top0 = Vec3.init(side * 0.72, s0 * 0.69, c0 * 0.69).norm();
            const n_top1 = Vec3.init(side * 0.72, s1 * 0.69, c1 * 0.69).norm();
            const n_out0 = Vec3.init(side * 0.96, s0 * 0.25, c0 * 0.25).norm();
            const n_out1 = Vec3.init(side * 0.96, s1 * 0.25, c1 * 0.25).norm();

            if (side > 0.0) {
                self.addQuadN(in0, n_top0, out0, n_out0, out1, n_out1, in1, n_top1, col);
                self.addQuad(out0, lip0, lip1, out1, .{ .r = 0.09, .g = 0.10, .b = 0.12 });
            } else {
                self.addQuadN(in1, n_top1, out1, n_out1, out0, n_out0, in0, n_top0, col);
                self.addQuad(out1, lip1, lip0, out0, .{ .r = 0.09, .g = 0.10, .b = 0.12 });
            }
        }
    }

    /// Smooth-shaded cylinder/cone along Y axis (trees, water tower, mountains, totems).
    pub fn addCylinderY(self: *MeshBuilder, cx: f32, cy0: f32, cy1: f32, cz: f32, r0: f32, r1: f32, segs: usize, col: ColorRGB) void {
        const fsegs: f32 = @floatFromInt(segs);
        const dy = @max(cy1 - cy0, 0.01);
        const slope_y = (r0 - r1) / dy;
        for (0..segs) |i| {
            const a0 = (@as(f32, @floatFromInt(i)) / fsegs) * math.TAU;
            const a1 = (@as(f32, @floatFromInt(i + 1)) / fsegs) * math.TAU;
            const c0 = @cos(a0);
            const s0 = @sin(a0);
            const c1 = @cos(a1);
            const s1 = @sin(a1);

            const n0 = Vec3.init(c0, slope_y, s0).norm();
            const n1 = Vec3.init(c1, slope_y, s1).norm();

            const p00 = Vec3.init(cx + c0 * r0, cy0, cz + s0 * r0);
            const p10 = Vec3.init(cx + c1 * r0, cy0, cz + s1 * r0);
            const p11 = Vec3.init(cx + c1 * r1, cy1, cz + s1 * r1);
            const p01 = Vec3.init(cx + c0 * r1, cy1, cz + s0 * r1);

            self.addQuadN(p00, n0, p01, n0, p11, n1, p10, n1, col);
            if (r1 > 0.001) {
                const up = Vec3.init(0, 1, 0);
                self.addTriN(Vec3.init(cx, cy1, cz), up, p01, up, p11, up, col);
            }
        }
    }

    /// Smooth tubular cylinder along Z axis (for round JDM exhaust cannons!).
    pub fn addCylinderZ(self: *MeshBuilder, cx: f32, cy: f32, z0: f32, z1: f32, r: f32, segs: usize, col_outer: ColorRGB, col_inner: ColorRGB) void {
        const fsegs: f32 = @floatFromInt(segs);
        for (0..segs) |i| {
            const a0 = (@as(f32, @floatFromInt(i)) / fsegs) * math.TAU;
            const a1 = (@as(f32, @floatFromInt(i + 1)) / fsegs) * math.TAU;
            const c0 = @cos(a0);
            const s0 = @sin(a0);
            const c1 = @cos(a1);
            const s1 = @sin(a1);
            const n0 = Vec3.init(c0, s0, 0);
            const n1 = Vec3.init(c1, s1, 0);

            const p00 = Vec3.init(cx + c0 * r, cy + s0 * r, z0);
            const p10 = Vec3.init(cx + c1 * r, cy + s1 * r, z0);
            const p11 = Vec3.init(cx + c1 * r, cy + s1 * r, z1);
            const p01 = Vec3.init(cx + c0 * r, cy + s0 * r, z1);

            self.addQuadN(p00, n0, p10, n1, p11, n1, p01, n0, col_outer);
            self.addTri(Vec3.init(cx, cy, z0), p10, p00, col_inner);
        }
    }

    /// Smooth multi-ring dome/canopy sphere for lush trees & smooth smoke puffs!
    pub fn addSmoothDome(self: *MeshBuilder, cx: f32, cy: f32, cz: f32, rx: f32, ry: f32, rz: f32, segs: usize, col_top: ColorRGB, col_bot: ColorRGB) void {
        const rings = [_]struct { phi: f32, col: ColorRGB }{
            .{ .phi = -math.PI * 0.48, .col = col_bot },
            .{ .phi = -math.PI * 0.16, .col = col_bot },
            .{ .phi = math.PI * 0.16, .col = col_top },
            .{ .phi = math.PI * 0.48, .col = col_top },
        };
        const fsegs: f32 = @floatFromInt(segs);
        for (0..rings.len - 1) |r| {
            const phi0 = rings[r].phi;
            const phi1 = rings[r + 1].phi;
            const cp0 = @cos(phi0);
            const sp0 = @sin(phi0);
            const cp1 = @cos(phi1);
            const sp1 = @sin(phi1);
            const col = if (r == 0) col_bot else col_top;
            for (0..segs) |i| {
                const a0 = (@as(f32, @floatFromInt(i)) / fsegs) * math.TAU;
                const a1 = (@as(f32, @floatFromInt(i + 1)) / fsegs) * math.TAU;
                const c0 = @cos(a0);
                const s0 = @sin(a0);
                const c1 = @cos(a1);
                const s1 = @sin(a1);

                const n00 = Vec3.init(cp0 * c0, sp0, cp0 * s0).norm();
                const n10 = Vec3.init(cp0 * c1, sp0, cp0 * s1).norm();
                const n11 = Vec3.init(cp1 * c1, sp1, cp1 * s1).norm();
                const n01 = Vec3.init(cp1 * c0, sp1, cp1 * s0).norm();

                const v00 = Vec3.init(cx + n00.x * rx, cy + n00.y * ry, cz + n00.z * rz);
                const v10 = Vec3.init(cx + n10.x * rx, cy + n10.y * ry, cz + n10.z * rz);
                const v11 = Vec3.init(cx + n11.x * rx, cy + n11.y * ry, cz + n11.z * rz);
                const v01 = Vec3.init(cx + n01.x * rx, cy + n01.y * ry, cz + n01.z * rz);

                self.addQuadN(v00, n00, v01, n01, v11, n11, v10, n10, col);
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

        self.addQuad(af0, bf0, bf1, af1, col);
        self.addQuad(bb0, ab0, ab1, bb1, col);
        self.addQuad(af1, bf1, bb1, ab1, col);
        self.addQuad(ab0, bb0, bf0, af0, col);
    }
};

/// Build smoother, higher-detail FR-Legends-inspired sculpted car body mesh (ZERO coplanar Z-fighting!).
pub fn buildCarBodyMesh(car_id: cars.CarId, out_buf: []Vertex) []const Vertex {
    var mb = MeshBuilder.init(out_buf);
    const sp = cars.getCar(car_id);

    const p1 = sp.body_primary;
    const p2 = sp.body_secondary;
    const acc = sp.accent_color;
    const dark = ColorRGB{ .r = 0.10, .g = 0.11, .b = 0.14 };
    const carbon = ColorRGB{ .r = 0.15, .g = 0.16, .b = 0.20 };
    const glass = ColorRGB{ .r = 0.09, .g = 0.15, .b = 0.25 };
    const chrome = ColorRGB{ .r = 0.82, .g = 0.86, .b = 0.91 };
    const light_f = ColorRGB{ .r = 0.98, .g = 0.99, .b = 0.95 };
    const amber = ColorRGB{ .r = 0.98, .g = 0.62, .b = 0.12 };
    const tail_r = ColorRGB{ .r = 0.90, .g = 0.12, .b = 0.18 };

    if (!sp.is_boxy_chassis) {
        // ============================================================
        // KURODA S15 VIPERA — Smoothly Sculpted Widebody Late-90s JDM Coupe
        // ============================================================
        const stations = [_]BodyStation{
            // Rear bumper -> rear quarter -> waist -> front fender -> sculpted aero nose
            .{ .z = -2.18, .w_bot = 0.78, .w_mid = 0.85, .w_top = 0.78, .y_bot = 0.19, .y_mid = 0.46, .y_edge = 0.78, .y_crown = 0.81 },
            .{ .z = -1.78, .w_bot = 0.85, .w_mid = 0.91, .w_top = 0.83, .y_bot = 0.18, .y_mid = 0.47, .y_edge = 0.82, .y_crown = 0.85 },
            .{ .z = -1.18, .w_bot = 0.87, .w_mid = 0.92, .w_top = 0.84, .y_bot = 0.17, .y_mid = 0.48, .y_edge = 0.84, .y_crown = 0.87 },
            .{ .z = -0.35, .w_bot = 0.86, .w_mid = 0.89, .w_top = 0.83, .y_bot = 0.17, .y_mid = 0.46, .y_edge = 0.82, .y_crown = 0.84 },
            .{ .z = 0.78, .w_bot = 0.86, .w_mid = 0.90, .w_top = 0.83, .y_bot = 0.17, .y_mid = 0.46, .y_edge = 0.81, .y_crown = 0.84 },
            .{ .z = 1.48, .w_bot = 0.85, .w_mid = 0.90, .w_top = 0.81, .y_bot = 0.17, .y_mid = 0.44, .y_edge = 0.75, .y_crown = 0.78 },
            .{ .z = 1.98, .w_bot = 0.80, .w_mid = 0.85, .w_top = 0.75, .y_bot = 0.16, .y_mid = 0.40, .y_edge = 0.64, .y_crown = 0.67 },
            .{ .z = 2.24, .w_bot = 0.72, .w_mid = 0.77, .w_top = 0.68, .y_bot = 0.16, .y_mid = 0.36, .y_edge = 0.52, .y_crown = 0.55 },
        };
        for (0..stations.len - 1) |i| {
            const lower_col = if (i <= 4) p2 else p1;
            mb.addSculptedHull(
                stations[i],
                stations[i + 1],
                lower_col,
                p1,
                p1,
                i == 0,
                i == stations.len - 2,
            );
        }

        // Smooth curved 7-segment widebody overfender arches + side skirts + racing decals!
        for ([_]f32{ -1.0, 1.0 }) |sx| {
            mb.addCurvedArchFlare(sx, 0.86, 0.98, 0.34, 1.24, 0.36, 0.45, p1);
            mb.addCurvedArchFlare(sx, 0.87, 1.00, 0.35, -1.26, 0.37, 0.47, p2);
            // Sculpted aero side-skirt lip cleanly proud along rocker
            mb.addBox(Vec3.init(sx * 0.92, 0.19, -0.02), Vec3.init(0.08, 0.07, 1.62), p2);
            // Clean proud white number plate & crimson livery ribbon
            mb.addBox(Vec3.init(sx * 0.925, 0.60, 0.22), Vec3.init(0.03, 0.22, 0.44), acc);
            mb.addBox(Vec3.init(sx * 0.925, 0.59, -0.46), Vec3.init(0.03, 0.16, 0.68), p2);
        }

        // Smoothly contoured Fastback Greenhouse (crowned roof + sleek windshield & rear glass!)
        const cabin = [_]BodyStation{
            .{ .z = -1.62, .w_bot = 0.75, .w_mid = 0.74, .w_top = 0.70, .y_bot = 0.82, .y_mid = 0.85, .y_edge = 0.87, .y_crown = 0.89 },
            .{ .z = -0.80, .w_bot = 0.76, .w_mid = 0.70, .w_top = 0.60, .y_bot = 0.83, .y_mid = 1.04, .y_edge = 1.23, .y_crown = 1.28 },
            .{ .z = 0.24, .w_bot = 0.76, .w_mid = 0.70, .w_top = 0.60, .y_bot = 0.82, .y_mid = 1.03, .y_edge = 1.22, .y_crown = 1.27 },
            .{ .z = 0.96, .w_bot = 0.76, .w_mid = 0.74, .w_top = 0.69, .y_bot = 0.80, .y_mid = 0.83, .y_edge = 0.85, .y_crown = 0.87 },
        };
        mb.addSculptedHull(cabin[0], cabin[1], glass, glass, glass, false, false);
        mb.addSculptedHull(cabin[1], cabin[2], glass, glass, p1, false, false);
        mb.addSculptedHull(cabin[2], cabin[3], glass, glass, glass, false, false);

        // Roof racing stripe cleanly proud above crown (y_crown = 1.28)
        mb.addBox(Vec3.init(0.0, 1.30, -0.28), Vec3.init(0.46, 0.035, 0.90), p2);

        // Sculpted Hood Vent & Accent cleanly offset above sloped hood crown!
        {
            const hy = struct {
                fn at(z: f32) f32 {
                    // Interpolates smoothly along crown from z=0.78 (0.84) -> z=1.98 (0.67)
                    return 0.84 + (z - 0.78) * (-0.1417) + 0.032;
                }
            }.at;
            mb.addQuad(
                Vec3.init(-0.24, hy(1.68), 1.68),
                Vec3.init(0.24, hy(1.68), 1.68),
                Vec3.init(0.24, hy(1.28), 1.28),
                Vec3.init(-0.24, hy(1.28), 1.28),
                acc,
            );
            mb.addQuad(
                Vec3.init(-0.22, hy(1.20), 1.20),
                Vec3.init(0.22, hy(1.20), 1.20),
                Vec3.init(0.22, hy(1.00), 1.00),
                Vec3.init(-0.22, hy(1.00), 1.00),
                carbon,
            );
        }

        // Front aero splitter, intercooler + fins, sleek multi-piece headlights & stalk mirrors
        mb.addBox(Vec3.init(0.0, 0.15, 2.30), Vec3.init(1.56, 0.06, 0.18), p2);
        mb.addBox(Vec3.init(0.0, 0.29, 2.27), Vec3.init(0.92, 0.17, 0.06), dark);
        mb.addBox(Vec3.init(0.0, 0.29, 2.31), Vec3.init(0.72, 0.12, 0.04), chrome);
        for ([_]f32{ -1.0, 1.0 }) |sx| {
            mb.addBox(Vec3.init(sx * 0.50, 0.50, 2.24), Vec3.init(0.34, 0.09, 0.09), light_f);
            mb.addBox(Vec3.init(sx * 0.72, 0.51, 2.15), Vec3.init(0.10, 0.08, 0.14), amber);
            // Aero side mirror on slim stalk
            mb.addBox(Vec3.init(sx * 0.80, 0.87, 0.44), Vec3.init(0.10, 0.04, 0.05), dark);
            mb.addBox(Vec3.init(sx * 0.90, 0.90, 0.42), Vec3.init(0.18, 0.09, 0.12), p1);
        }

        // Tall Sculpted Carbon GT Wing with contoured struts & crimson endplates
        mb.addBox(Vec3.init(0.0, 1.13, -2.02), Vec3.init(1.66, 0.045, 0.28), carbon);
        for ([_]f32{ -1.0, 1.0 }) |sx| {
            mb.addBox(Vec3.init(sx * 0.46, 0.96, -1.96), Vec3.init(0.045, 0.30, 0.14), dark);
            mb.addBox(Vec3.init(sx * 0.85, 1.13, -2.02), Vec3.init(0.035, 0.20, 0.34), p2);
        }

        // Rear diffuser, smooth ROUND twin titanium exhaust cannons & swept taillights!
        mb.addBox(Vec3.init(0.0, 0.22, -2.22), Vec3.init(1.22, 0.14, 0.08), dark);
        mb.addCylinderZ(-0.46, 0.22, -2.34, -2.18, 0.056, 12, chrome, dark);
        mb.addCylinderZ(-0.30, 0.22, -2.34, -2.18, 0.056, 12, chrome, dark);
        for ([_]f32{ -1.0, 1.0 }) |sx| {
            mb.addBox(Vec3.init(sx * 0.50, 0.65, -2.21), Vec3.init(0.42, 0.12, 0.05), tail_r);
        }
    } else {
        // ============================================================
        // KURODA S13 KAZE — Sculpted Classic 90s Notchback JDM Coupe
        // ============================================================
        const stations = [_]BodyStation{
            .{ .z = -2.18, .w_bot = 0.80, .w_mid = 0.85, .w_top = 0.80, .y_bot = 0.19, .y_mid = 0.49, .y_edge = 0.81, .y_crown = 0.83 },
            .{ .z = -1.65, .w_bot = 0.84, .w_mid = 0.88, .w_top = 0.83, .y_bot = 0.18, .y_mid = 0.50, .y_edge = 0.83, .y_crown = 0.86 },
            .{ .z = -0.95, .w_bot = 0.85, .w_mid = 0.88, .w_top = 0.83, .y_bot = 0.18, .y_mid = 0.50, .y_edge = 0.84, .y_crown = 0.86 },
            .{ .z = 0.85, .w_bot = 0.85, .w_mid = 0.88, .w_top = 0.82, .y_bot = 0.18, .y_mid = 0.49, .y_edge = 0.83, .y_crown = 0.85 },
            .{ .z = 1.62, .w_bot = 0.83, .w_mid = 0.87, .w_top = 0.81, .y_bot = 0.18, .y_mid = 0.47, .y_edge = 0.75, .y_crown = 0.77 },
            .{ .z = 2.20, .w_bot = 0.78, .w_mid = 0.82, .w_top = 0.77, .y_bot = 0.18, .y_mid = 0.44, .y_edge = 0.65, .y_crown = 0.67 },
        };
        for (0..stations.len - 1) |i| {
            mb.addSculptedHull(
                stations[i],
                stations[i + 1],
                p2, // Classic gunmetal lower two-tone!
                p1, // Seafoam jade upper body!
                p1,
                i == 0,
                i == stations.len - 2,
            );
        }

        // Smooth curved JDM street fender arches & gold two-tone beltline stripe!
        for ([_]f32{ -1.0, 1.0 }) |sx| {
            mb.addCurvedArchFlare(sx, 0.85, 0.94, 0.34, 1.20, 0.35, 0.43, p2);
            mb.addCurvedArchFlare(sx, 0.85, 0.95, 0.35, -1.24, 0.36, 0.44, p2);
            mb.addBox(Vec3.init(sx * 0.90, 0.50, 0.0), Vec3.init(0.03, 0.04, 3.76), acc);
        }

        // Upright Sculpted S13 Notchback Greenhouse with crowned roof!
        const cabin = [_]BodyStation{
            .{ .z = -1.30, .w_bot = 0.75, .w_mid = 0.74, .w_top = 0.70, .y_bot = 0.83, .y_mid = 0.86, .y_edge = 0.87, .y_crown = 0.89 },
            .{ .z = -0.84, .w_bot = 0.76, .w_mid = 0.71, .w_top = 0.63, .y_bot = 0.84, .y_mid = 1.05, .y_edge = 1.24, .y_crown = 1.28 },
            .{ .z = 0.30, .w_bot = 0.76, .w_mid = 0.71, .w_top = 0.63, .y_bot = 0.84, .y_mid = 1.05, .y_edge = 1.24, .y_crown = 1.28 },
            .{ .z = 0.90, .w_bot = 0.75, .w_mid = 0.74, .w_top = 0.70, .y_bot = 0.82, .y_mid = 0.85, .y_edge = 0.86, .y_crown = 0.88 },
        };
        mb.addSculptedHull(cabin[0], cabin[1], glass, glass, glass, false, false);
        mb.addSculptedHull(cabin[1], cabin[2], glass, glass, p1, false, false);
        mb.addSculptedHull(cabin[2], cabin[3], glass, glass, glass, false, false);

        // Front brick headlights, slatted dark grille, chin spoiler, intercooler & mirrors
        mb.addBox(Vec3.init(0.0, 0.17, 2.26), Vec3.init(1.58, 0.07, 0.14), dark);
        mb.addBox(Vec3.init(0.0, 0.31, 2.25), Vec3.init(1.00, 0.16, 0.06), dark);
        mb.addBox(Vec3.init(0.0, 0.31, 2.29), Vec3.init(0.70, 0.11, 0.04), chrome);
        mb.addBox(Vec3.init(0.0, 0.57, 2.24), Vec3.init(0.48, 0.11, 0.05), dark);
        for ([_]f32{ -1.0, 1.0 }) |sx| {
            mb.addBox(Vec3.init(sx * 0.48, 0.57, 2.24), Vec3.init(0.34, 0.11, 0.05), light_f);
            mb.addBox(Vec3.init(sx * 0.73, 0.57, 2.18), Vec3.init(0.10, 0.10, 0.11), amber);
            mb.addBox(Vec3.init(sx * 0.79, 0.88, 0.40), Vec3.init(0.10, 0.04, 0.05), dark);
            mb.addBox(Vec3.init(sx * 0.88, 0.91, 0.38), Vec3.init(0.17, 0.09, 0.11), p1);
        }

        // Sculpted Ducktail Lip Spoiler
        mb.addBox(Vec3.init(0.0, 0.88, -2.04), Vec3.init(1.54, 0.10, 0.20), p1);
        mb.addBox(Vec3.init(0.0, 0.94, -2.14), Vec3.init(1.52, 0.06, 0.09), p2);

        // Wide rear light garnish & round big street exhaust cannon
        mb.addBox(Vec3.init(0.0, 0.65, -2.20), Vec3.init(1.46, 0.15, 0.05), dark);
        for ([_]f32{ -1.0, 1.0 }) |sx| {
            mb.addBox(Vec3.init(sx * 0.49, 0.66, -2.23), Vec3.init(0.40, 0.11, 0.04), tail_r);
            mb.addBox(Vec3.init(sx * 0.67, 0.60, -2.23), Vec3.init(0.12, 0.05, 0.04), amber);
        }
        mb.addCylinderZ(-0.50, 0.23, -2.36, -2.18, 0.072, 12, chrome, dark);
    }

    return mb.slice();
}

/// Glowing brake-light overlay cleanly separated at z = -2.27 (ZERO overlap with taillights!).
pub fn buildBrakeLightMesh(out_buf: []Vertex) []const Vertex {
    var mb = MeshBuilder.init(out_buf);
    const glow = ColorRGB{ .r = 1.0, .g = 0.14, .b = 0.18 };
    for ([_]f32{ -1.0, 1.0 }) |sx| {
        mb.addBox(Vec3.init(sx * 0.50, 0.66, -2.27), Vec3.init(0.41, 0.115, 0.03), glow);
    }
    return mb.slice();
}

/// High-detail smooth 20-segment Deep-Dish JDM Drift Wheel with beveled tire shoulders,
/// deep polished lip, 5-spoke concave wheel face & inner brake rotor!
pub fn buildWheelMesh(rim_color: ColorRGB, out_buf: []Vertex) []const Vertex {
    var mb = MeshBuilder.init(out_buf);
    const tire_tread = ColorRGB{ .r = 0.10, .g = 0.10, .b = 0.12 };
    const tire_wall = ColorRGB{ .r = 0.13, .g = 0.13, .b = 0.16 };
    const dish_col = ColorRGB{ .r = 0.82, .g = 0.85, .b = 0.89 };
    const rotor_col = ColorRGB{ .r = 0.46, .g = 0.49, .b = 0.54 };
    const hub_col = ColorRGB{ .r = 0.16, .g = 0.17, .b = 0.21 };

    const segs: usize = 20;
    const fsegs: f32 = @floatFromInt(segs);
    const r_outer: f32 = 0.318;
    const r_shld: f32 = 0.295;
    const r_rim: f32 = 0.222;
    const r_dish: f32 = 0.194;
    const hw: f32 = 0.138;
    const hw_tr: f32 = 0.112;

    for (0..segs) |i| {
        const a0 = (@as(f32, @floatFromInt(i)) / fsegs) * math.TAU;
        const a1 = (@as(f32, @floatFromInt(i + 1)) / fsegs) * math.TAU;
        const c0 = @cos(a0);
        const s0 = @sin(a0);
        const c1 = @cos(a1);
        const s1 = @sin(a1);

        const nr0 = Vec3.init(0, c0, s0);
        const nr1 = Vec3.init(0, c1, s1);
        const nsl0 = Vec3.init(0.55, c0 * 0.83, s0 * 0.83).norm();
        const nsl1 = Vec3.init(0.55, c1 * 0.83, s1 * 0.83).norm();
        const nsr0 = Vec3.init(-0.55, c0 * 0.83, s0 * 0.83).norm();
        const nsr1 = Vec3.init(-0.55, c1 * 0.83, s1 * 0.83).norm();

        // Smooth tire tread band
        const t0l = Vec3.init(hw_tr, c0 * r_outer, s0 * r_outer);
        const t1l = Vec3.init(hw_tr, c1 * r_outer, s1 * r_outer);
        const t0r = Vec3.init(-hw_tr, c0 * r_outer, s0 * r_outer);
        const t1r = Vec3.init(-hw_tr, c1 * r_outer, s1 * r_outer);
        mb.addQuadN(t0l, nr0, t0r, nr0, t1r, nr1, t1l, nr1, tire_tread);

        // Beveled tire shoulders (rounded profile!)
        const sh0l = Vec3.init(hw, c0 * r_shld, s0 * r_shld);
        const sh1l = Vec3.init(hw, c1 * r_shld, s1 * r_shld);
        const sh0r = Vec3.init(-hw, c0 * r_shld, s0 * r_shld);
        const sh1r = Vec3.init(-hw, c1 * r_shld, s1 * r_shld);
        mb.addQuadN(sh0l, nsl0, t0l, nr0, t1l, nr1, sh1l, nsl1, tire_tread);
        mb.addQuadN(t0r, nr0, sh0r, nsr0, sh1r, nsr1, t1r, nr1, tire_tread);

        // Tire sidewall down to rim lip
        const i0l = Vec3.init(hw, c0 * r_rim, s0 * r_rim);
        const i1l = Vec3.init(hw, c1 * r_rim, s1 * r_rim);
        const i0r = Vec3.init(-hw, c0 * r_rim, s0 * r_rim);
        const i1r = Vec3.init(-hw, c1 * r_rim, s1 * r_rim);
        mb.addQuad(i0l, sh0l, sh1l, i1l, tire_wall);
        mb.addQuad(sh0r, i0r, i1r, sh1r, tire_wall);

        // Polished deep-dish stepped rim barrel
        const d0l = Vec3.init(hw * 0.56, c0 * r_dish, s0 * r_dish);
        const d1l = Vec3.init(hw * 0.56, c1 * r_dish, s1 * r_dish);
        const d0r = Vec3.init(-hw * 0.56, c0 * r_dish, s0 * r_dish);
        const d1r = Vec3.init(-hw * 0.56, c1 * r_dish, s1 * r_dish);
        mb.addQuadN(d0l, nsl0, i0l, nsl0, i1l, nsl1, d1l, nsl1, dish_col);
        mb.addQuadN(i0r, nsr0, d0r, nsr0, d1r, nsr1, i1r, nsr1, dish_col);

        // Inner brake disc rotor backing + 5 bold JDM TE37 spokes!
        const is_spoke = (i % 4 == 0) or (i % 4 == 1);
        const face_col = if (is_spoke) rim_color else rotor_col;
        const depth_x: f32 = if (is_spoke) hw * 0.64 else hw * 0.42;
        mb.addTri(Vec3.init(depth_x, 0, 0), d0l, d1l, face_col);
        mb.addTri(Vec3.init(-depth_x, 0, 0), d1r, d0r, face_col);

        // Center hub lug cap
        const h0l = Vec3.init(hw * 0.72, c0 * 0.055, s0 * 0.055);
        const h1l = Vec3.init(hw * 0.72, c1 * 0.055, s1 * 0.055);
        const h0r = Vec3.init(-hw * 0.72, c0 * 0.055, s0 * 0.055);
        const h1r = Vec3.init(-hw * 0.72, c1 * 0.055, s1 * 0.055);
        mb.addTri(Vec3.init(hw * 0.76, 0, 0), h0l, h1l, hub_col);
        mb.addTri(Vec3.init(-hw * 0.76, 0, 0), h1r, h0r, hub_col);
    }
    return mb.slice();
}

/// Smooth rounded stylized FR-Legends tire smoke cloud puff (multi-ring geodesic sphere!).
pub fn buildSmokePuffMesh(out_buf: []Vertex) []const Vertex {
    var mb = MeshBuilder.init(out_buf);
    const col_top = ColorRGB{ .r = 0.97, .g = 0.98, .b = 1.00 };
    const col_bot = ColorRGB{ .r = 0.83, .g = 0.87, .b = 0.92 };
    mb.addSmoothDome(0.0, 0.0, 0.0, 1.0, 0.86, 1.0, 10, col_top, col_bot);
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

/// Build the entire 3D Mount Haruna Touge with smoother scenery & ZERO overlapping road layers!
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

        addRoadStrip(&mb, p0, p1, -(ww + 9.0), 4.8, -ww, 0.05, if (i % 2 == 0) cliff_rock else slope_moss);
        addRoadStrip(&mb, p0, p1, -ww, 0.05, -gw, 0.04, shoulder_c);
        addRoadStrip(&mb, p0, p1, -gw, 0.04, -rw, -0.10, gutter_conc);
        addRoadStrip(&mb, p0, p1, -rw, 0.0, -rw + 0.24, 0.0, line_white);
        addRoadStrip(&mb, p0, p1, -rw + 0.24, 0.0, -0.15, 0.0, a_col);
        addRoadStrip(&mb, p0, p1, -0.15, 0.0, 0.15, 0.0, c_col);
        addRoadStrip(&mb, p0, p1, 0.15, 0.0, rw - 0.24, 0.0, a_col);
        addRoadStrip(&mb, p0, p1, rw - 0.24, 0.0, rw, 0.0, line_white);
        addRoadStrip(&mb, p0, p1, rw, -0.10, gw, 0.04, gutter_conc);
        addRoadStrip(&mb, p0, p1, gw, 0.04, ww, 0.05, shoulder_c);
        addRoadStrip(&mb, p0, p1, ww, 0.05, ww + 11.0, -6.5, if (i % 2 == 0) slope_moss else cliff_rock);

        // Guardrails along BOTH sides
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

    // 3. Iconic Mount Haruna Downhill Start Water Tower (16-segment smooth!) & Start Gantry
    {
        const gp = track.points[6];
        const tower_pos = gp.pos.add(gp.right.scale(-(ww + 7.5)));
        const steel = ColorRGB{ .r = 0.62, .g = 0.67, .b = 0.74 };
        const tank_col = ColorRGB{ .r = 0.76, .g = 0.80, .b = 0.86 };
        const red_band = ColorRGB{ .r = 0.90, .g = 0.18, .b = 0.26 };

        for ([_]Vec2{ Vec2.init(-1.6, -1.6), Vec2.init(1.6, -1.6), Vec2.init(1.6, 1.6), Vec2.init(-1.6, 1.6) }) |off| {
            mb.addBox(Vec3.init(tower_pos.x + off.x, gp.y + 5.0, tower_pos.y + off.y), Vec3.init(0.45, 10.0, 0.45), steel);
        }
        mb.addCylinderY(tower_pos.x, gp.y + 9.6, gp.y + 13.8, tower_pos.y, 3.0, 3.0, 16, tank_col);
        mb.addCylinderY(tower_pos.x, gp.y + 13.8, gp.y + 15.2, tower_pos.y, 3.1, 0.2, 16, red_band);

        addGantry(&mb, gp, ww, .{ .r = 0.10, .g = 0.84, .b = 0.96 }, .{ .r = 0.95, .g = 0.16, .b = 0.34 });
    }

    // 4. Three Red/White Checkpoint Arches
    for (track.checkpoints) |cp_idx| {
        const cp = track.points[cp_idx];
        addGantry(&mb, cp, ww, .{ .r = 0.95, .g = 0.18, .b = 0.24 }, .{ .r = 0.96, .g = 0.96, .b = 0.98 });
    }

    // 5. Finish / Uphill Start Gantry
    {
        const fp = track.points[track_mod.TRACK_SAMPLES - 14];
        addGantry(&mb, fp, ww, .{ .r = 0.96, .g = 0.78, .b = 0.12 }, .{ .r = 0.10, .g = 0.86, .b = 0.96 });
    }

    // 6. 8 Smooth Drift Clipping Zone Trackside Totems
    const clip_cyan = ColorRGB{ .r = 0.08, .g = 0.92, .b = 0.98 };
    const clip_pink = ColorRGB{ .r = 0.96, .g = 0.18, .b = 0.42 };
    for (0..track.clip_zones.len) |ci| {
        const cz = track.clip_zones[ci];
        const pt = track.points[cz.sample_idx];
        const totem = pt.pos.add(pt.right.scale(cz.side * (ww + 0.35)));
        mb.addCylinderY(totem.x, pt.y + 0.05, pt.y + 2.1, totem.y, 0.42, 0.14, 10, clip_pink);
        mb.addCylinderY(totem.x, pt.y + 2.1, pt.y + 2.65, totem.y, 0.32, 0.32, 10, clip_cyan);
    }

    // 7. Smoother Dense Japanese Mountain Forest (8-10 segment rounded canopies & cedars!)
    const trunk_c = ColorRGB{ .r = 0.30, .g = 0.20, .b = 0.15 };
    const pine_a = ColorRGB{ .r = 0.10, .g = 0.32, .b = 0.20 };
    const pine_b = ColorRGB{ .r = 0.14, .g = 0.42, .b = 0.25 };
    const maple_top = ColorRGB{ .r = 0.92, .g = 0.36, .b = 0.18 };
    const maple_bot = ColorRGB{ .r = 0.72, .g = 0.22, .b = 0.12 };
    const sakura_top = ColorRGB{ .r = 0.98, .g = 0.70, .b = 0.82 };
    const sakura_bot = ColorRGB{ .r = 0.84, .g = 0.50, .b = 0.66 };

    var ti: usize = 4;
    while (ti < track_mod.TRACK_SAMPLES - 4) : (ti += 4) {
        const pt = track.points[ti];
        const side: f32 = if ((ti / 4) % 2 == 0) -1.0 else 1.0;
        const dist_out: f32 = ww + 3.2 + @as(f32, @floatFromInt((ti * 7) % 7));
        const cand = pt.pos.add(pt.right.scale(side * dist_out));

        const tq = track.query(cand.x, cand.y);
        if (@abs(tq.lateral_offset) < ww + 2.2) continue;

        const base_y = pt.y + (if (side < 0.0) @as(f32, 1.8) else @as(f32, -2.0));
        const kind = (ti / 4) % 7;
        if (kind == 0) {
            mb.addCylinderY(cand.x, base_y, base_y + 2.8, cand.y, 0.32, 0.20, 8, trunk_c);
            mb.addSmoothDome(cand.x, base_y + 4.1, cand.y, 2.35, 1.85, 2.35, 8, maple_top, maple_bot);
        } else if (kind == 3) {
            mb.addCylinderY(cand.x, base_y, base_y + 2.8, cand.y, 0.32, 0.20, 8, trunk_c);
            mb.addSmoothDome(cand.x, base_y + 4.0, cand.y, 2.30, 1.75, 2.30, 8, sakura_top, sakura_bot);
        } else {
            mb.addCylinderY(cand.x, base_y, base_y + 2.2, cand.y, 0.28, 0.18, 8, trunk_c);
            mb.addCylinderY(cand.x, base_y + 1.8, base_y + 5.8, cand.y, 2.25, 0.45, 9, pine_a);
            mb.addCylinderY(cand.x, base_y + 4.2, base_y + 8.6, cand.y, 1.65, 0.12, 9, pine_b);
        }
    }

    // 8. Smoother 12-segment Volcanic Peaks (Haruna-Fuji & Gunma Mountain Range Ring!)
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
        mb.addCylinderY(mx, -30.0, h * 0.78, mz, rad, rad * 0.24, 12, mc);
        mb.addCylinderY(mx, h * 0.78, h, mz, rad * 0.24, 1.0, 12, snow_c);
    }

    return mb.slice();
}

fn addGantry(mb: *MeshBuilder, pt: track_mod.TrackPoint, ww: f32, trim_bot: ColorRGB, trim_top: ColorRGB) void {
    const gl_p = pt.pos.add(pt.right.scale(-(ww + 0.5)));
    const gr_p = pt.pos.add(pt.right.scale(ww + 0.5));
    const pillar_c = ColorRGB{ .r = 0.14, .g = 0.16, .b = 0.22 };

    mb.addBox(Vec3.init(gl_p.x, pt.y + 3.6, gl_p.y), Vec3.init(0.95, 7.2, 0.95), pillar_c);
    mb.addBox(Vec3.init(gr_p.x, pt.y + 3.6, gr_p.y), Vec3.init(0.95, 7.2, 0.95), pillar_c);

    mb.addBeamSpan(gl_p, gr_p, pt.y + 6.1, pt.y + 7.4, 0.42, pillar_c);
    mb.addBeamSpan(gl_p, gr_p, pt.y + 5.8, pt.y + 6.1, 0.48, trim_bot);
    mb.addBeamSpan(gl_p, gr_p, pt.y + 7.4, pt.y + 7.75, 0.48, trim_top);
}

test "Smooth sculpted Mount Haruna & S15/S13 mesh builders fit cleanly in static budgets" {
    const tr = Track.init();
    var car_buf: [8192]Vertex = undefined;
    var wheel_buf: [2048]Vertex = undefined;
    var smoke_buf: [512]Vertex = undefined;
    var track_buf: [131072]Vertex = undefined;

    const s15 = buildCarBodyMesh(.s15_vipera, &car_buf);
    const s13 = buildCarBodyMesh(.s13_kaze, &car_buf);
    const wh = buildWheelMesh(.{ .r = 0.9, .g = 0.9, .b = 0.9 }, &wheel_buf);
    const sm = buildSmokePuffMesh(&smoke_buf);
    const tm = buildTrackMesh(&tr, &track_buf);

    try std.testing.expect(s15.len > 1000 and s15.len < car_buf.len);
    try std.testing.expect(s13.len > 900 and s13.len < car_buf.len);
    try std.testing.expect(wh.len > 400 and wh.len < wheel_buf.len);
    try std.testing.expect(sm.len > 100 and sm.len < smoke_buf.len);
    try std.testing.expect(tm.len > 20000 and tm.len < track_buf.len);
}
