const std = @import("std");
const math = @import("math.zig");
const Vec2 = math.Vec2;

pub const TRACK_SAMPLES: usize = 480;
pub const ROAD_HALF_WIDTH: f32 = 6.2; // 12.4m authentic 2-lane mountain touge
pub const GUTTER_WIDTH: f32 = 0.85; // iconic Haruna concrete drainage gutters
pub const WALL_HALF_WIDTH: f32 = 8.4; // white steel touge guardrails

pub const TougeDirection = enum(u8) {
    downhill = 0, // 下り: Summit parking lot (Section 1 -> 4)
    uphill = 1, // 上り: Base finish gantry (Section 4 -> 1)
};

pub const TrackPoint = struct {
    pos: Vec2, // (x, z) horizontal world coords
    y: f32, // smooth mountain elevation (meters)
    slope: f32, // dy / ds along forward (downhill) direction
    tangent: Vec2, // unit horizontal forward direction (downhill)
    right: Vec2, // unit right normal in XZ (-tan.y, tan.x)
    curvature: f32, // signed turn rate (for hairpin signs & clip zones)
    dist_along: f32, // cumulative distance from downhill start
};

pub const TrackQuery = struct {
    segment_idx: usize,
    lateral_offset: f32, // signed distance along `right`
    dist_sq: f32,
    center: Vec2,
    elevation: f32,
    slope: f32, // dy/ds along downhill direction
    tangent: Vec2,
    right: Vec2,
    on_asphalt: bool,
    in_gutter: bool, // inside the iconic concrete drainage gutter!
    hit_wall: bool,
    wall_normal: Vec2, // points back into road
    penetration: f32,
    progress: f32, // 0.0 (downhill start) -> 1.0 (downhill finish)
};

pub const ClipZone = struct {
    sample_idx: usize,
    side: f32, // -1 = left, +1 = right
    radius: f32,
};

