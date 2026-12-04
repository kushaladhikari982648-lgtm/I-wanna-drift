const std = @import("std");
const math = @import("math.zig");
const Vec2 = math.Vec2;

pub const TRACK_SAMPLES: usize = 240;
pub const ROAD_HALF_WIDTH: f32 = 8.2; // 16.4m wide drift circuit
pub const CURB_WIDTH: f32 = 1.1;
pub const WALL_HALF_WIDTH: f32 = 11.8; // generous outer-zone drift room

pub const TrackPoint = struct {
    pos: Vec2, // (x, z) on ground plane
    tangent: Vec2, // unit forward direction along track
    right: Vec2, // unit right normal (+right = outside/right of travel)
    curvature: f32, // signed curvature (for apex curb placement & clip zones)
    dist_along: f32, // cumulative arc length from start
};

pub const TrackQuery = struct {
    segment_idx: usize,
    lateral_offset: f32, // signed distance along `right` vector
    dist_sq: f32,
    center: Vec2,
    tangent: Vec2,
    right: Vec2,
    on_asphalt: bool,
    on_curb: bool,
    hit_wall: bool,
    wall_normal: Vec2, // points back into the track
    penetration: f32,
};

pub const ClipZone = struct {
    sample_idx: usize,
    side: f32, // -1 = left/inner, +1 = right/outer
    radius: f32,
};

