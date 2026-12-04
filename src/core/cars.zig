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

    // Transmission (exact physical speed limits per gear!)
    num_gears: u8,
    gear_ratios: [6]f32,
    reverse_ratio: f32,
    final_drive: f32,

    // Steering & Drift Dynamics
    max_steer_deg: f32,
    steer_speed: f32,
    self_align_strength: f32,
    front_grip: f32, // Pacejka peak mu front (grippy semi-slick)
    rear_grip: f32, // Pacejka static peak mu rear (planted until brake/e-brake/spin breaks traction!)
    rear_drift_mu: f32, // Kinetic sliding mu once rear traction breaks
    front_stiffness: f32, // Pacejka B front
    rear_stiffness: f32, // Pacejka B rear
    brake_force_n: f32,
    handbrake_lock_rate: f32,

    // Visual Styling (FR-Legends palette)
    body_primary: ColorRGB,
    body_secondary: ColorRGB,
    accent_color: ColorRGB,
    rim_color: ColorRGB,
    has_gt_wing: bool,
    is_boxy_chassis: bool,
    stat_power: u8,
    stat_angle: u8,
    stat_agility: u8,

    /// Realistic turbocharged I4 torque curve (Nm):
    /// Weak when bogged down below 2500 RPM (making gear choice genuinely matter!),
    /// explosive punch in the 4000-7400 RPM turbo powerband!
    pub fn engineTorque(self: CarSpec, rpm: f32, boost_bar: f32) f32 {
        const norm = math.clamp((rpm - self.idle_rpm) / (self.redline_rpm - self.idle_rpm), 0.0, 1.0);
        // Low-RPM bog factor: below ~25% RPM range, engine has genuinely less torque!
        const low_rpm_curve = math.smoothstep(0.0, 0.34, norm);
        const peak_norm = (self.peak_torque_rpm - self.idle_rpm) / (self.redline_rpm - self.idle_rpm);
        const dist = norm - peak_norm;
        const cam_curve = 0.42 + 0.34 * low_rpm_curve + 0.32 * @exp(-(dist * dist) / 0.13) - 0.14 * norm * norm;
        const base_factor = math.clamp(cam_curve, 0.34, 1.05);
        // Real turbocharger boost punch (up to +52% torque at full boost!)
        const boost_mult = 1.0 + 0.52 * (boost_bar / @max(self.max_boost_bar, 0.1));
        return self.peak_torque_nm * base_factor * boost_mult;
    }

    /// Physical maximum road speed (m/s) for a given gear at redline RPM.
    pub fn maxSpeedForGear(self: CarSpec, gear: i8) f32 {
        if (gear == 0) return 0.0;
        const ratio = if (gear < 0)
            @abs(self.reverse_ratio)
        else
            self.gear_ratios[@min(@as(usize, @intCast(gear - 1)), 5)];
        const total = @max(ratio * self.final_drive, 0.5);
        const max_wheel_omega = (self.redline_rpm * math.TAU / 60.0) / total;
        return max_wheel_omega * self.wheel_radius;
    }
};