pub const Track = struct {
    points: [TRACK_SAMPLES]TrackPoint,
    total_length: f32,
    // 3 sector checkpoints matching the red チェックポイント markers on the Haruna map
    checkpoints: [3]usize,
    // Key hairpin drift clipping zones along the touge
    clip_zones: [8]ClipZone,
    // Bounding box for HUD mini-map normalization
    min_x: f32,
    max_x: f32,
    min_z: f32,
    max_z: f32,

    pub fn init() Track {
        // Faithfully traced from the Mount Haruna / Akina Touge map layout (image-1.jpeg):
        // Image coords (u in [0..1], v in [0..1]) mapped to world XZ (~1100m x 720m mountain pass).
        // Section 1 (bottom-left summit plaza -> northern crest -> Checkpoint 1)
        // Section 2 (cascading mid-mountain switchbacks -> U-hook -> Checkpoint 2)
        // Section 3 (legendary 5 consecutive hairpins -> Checkpoint 3)
        // Section 4 (sweeping eastern descent -> top-right Finish / Uphill Start)
        const map_uv = [_][2]f32{
            // Downhill Start Plaza (bottom-left, water tower area)
            .{ 0.075, 0.700 },
            .{ 0.068, 0.625 },
            .{ 0.032, 0.568 },
            .{ 0.068, 0.515 },
            // Section 1: fast diagonal climb & northern crest
            .{ 0.118, 0.482 },
            .{ 0.132, 0.402 },
            .{ 0.185, 0.362 },
            .{ 0.222, 0.305 },
            .{ 0.242, 0.242 },
            .{ 0.282, 0.195 }, // Northern crest apex
            .{ 0.326, 0.255 },
            .{ 0.368, 0.270 },
            .{ 0.382, 0.338 },
            .{ 0.422, 0.352 },
            .{ 0.402, 0.415 }, // Checkpoint 1
            // Section 2: cascading diagonal switchbacks
            .{ 0.465, 0.435 },
            .{ 0.502, 0.485 },
            .{ 0.545, 0.492 },
            .{ 0.558, 0.558 },
            .{ 0.555, 0.618 },
            .{ 0.612, 0.635 },
            .{ 0.600, 0.708 },
            .{ 0.578, 0.742 },
            .{ 0.538, 0.735 }, // Iconic U-hook entry
            .{ 0.530, 0.812 }, // U-hook apex
            .{ 0.578, 0.828 }, // Checkpoint 2
            // Section 3: Five Consecutive Hairpins!
            .{ 0.632, 0.835 },
            .{ 0.635, 0.902 }, // Hairpin 1
            .{ 0.688, 0.892 },
            .{ 0.702, 0.956 }, // Hairpin 2
            .{ 0.758, 0.922 },
            .{ 0.790, 0.968 }, // Hairpin 3
            .{ 0.840, 0.928 },
            .{ 0.880, 0.955 }, // Hairpin 4
            .{ 0.905, 0.882 }, // Hairpin 5 exit
            .{ 0.922, 0.822 }, // Checkpoint 3
            // Section 4: fast sweeping eastern slope to Finish / Uphill Start
            .{ 0.962, 0.745 },
            .{ 0.928, 0.678 },
            .{ 0.975, 0.620 },
            .{ 0.926, 0.562 },
            .{ 0.946, 0.486 },
            .{ 0.908, 0.425 },
            .{ 0.846, 0.378 },
            .{ 0.812, 0.302 },
            .{ 0.772, 0.222 },
            .{ 0.712, 0.160 },
            .{ 0.676, 0.088 }, // Downhill Finish / Uphill Start
            .{ 0.652, 0.025 }, // Finish runoff
        };

        const scale_x: f32 = 1220.0;
        const scale_z: f32 = 820.0;
        var ctrl: [map_uv.len]Vec2 = undefined;
        for (0..map_uv.len) |i| {
            ctrl[i] = Vec2.init(
                (map_uv[i][0] - 0.5) * scale_x,
                (0.5 - map_uv[i][1]) * scale_z,
            );
        }

        var t: Track = undefined;
        const n_ctrl = ctrl.len;
        const seg_count: f32 = @floatFromInt(n_ctrl - 1);

        // Open Catmull-Rom spline (clamped endpoints) across all 480 samples
        t.min_x = 1e9;
        t.max_x = -1e9;
        t.min_z = 1e9;
        t.max_z = -1e9;

        for (0..TRACK_SAMPLES) |i| {
            const frac = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(TRACK_SAMPLES - 1));
            const u_total = frac * seg_count;
            const seg: usize = @min(@as(usize, @intFromFloat(@floor(u_total))), n_ctrl - 2);
            const u = math.clamp(u_total - @as(f32, @floatFromInt(seg)), 0.0, 1.0);

            const p0 = ctrl[if (seg > 0) seg - 1 else 0];
            const p1 = ctrl[seg];
            const p2 = ctrl[seg + 1];
            const p3 = ctrl[if (seg + 2 < n_ctrl) seg + 2 else n_ctrl - 1];

            const pos = catmullRom(p0, p1, p2, p3, u);
            t.points[i].pos = pos;
            t.min_x = @min(t.min_x, pos.x);
            t.max_x = @max(t.max_x, pos.x);
            t.min_z = @min(t.min_z, pos.y);
            t.max_z = @max(t.max_z, pos.y);

            // Smooth mountain downhill elevation profile:
            // Starts at summit plaza (y = 62m), descends steadily down the 4 sections to base (y = 0m)
            // with gentle realistic grade waves (~2.5-4.5% touge grade)
            const base_y = (1.0 - frac) * 62.0;
            const grade_wave = @sin(frac * math.PI * 3.0) * 2.2;
            t.points[i].y = base_y + grade_wave;
        }

        // Compute arc length, tangents, right normals, slopes, and curvature
        var accum: f32 = 0.0;
        for (0..TRACK_SAMPLES) |i| {
            const i_prev = if (i > 0) i - 1 else 0;
            const i_next = if (i + 1 < TRACK_SAMPLES) i + 1 else TRACK_SAMPLES - 1;
            const prev = t.points[i_prev].pos;
            const curr = t.points[i].pos;
            const next = t.points[i_next].pos;

            const span = next.sub(prev);
            const tan = span.norm();
            const right = Vec2.init(-tan.y, tan.x);
            const ds = @max(span.len(), 0.01);
            const dy = t.points[i_next].y - t.points[i_prev].y;

            t.points[i].tangent = tan;
            t.points[i].right = right;
            t.points[i].slope = math.clamp(dy / ds, -0.18, 0.18);
            t.points[i].dist_along = accum;
            if (i + 1 < TRACK_SAMPLES) {
                accum += t.points[i + 1].pos.sub(curr).len();
            }
        }
        t.total_length = accum;

        for (0..TRACK_SAMPLES) |i| {
            const i_prev = if (i > 0) i - 1 else 0;
            const i_next = if (i + 1 < TRACK_SAMPLES) i + 1 else TRACK_SAMPLES - 1;
            const tp = t.points[i_prev].tangent;
            const tn = t.points[i_next].tangent;
            t.points[i].curvature = tp.x * tn.y - tp.y * tn.x;
        }

        // 3 Checkpoints aligned with the 4 Sections on image-1.jpeg
        t.checkpoints = .{ 142, 256, 360 };

        // 8 Drift Clipping Zones at Mount Haruna's signature corners & 5 consecutive hairpins
        t.clip_zones = .{
            .{ .sample_idx = 92, .side = 0.72, .radius = 6.5 }, // Section 1 Northern Crest
            .{ .sample_idx = 138, .side = -0.70, .radius = 6.0 }, // Checkpoint 1 Hairpin
            .{ .sample_idx = 205, .side = 0.72, .radius = 6.2 }, // Section 2 Switchback
            .{ .sample_idx = 244, .side = -0.72, .radius = 6.5 }, // Iconic U-Hook Hairpin
            .{ .sample_idx = 282, .side = 0.72, .radius = 6.0 }, // 5-Hairpins #1
            .{ .sample_idx = 308, .side = -0.72, .radius = 6.0 }, // 5-Hairpins #2
            .{ .sample_idx = 338, .side = 0.72, .radius = 6.0 }, // 5-Hairpins #4
            .{ .sample_idx = 408, .side = 0.72, .radius = 6.5 }, // Section 4 Fast Sweeper
        };

        return t;
    }

    pub fn startPose(self: *const Track, dir: TougeDirection) struct { x: f32, y: f32, z: f32, yaw: f32, seg: usize } {
        if (dir == .downhill) {
            const idx: usize = 6;
            const p = self.points[idx];
            const yaw = std.math.atan2(p.tangent.x, p.tangent.y);
            return .{ .x = p.pos.x, .y = p.y, .z = p.pos.y, .yaw = yaw, .seg = idx };
        } else {
            const idx: usize = TRACK_SAMPLES - 14;
            const p = self.points[idx];
            const yaw = std.math.atan2(-p.tangent.x, -p.tangent.y);
            return .{ .x = p.pos.x, .y = p.y, .z = p.pos.y, .yaw = yaw, .seg = idx };
        }
    }

    /// Fast local-window spatial query with automatic global fallback.
    /// Prevents jumping between nearby switchbacks on Mount Haruna!
    pub fn queryNear(self: *const Track, x: f32, z: f32, hint_idx: ?usize) TrackQuery {
        const pos = Vec2.init(x, z);
        var best_idx: usize = 0;
        var best_d2: f32 = 1e30;

        if (hint_idx) |hint| {
            const lo = if (hint > 28) hint - 28 else 0;
            const hi = @min(hint + 28, TRACK_SAMPLES - 1);
            var i = lo;
            while (i <= hi) : (i += 1) {
                const d2 = pos.sub(self.points[i].pos).lenSq();
                if (d2 < best_d2) {
                    best_d2 = d2;
                    best_idx = i;
                }
            }
        }

        // Fallback to full scan if no hint or car moved far from hint
        if (best_d2 > 22.0 * 22.0) {
            best_d2 = 1e30;
            for (0..TRACK_SAMPLES) |i| {
                const d2 = pos.sub(self.points[i].pos).lenSq();
                if (d2 < best_d2) {
                    best_d2 = d2;
                    best_idx = i;
                }
            }
        }

        const p_a = self.points[best_idx];
        var center = p_a.pos;
        var elev = p_a.y;
        var slope = p_a.slope;
        var tan = p_a.tangent;
        var right = p_a.right;

        const rel = pos.sub(p_a.pos);
        if (best_idx + 1 < TRACK_SAMPLES) {
            const p_next = self.points[best_idx + 1];
            const seg_next = p_next.pos.sub(p_a.pos);
            const proj_fwd = rel.dot(seg_next);
            if (proj_fwd > 0.0) {
                const t = math.clamp(proj_fwd / @max(seg_next.lenSq(), 1e-5), 0.0, 1.0);
                center = p_a.pos.add(seg_next.scale(t));
                elev = math.lerp(p_a.y, p_next.y, t);
                slope = math.lerp(p_a.slope, p_next.slope, t);
                tan = p_a.tangent.scale(1.0 - t).add(p_next.tangent.scale(t)).norm();
                right = Vec2.init(-tan.y, tan.x);
            }
        }
        if (best_idx > 0 and center.x == p_a.pos.x and center.y == p_a.pos.y) {
            const p_prev = self.points[best_idx - 1];
            const seg_prev = p_a.pos.sub(p_prev.pos);
            const proj_back = rel.dot(seg_prev);
            if (proj_back < 0.0) {
                const t = math.clamp(-proj_back / @max(seg_prev.lenSq(), 1e-5), 0.0, 1.0);
                center = p_a.pos.sub(seg_prev.scale(t));
                elev = math.lerp(p_a.y, p_prev.y, t);
                slope = math.lerp(p_a.slope, p_prev.slope, t);
                tan = p_a.tangent.scale(1.0 - t).add(p_prev.tangent.scale(t)).norm();
                right = Vec2.init(-tan.y, tan.x);
            }
        }

        const diff = pos.sub(center);
        const lat = diff.dot(right);
        const abs_lat = @abs(lat);

        // End-of-touge soft stop barrier at very start/end of road
        var hit_wall = abs_lat > (WALL_HALF_WIDTH - 1.05);
        var wall_normal = if (lat >= 0.0) right.scale(-1.0) else right;
        var penetration = if (hit_wall) abs_lat - (WALL_HALF_WIDTH - 1.05) else 0.0;

        if (best_idx == 0) {
            const along = diff.dot(tan);
            if (along < -2.0) {
                hit_wall = true;
                wall_normal = tan;
                penetration = -2.0 - along;
            }
        } else if (best_idx == TRACK_SAMPLES - 1) {
            const along = diff.dot(tan);
            if (along > 2.0) {
                hit_wall = true;
                wall_normal = tan.scale(-1.0);
                penetration = along - 2.0;
            }
        }

        return .{
            .segment_idx = best_idx,
            .lateral_offset = lat,
            .dist_sq = diff.lenSq(),
            .center = center,
            .elevation = elev,
            .slope = slope,
            .tangent = tan,
            .right = right,
            .on_asphalt = abs_lat <= ROAD_HALF_WIDTH,
            .in_gutter = abs_lat > ROAD_HALF_WIDTH and abs_lat <= (ROAD_HALF_WIDTH + GUTTER_WIDTH),
            .hit_wall = hit_wall,
            .wall_normal = wall_normal,
            .penetration = penetration,
            .progress = @as(f32, @floatFromInt(best_idx)) / @as(f32, @floatFromInt(TRACK_SAMPLES - 1)),
        };
    }

    pub fn query(self: *const Track, x: f32, z: f32) TrackQuery {
        return self.queryNear(x, z, null);
    }

    pub fn clipZoneWorldPos(self: *const Track, zone_idx: usize) struct { pos: Vec2, y: f32 } {
        const cz = self.clip_zones[zone_idx];
        const pt = self.points[cz.sample_idx % TRACK_SAMPLES];
        return .{
            .pos = pt.pos.add(pt.right.scale(cz.side * ROAD_HALF_WIDTH)),
            .y = pt.y,
        };
    }
};

