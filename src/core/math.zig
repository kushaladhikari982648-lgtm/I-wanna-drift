const std = @import("std");

pub const PI: f32 = 3.14159265358979323846;
pub const TAU: f32 = PI * 2.0;
pub const DEG2RAD: f32 = PI / 180.0;
pub const RAD2DEG: f32 = 180.0 / PI;

pub inline fn clamp(v: f32, lo: f32, hi: f32) f32 {
    return if (v < lo) lo else if (v > hi) hi else v;
}

pub inline fn lerp(a: f32, b: f32, t: f32) f32 {
    return a + (b - a) * t;
}

pub inline fn moveTowards(curr: f32, target: f32, max_delta: f32) f32 {
    const d = target - curr;
    if (@abs(d) <= max_delta) return target;
    return curr + (if (d > 0.0) max_delta else -max_delta);
}

pub inline fn sign(v: f32) f32 {
    if (v > 0.0) return 1.0;
    if (v < 0.0) return -1.0;
    return 0.0;
}

pub inline fn wrapAngle(a: f32) f32 {
    var r = @rem(a + PI, TAU);
    if (r < 0.0) r += TAU;
    return r - PI;
}

pub inline fn smoothstep(edge0: f32, edge1: f32, x: f32) f32 {
    const t = clamp((x - edge0) / (edge1 - edge0), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}

pub const Vec2 = struct {
    x: f32 = 0.0,
    y: f32 = 0.0,

    pub inline fn init(x: f32, y: f32) Vec2 {
        return .{ .x = x, .y = y };
    }

    pub inline fn add(a: Vec2, b: Vec2) Vec2 {
        return .{ .x = a.x + b.x, .y = a.y + b.y };
    }

    pub inline fn sub(a: Vec2, b: Vec2) Vec2 {
        return .{ .x = a.x - b.x, .y = a.y - b.y };
    }

    pub inline fn scale(a: Vec2, s: f32) Vec2 {
        return .{ .x = a.x * s, .y = a.y * s };
    }

    pub inline fn dot(a: Vec2, b: Vec2) f32 {
        return a.x * b.x + a.y * b.y;
    }

    pub inline fn lenSq(a: Vec2) f32 {
        return a.x * a.x + a.y * a.y;
    }

    pub inline fn len(a: Vec2) f32 {
        return @sqrt(a.lenSq());
    }

    pub inline fn norm(a: Vec2) Vec2 {
        const l = a.len();
        if (l < 1e-6) return .{ .x = 0.0, .y = 0.0 };
        return .{ .x = a.x / l, .y = a.y / l };
    }
};

pub const Vec3 = struct {
    x: f32 = 0.0,
    y: f32 = 0.0,
    z: f32 = 0.0,

    pub inline fn init(x: f32, y: f32, z: f32) Vec3 {
        return .{ .x = x, .y = y, .z = z };
    }

    pub inline fn add(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x + b.x, .y = a.y + b.y, .z = a.z + b.z };
    }

    pub inline fn sub(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x - b.x, .y = a.y - b.y, .z = a.z - b.z };
    }

    pub inline fn scale(a: Vec3, s: f32) Vec3 {
        return .{ .x = a.x * s, .y = a.y * s, .z = a.z * s };
    }

    pub inline fn dot(a: Vec3, b: Vec3) f32 {
        return a.x * b.x + a.y * b.y + a.z * b.z;
    }

    pub inline fn cross(a: Vec3, b: Vec3) Vec3 {
        return .{
            .x = a.y * b.z - a.z * b.y,
            .y = a.z * b.x - a.x * b.z,
            .z = a.x * b.y - a.y * b.x,
        };
    }

    pub inline fn lenSq(a: Vec3) f32 {
        return a.x * a.x + a.y * a.y + a.z * a.z;
    }

    pub inline fn len(a: Vec3) f32 {
        return @sqrt(a.lenSq());
    }

    pub inline fn norm(a: Vec3) Vec3 {
        const l = a.len();
        if (l < 1e-6) return .{ .x = 0.0, .y = 1.0, .z = 0.0 };
        return .{ .x = a.x / l, .y = a.y / l, .z = a.z / l };
    }

    pub inline fn lerpV(a: Vec3, b: Vec3, t: f32) Vec3 {
        return .{
            .x = lerp(a.x, b.x, t),
            .y = lerp(a.y, b.y, t),
            .z = lerp(a.z, b.z, t),
        };
    }
};

