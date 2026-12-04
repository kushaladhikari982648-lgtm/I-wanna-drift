const math = @import("math.zig");

pub const CarId = enum(u8) {
    s15_vipera = 0,
    s13_kaze = 1,

    pub const COUNT: usize = 2;
};

pub const ColorRGB = struct {
    r: f32,
    g: f32,
    b: f32,
};

pub const CarSpec = struct {
    id: CarId,
    name: []const u8,
    short_name: []const u8,
    tagline: []const u8,
    engine_code: []const u8,

    // Dimensions (meters)
    mass_kg: f32,
    wheelbase: f32,
    front_axle_dist: f32, // distance from CG to front axle (lf)
    rear_axle_dist: f32, // distance from CG to rear axle (lr)
    track_width: f32,
    cg_height: f32,
    wheel_radius: f32,
    length: f32,
    width: f32,
    yaw_inertia: f32,

    // Engine & Turbo
    idle_rpm: f32,
    redline_rpm: f32,
    peak_torque_nm: f32,
    peak_torque_rpm: f32,
    max_boost_bar: f32,
    turbo_spool_rate: f32,
    engine_brake_nm: f32,
    horsepower_display: u16,

    // Transmission
    num_gears: u8,
    gear_ratios: [6]f32,
    reverse_ratio: f32,
    final_drive: f32,

    // Steering & Drift Dynamics
    max_steer_deg: f32,
    steer_speed: f32,
    self_align_strength: f32,
    front_grip: f32, // Pacejka peak mu front
    rear_grip: f32, // Pacejka peak mu rear (drift compound)
    front_stiffness: f32, // Pacejka B front
    rear_stiffness: f32, // Pacejka B rear
    brake_force_n: f32,
    handbrake_lock_rate: f32,

    // Visual Styling (FR-Legends low-poly palette)
    body_primary: ColorRGB,
    body_secondary: ColorRGB,
    accent_color: ColorRGB,
    rim_color: ColorRGB,
    has_gt_wing: bool, // S15 Vipera has tall GT wing; S13 Kaze has classic ducktail
    is_boxy_chassis: bool, // S13 Kaze boxy notchback vs S15 Vipera sleek curved coupe
    stat_power: u8, // 0..100 for garage bars
    stat_angle: u8,
    stat_agility: u8,

    /// Realistic naturally-aspirated + turbocharged I4 torque curve (Nm).
    pub fn engineTorque(self: CarSpec, rpm: f32, boost_bar: f32) f32 {
        const norm = math.clamp((rpm - self.idle_rpm) / (self.redline_rpm - self.idle_rpm), 0.0, 1.0);
        // Base atmospheric torque curve: strong midrange, slight taper near redline
        const peak_norm = (self.peak_torque_rpm - self.idle_rpm) / (self.redline_rpm - self.idle_rpm);
        const dist = norm - peak_norm;
        const base_factor = math.clamp(0.68 + 0.34 * @exp(-(dist * dist) / 0.14) - 0.12 * norm * norm, 0.55, 1.04);
        // Turbocharger boost multiplier (SR20-style punch when spooling)
        const boost_mult = 1.0 + 0.38 * (boost_bar / @max(self.max_boost_bar, 0.1));
        return self.peak_torque_nm * base_factor * boost_mult;
    }
};