/// STRICTLY ONLY TWO CARS — renamed cleanly to avoid any copyright issues.
pub const CARS: [CarId.COUNT]CarSpec = .{
    // 1. Kuroda S15 Vipera (Stage-2 Touge Spec, 6-Speed Close-Ratio)
    // Gear redline ceilings: 1st ~65, 2nd ~103, 3rd ~149, 4th ~193, 5th ~240, 6th ~265+ km/h
    .{
        .id = .s15_vipera,
        .name = "KURODA S15 VIPERA",
        .short_name = "S15 VIPERA",
        .tagline = "6-SPD TURBO SPEC-Z",
        .engine_code = "KR20-DET 2.0T",

        .mass_kg = 1230.0,
        .wheelbase = 2.525,
        .front_axle_dist = 1.18,
        .rear_axle_dist = 1.345,
        .track_width = 1.54,
        .cg_height = 0.48,
        .wheel_radius = 0.315,
        .length = 4.44,
        .width = 1.76,
        .yaw_inertia = 1760.0,

        .idle_rpm = 950.0,
        .redline_rpm = 7800.0,
        .peak_torque_nm = 385.0,
        .peak_torque_rpm = 5200.0,
        .max_boost_bar = 1.40,
        .turbo_spool_rate = 4.2,
        .engine_brake_nm = 85.0,
        .horsepower_display = 420,

        .num_gears = 6,
        .gear_ratios = .{ 3.62, 2.28, 1.58, 1.22, 0.98, 0.82 },
        .reverse_ratio = -3.45,
        .final_drive = 3.92,

        .max_steer_deg = 62.0,
        .steer_speed = 6.6,
        .self_align_strength = 5.2,
        // Balanced grip chassis! Planted in normal corners until brake/e-brake/spin initiates drift!
        .front_grip = 1.24,
        .rear_grip = 1.28,
        .rear_drift_mu = 0.84,
        .front_stiffness = 7.6,
        .rear_stiffness = 7.9,
        .brake_force_n = 14800.0,
        .handbrake_lock_rate = 34.0,

        .body_primary = .{ .r = 0.09, .g = 0.78, .b = 0.92 },
        .body_secondary = .{ .r = 0.92, .g = 0.14, .b = 0.30 },
        .accent_color = .{ .r = 0.96, .g = 0.96, .b = 0.98 },
        .rim_color = .{ .r = 0.92, .g = 0.93, .b = 0.96 },
        .has_gt_wing = true,
        .is_boxy_chassis = false,
        .stat_power = 92,
        .stat_angle = 90,
        .stat_agility = 86,
    },

    // 2. Kuroda S13 Kaze (Lightweight 5-Speed Touge Drift Build)
    // Gear redline ceilings: 1st ~62, 2nd ~102, 3rd ~150, 4th ~198, 5th ~244 km/h
    .{
        .id = .s13_kaze,
        .name = "KURODA S13 KAZE",
        .short_name = "S13 KAZE",
        .tagline = "5-SPD LIGHTWEIGHT TOUGE",
        .engine_code = "KR18-DET 1.9T",

        .mass_kg = 1115.0,
        .wheelbase = 2.475,
        .front_axle_dist = 1.16,
        .rear_axle_dist = 1.315,
        .track_width = 1.50,
        .cg_height = 0.47,
        .wheel_radius = 0.305,
        .length = 4.42,
        .width = 1.72,
        .yaw_inertia = 1520.0,

        .idle_rpm = 900.0,
        .redline_rpm = 7500.0,
        .peak_torque_nm = 350.0,
        .peak_torque_rpm = 4800.0,
        .max_boost_bar = 1.25,
        .turbo_spool_rate = 4.6,
        .engine_brake_nm = 78.0,
        .horsepower_display = 375,

        .num_gears = 5,
        .gear_ratios = .{ 3.40, 2.06, 1.40, 1.06, 0.84, 0.84 },
        .reverse_ratio = -3.38,
        .final_drive = 4.08,

        .max_steer_deg = 64.0,
        .steer_speed = 7.2,
        .self_align_strength = 5.5,
        .front_grip = 1.23,
        .rear_grip = 1.25,
        .rear_drift_mu = 0.82,
        .front_stiffness = 7.4,
        .rear_stiffness = 7.6,
        .brake_force_n = 13800.0,
        .handbrake_lock_rate = 36.0,

        .body_primary = .{ .r = 0.34, .g = 0.80, .b = 0.66 },
        .body_secondary = .{ .r = 0.22, .g = 0.25, .b = 0.31 },
        .accent_color = .{ .r = 0.96, .g = 0.76, .b = 0.22 },
        .rim_color = .{ .r = 0.90, .g = 0.74, .b = 0.26 },
        .has_gt_wing = false,
        .is_boxy_chassis = true,
        .stat_power = 82,
        .stat_angle = 96,
        .stat_agility = 95,
    },
};

pub fn getCar(id: CarId) CarSpec {
    return CARS[@intFromEnum(id)];
}