pub const Track = struct {
    points: [TRACK_SAMPLES]TrackPoint,
    total_length: f32,
    clip_zones: [5]ClipZone,

    pub fn init() Track {
        // Control points carefully laid out as a smooth, non-self-intersecting
        // Japanese drift circuit (inspired by Ebisu Minami / Nikko Circuit).
        // Start/Finish is near index 0 heading +Z.
        const ctrl = [_]Vec2{
            Vec2.init(0.0, -55.0), // 0: Start straight entry
            Vec2.init(0.0, 10.0), // 1: Start/Finish line
            Vec2.init(4.0, 72.0), // 2: High-speed entry into Corner 1
            Vec2.init(42.0, 108.0), // 3: Sakura Sweep apex
            Vec2.init(92.0, 82.0), // 4: Sakura Sweep exit (wall-tap zone)
            Vec2.init(96.0, 26.0), // 5: Entry into S-Bend
            Vec2.init(56.0, -6.0), // 6: Left flick apex
            Vec2.init(104.0, -48.0), // 7: Right sweep wide
            Vec2.init(90.0, -108.0), // 8: Kaze Hairpin apex
            Vec2.init(34.0, -118.0), // 9: Back sweeper entry
            Vec2.init(-4.0, -96.0), // 10: Final corner exit onto straight
        };

        var t: Track = undefined;
        const n_ctrl = ctrl.len;

        // Sample Catmull-Rom closed spline
        for (0..TRACK_SAMPLES) |i| {
            const u_total = (@as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(TRACK_SAMPLES))) * @as(f32, @floatFromInt(n_ctrl));
            const seg = @as(usize, @intFromFloat(@floor(u_total))) % n_ctrl;
            const u = u_total - @floor(u_total);

            const p0 = ctrl[(seg + n_ctrl - 1) % n_ctrl];
            const p1 = ctrl[seg];
            const p2 = ctrl[(seg + 1) % n_ctrl];
            const p3 = ctrl[(seg + 2) % n_ctrl];

            t.points[i].pos = catmullRom(p0, p1, p2, p3, u);
        }

        // Compute tangents, right normals, arc length, and curvature
        var accum_dist: f32 = 0.0;
        for (0..TRACK_SAMPLES) |i| {
            const prev = t.points[(i + TRACK_SAMPLES - 1) % TRACK_SAMPLES].pos;
            const curr = t.points[i].pos;
            const next = t.points[(i + 1) % TRACK_SAMPLES].pos;

            const tan = next.sub(prev).norm();
            // Right-hand coordinate system: X right, Y up, Z forward -> right = (-tan.z, tan.x) in XZ?
            // Wait: in OpenGL (X right, Y up, Z out of screen), forward along +Z has right along -X,
            // Wait: cross(tangent=(tx,0,tz), up=(0,1,0)) = (-tz, 0, tx).
            // So right vector in XZ plane is (-tan.y, tan.x) where Vec2.x = X, Vec2.y = Z!
            const right = Vec2.init(-tan.y, tan.x);

            t.points[i].tangent = tan;
            t.points[i].right = right;
            t.points[i].dist_along = accum_dist;
            accum_dist += next.sub(curr).len();
        }
        t.total_length = accum_dist;

        for (0..TRACK_SAMPLES) |i| {
            const t_prev = t.points[(i + TRACK_SAMPLES - 1) % TRACK_SAMPLES].tangent;
            const t_next = t.points[(i + 1) % TRACK_SAMPLES].tangent;
            const cross_y = t_prev.x * t_next.y - t_prev.y * t_next.x;
            t.points[i].curvature = cross_y;
        }

        // 5 Drift Clipping Zones placed at key sweeping apexes & outer zones
        t.clip_zones = .{
            .{ .sample_idx = 62, .side = 0.72, .radius = 6.0 }, // Sakura Sweep outer
            .{ .sample_idx = 112, .side = -0.68, .radius = 5.5 }, // S-bend inner left
            .{ .sample_idx = 148, .side = 0.75, .radius = 6.0 }, // S-bend outer right
            .{ .sample_idx = 182, .side = 0.72, .radius = 6.0 }, // Kaze Hairpin outer
            .{ .sample_idx = 218, .side = -0.65, .radius = 5.5 }, // Final corner apex
        };

        return t;
    }

    pub fn startPose(self: *const Track) struct { x: f32, z: f32, yaw: f32 } {
        const p = self.points[14];
        const yaw = std.math.atan2(p.tangent.x, p.tangent.y);
        return .{ .x = p.pos.x, .z = p.pos.y, .yaw = yaw };
    }

    /// Fast spatial query against all 240 track centerline samples.
    pub fn query(self: *const Track, x: f32, z: f32) TrackQuery {
        const pos = Vec2.init(x, z);
        var best_idx: usize = 0;
        var best_d2: f32 = 1e30;

        for (0..TRACK_SAMPLES) |i| {
            const d2 = pos.sub(self.points[i].pos).lenSq();
            if (d2 < best_d2) {
                best_d2 = d2;
                best_idx = i;
            }
        }

        // Refine projection onto best segment [best_idx, next]
        const p_a = self.points[best_idx];
        const next_idx = (best_idx + 1) % TRACK_SAMPLES;
        const prev_idx = (best_idx + TRACK_SAMPLES - 1) % TRACK_SAMPLES;

        const seg_next = self.points[next_idx].pos.sub(p_a.pos);
        const seg_prev = p_a.pos.sub(self.points[prev_idx].pos);

        var center = p_a.pos;
        var tan = p_a.tangent;
        var right = p_a.right;

        const rel = pos.sub(p_a.pos);
        const proj_fwd = rel.dot(seg_next);
        if (proj_fwd > 0.0) {
            const t = math.clamp(proj_fwd / @max(seg_next.lenSq(), 1e-5), 0.0, 1.0);
            center = p_a.pos.add(seg_next.scale(t));
            tan = p_a.tangent.scale(1.0 - t).add(self.points[next_idx].tangent.scale(t)).norm();
            right = Vec2.init(-tan.y, tan.x);
        } else {
            const proj_back = rel.dot(seg_prev);
            if (proj_back < 0.0) {
                const t = math.clamp(-proj_back / @max(seg_prev.lenSq(), 1e-5), 0.0, 1.0);
                center = p_a.pos.sub(seg_prev.scale(t));
                tan = p_a.tangent.scale(1.0 - t).add(self.points[prev_idx].tangent.scale(t)).norm();
                right = Vec2.init(-tan.y, tan.x);
            }
        }

        const diff = pos.sub(center);
        const lat = diff.dot(right);
        const abs_lat = @abs(lat);

        const hit_wall = abs_lat > (WALL_HALF_WIDTH - 1.05);
        const wall_normal = if (lat >= 0.0) right.scale(-1.0) else right;
        const penetration = if (hit_wall) abs_lat - (WALL_HALF_WIDTH - 1.05) else 0.0;

        return .{
            .segment_idx = best_idx,
            .lateral_offset = lat,
            .dist_sq = diff.lenSq(),
            .center = center,
            .tangent = tan,
            .right = right,
            .on_asphalt = abs_lat <= ROAD_HALF_WIDTH,
            .on_curb = abs_lat > ROAD_HALF_WIDTH and abs_lat <= (ROAD_HALF_WIDTH + CURB_WIDTH),
            .hit_wall = hit_wall,
            .wall_normal = wall_normal,
            .penetration = penetration,
        };
    }

    pub fn clipZoneWorldPos(self: *const Track, zone_idx: usize) Vec2 {
        const cz = self.clip_zones[zone_idx];
        const pt = self.points[cz.sample_idx % TRACK_SAMPLES];
        return pt.pos.add(pt.right.scale(cz.side * ROAD_HALF_WIDTH));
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

test "track loop integrity and no self-overlap" {
    const tr = Track.init();
    try std.testing.expect(tr.total_length > 450.0);
    // Check that non-adjacent samples stay comfortably separated (> 16m)
    for (0..TRACK_SAMPLES) |i| {
        if (i + 20 >= TRACK_SAMPLES) continue;
        for (i + 20..TRACK_SAMPLES) |j| {
            const wrap_dist = TRACK_SAMPLES - (j - i);
            if (wrap_dist < 20) continue;
            const d = tr.points[i].pos.sub(tr.points[j].pos).len();
            try std.testing.expect(d > 16.0);
        }
    }
    const sp = tr.startPose();
    const q = tr.query(sp.x, sp.z);
    try std.testing.expect(q.on_asphalt);
    try std.testing.expect(!q.hit_wall);
}