/// STRICTLY ONLY TWO CARS — renamed cleanly to avoid any copyright issues.
pub const CARS: [CarId.COUNT]CarSpec = .{
    // 1. Kuroda S15 Vipera (inspired by Silvia S15 Spec-R)
    .{
        .id = .s15_vipera,
        .name = "KURODA S15 VIPERA",
        .short_name = "S15 VIPERA",
        .tagline = "6-SPD TURBO SPEC-Z",
        .engine_code = "KR20-DET 2.0T",

        .mass_kg = 1240.0,
        .wheelbase = 2.525,
        .front_axle_dist = 1.18,
        .rear_axle_dist = 1.345,
        .track_width = 1.54,
        .cg_height = 0.45,
        .wheel_radius = 0.315,
        .length = 4.44,
        .width = 1.76,
        .yaw_inertia = 1780.0,

        .idle_rpm = 900.0,
        .redline_rpm = 7600.0,
        .peak_torque_nm = 305.0,
        .peak_torque_rpm = 5000.0,
        .max_boost_bar = 1.10,
        .turbo_spool_rate = 3.2,
        .engine_brake_nm = 58.0,
        .horsepower_display = 265,

        .num_gears = 6,
        .gear_ratios = .{ 3.55, 2.22, 1.56, 1.22, 1.00, 0.78 },
        .reverse_ratio = -3.35,
        .final_drive = 3.92,

        .max_steer_deg = 60.0,
        .steer_speed = 6.2,
        .self_align_strength = 4.4,
        .front_grip = 1.26,
        .rear_grip = 1.04,
        .front_stiffness = 7.8,
        .rear_stiffness = 6.1,
        .brake_force_n = 11800.0,
        .handbrake_lock_rate = 28.0,

        // Electric Cyan + Crimson JDM livery matching the I Wanna Drift logo!
        .body_primary = .{ .r = 0.09, .g = 0.78, .b = 0.92 },
        .body_secondary = .{ .r = 0.92, .g = 0.14, .b = 0.30 },
        .accent_color = .{ .r = 0.96, .g = 0.96, .b = 0.98 },
        .rim_color = .{ .r = 0.92, .g = 0.93, .b = 0.96 },
        .has_gt_wing = true,
        .is_boxy_chassis = false,
        .stat_power = 90,
        .stat_angle = 88,
        .stat_agility = 84,
    },

    // 2. Kuroda S13 Kaze (inspired by Silvia S13)
    .{
        .id = .s13_kaze,
        .name = "KURODA S13 KAZE",
        .short_name = "S13 KAZE",
        .tagline = "5-SPD LIGHTWEIGHT TOUGE",
        .engine_code = "KR18-DET 1.9T",

        .mass_kg = 1125.0,
        .wheelbase = 2.475,
        .front_axle_dist = 1.16,
        .rear_axle_dist = 1.315,
        .track_width = 1.50,
        .cg_height = 0.44,
        .wheel_radius = 0.305,
        .length = 4.42,
        .width = 1.72,
        .yaw_inertia = 1560.0,

        .idle_rpm = 850.0,
        .redline_rpm = 7200.0,
        .peak_torque_nm = 278.0,
        .peak_torque_rpm = 4500.0,
        .max_boost_bar = 0.95,
        .turbo_spool_rate = 3.8,
        .engine_brake_nm = 52.0,
        .horsepower_display = 230,

        .num_gears = 5,
        .gear_ratios = .{ 3.32, 1.96, 1.34, 1.00, 0.76, 0.76 },
        .reverse_ratio = -3.38,
        .final_drive = 4.10,

        .max_steer_deg = 62.0,
        .steer_speed = 6.8,
        .self_align_strength = 4.7,
        .front_grip = 1.24,
        .rear_grip = 0.99,
        .front_stiffness = 7.4,
        .rear_stiffness = 5.6,
        .brake_force_n = 10900.0,
        .handbrake_lock_rate = 30.0,

        // Classic JDM Two-Tone Seafoam Jade over Gunmetal Slate + Gold Rims!
        .body_primary = .{ .r = 0.34, .g = 0.80, .b = 0.66 },
        .body_secondary = .{ .r = 0.22, .g = 0.25, .b = 0.31 },
        .accent_color = .{ .r = 0.96, .g = 0.76, .b = 0.22 },
        .rim_color = .{ .r = 0.90, .g = 0.74, .b = 0.26 },
        .has_gt_wing = false,
        .is_boxy_chassis = true,
        .stat_power = 78,
        .stat_angle = 95,
        .stat_agility = 94,
    },
};

pub fn getCar(id: CarId) CarSpec {
    return CARS[@intFromEnum(id)];
}