fn catmullRom(p0: Vec2, p1: Vec2, p2: Vec2, p3: Vec2, t: f32) Vec2 {
    const t2 = t * t;
    const t3 = t2 * t;
    const x = 0.5 * ((2.0 * p1.x) +
        (-p0.x + p2.x) * t +
        (2.0 * p0.x - 5.0 * p1.x + 4.0 * p2.x - p3.x) * t2 +
        (-p0.x + 3.0 * p1.x - 3.0 * p2.x + p3.x) * t3);
    const y = 0.5 * ((2.0 * p1.y) +
        (-p0.y + p2.y) * t +
        (2.0 * p0.y - 5.0 * p1.y + 4.0 * p2.y - p3.y) * t2 +
        (-p0.y + 3.0 * p1.y - 3.0 * p2.y + p3.y) * t3);
    return Vec2.init(x, y);
}

test "Mount Haruna touge integrity, length, elevation & zero self-overlap" {
    const tr = Track.init();
    try std.testing.expect(tr.total_length > 2000.0);
    // Summit is higher than base
    try std.testing.expect(tr.points[0].y > tr.points[TRACK_SAMPLES - 1].y + 50.0);

    // Ensure non-adjacent road sections stay cleanly separated (> 20m) so roads never overlap/flicker!
    for (0..TRACK_SAMPLES) |i| {
        if (i + 24 >= TRACK_SAMPLES) continue;
        for (i + 24..TRACK_SAMPLES) |j| {
            const d = tr.points[i].pos.sub(tr.points[j].pos).len();
            try std.testing.expect(d > 20.0);
        }
    }

    const dh = tr.startPose(.downhill);
    const qd = tr.queryNear(dh.x, dh.z, dh.seg);
    try std.testing.expect(qd.on_asphalt);
    try std.testing.expect(!qd.hit_wall);

    const uh = tr.startPose(.uphill);
    const qu = tr.queryNear(uh.x, uh.z, uh.seg);
    try std.testing.expect(qu.on_asphalt);
    try std.testing.expect(!qu.hit_wall);
}