/// Column-major 4x4 matrix matching OpenGL ES 2.0 / WebGL convention.
pub const Mat4 = struct {
    m: [16]f32,

    pub fn identity() Mat4 {
        return .{ .m = .{
            1, 0, 0, 0,
            0, 1, 0, 0,
            0, 0, 1, 0,
            0, 0, 0, 1,
        } };
    }

    pub fn mul(a: Mat4, b: Mat4) Mat4 {
        var r: Mat4 = undefined;
        inline for (0..4) |col| {
            inline for (0..4) |row| {
                r.m[col * 4 + row] =
                    a.m[0 * 4 + row] * b.m[col * 4 + 0] +
                    a.m[1 * 4 + row] * b.m[col * 4 + 1] +
                    a.m[2 * 4 + row] * b.m[col * 4 + 2] +
                    a.m[3 * 4 + row] * b.m[col * 4 + 3];
            }
        }
        return r;
    }

    pub fn translate(x: f32, y: f32, z: f32) Mat4 {
        var r = identity();
        r.m[12] = x;
        r.m[13] = y;
        r.m[14] = z;
        return r;
    }

    pub fn scale(x: f32, y: f32, z: f32) Mat4 {
        var r = identity();
        r.m[0] = x;
        r.m[5] = y;
        r.m[10] = z;
        return r;
    }

    pub fn rotateX(rad: f32) Mat4 {
        const c = @cos(rad);
        const s = @sin(rad);
        var r = identity();
        r.m[5] = c;
        r.m[6] = s;
        r.m[9] = -s;
        r.m[10] = c;
        return r;
    }

    pub fn rotateY(rad: f32) Mat4 {
        const c = @cos(rad);
        const s = @sin(rad);
        var r = identity();
        r.m[0] = c;
        r.m[2] = -s;
        r.m[8] = s;
        r.m[10] = c;
        return r;
    }

    pub fn rotateZ(rad: f32) Mat4 {
        const c = @cos(rad);
        const s = @sin(rad);
        var r = identity();
        r.m[0] = c;
        r.m[1] = s;
        r.m[4] = -s;
        r.m[5] = c;
        return r;
    }

    pub fn perspective(fov_y_rad: f32, aspect: f32, near: f32, far: f32) Mat4 {
        const f = 1.0 / @tan(fov_y_rad * 0.5);
        const nf = 1.0 / (near - far);
        return .{ .m = .{
            f / aspect, 0, 0,                      0,
            0,          f, 0,                      0,
            0,          0, (far + near) * nf,      -1,
            0,          0, 2.0 * far * near * nf,  0,
        } };
    }

    pub fn lookAt(eye: Vec3, target: Vec3, up: Vec3) Mat4 {
        const f = target.sub(eye).norm();
        const s = f.cross(up).norm();
        const u = s.cross(f);
        return .{ .m = .{
            s.x,              u.x,              -f.x,             0,
            s.y,              u.y,              -f.y,             0,
            s.z,              u.z,              -f.z,             0,
            -s.dot(eye),      -u.dot(eye),      f.dot(eye),       1,
        } };
    }

    pub fn ortho(left: f32, right: f32, bottom: f32, top: f32) Mat4 {
        const rl = 1.0 / (right - left);
        const tb = 1.0 / (top - bottom);
        return .{ .m = .{
            2.0 * rl,              0,                     0,  0,
            0,                     2.0 * tb,              0,  0,
            0,                     0,                     -1, 0,
            -(right + left) * rl,  -(top + bottom) * tb,  0,  1,
        } };
    }
};

test "mat4 identity and multiplication" {
    const a = Mat4.translate(3.0, 4.0, 5.0);
    const id = Mat4.identity();
    const c = Mat4.mul(a, id);
    try std.testing.expectApproxEqAbs(@as(f32, 3.0), c.m[12], 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 4.0), c.m[13], 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 5.0), c.m[14], 1e-5);
}
