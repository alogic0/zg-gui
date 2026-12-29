//! Shared parsing and size selection for observed content boxes.
const std = @import("std");

pub const Breakpoints = struct {
    pub const max_declaration_bytes = 1024;
    pub const Threshold = struct { name: []const u8, width: f64 };
    lower: Threshold,
    upper: ?Threshold = null,

    const whitespace = " \t\r\n";

    // Parse unsigned decimal CSS pixels. The bounded significand fits
    // exactly in f64, so only the final division can round.
    fn pixels(raw: []const u8) error{InvalidDeclaration}!f64 {
        if (raw.len == 0 or raw[0] == '.' or raw[raw.len - 1] == '.') return error.InvalidDeclaration;
        var fraction = false;
        var scale: u64 = 1;
        var value: u64 = 0;
        for (raw) |byte| {
            if (byte == '.' and !fraction) {
                fraction = true;
                continue;
            }
            if (!std.ascii.isDigit(byte)) return error.InvalidDeclaration;
            if (fraction) {
                if (scale == 1_000_000) return error.InvalidDeclaration;
                scale *= 10;
            }
            value = value * 10 + (byte - '0');
            if (value > std.math.maxInt(u32) * scale) return error.InvalidDeclaration;
        }
        return @as(f64, @floatFromInt(value)) / @as(f64, @floatFromInt(scale));
    }

    fn threshold(part: []const u8) error{InvalidDeclaration}!Threshold {
        const label, const raw = std.mem.cutScalar(u8, part, ':') orelse return error.InvalidDeclaration;
        const name = std.mem.trim(u8, label, whitespace);
        if (name.len == 0 or !(std.ascii.isAlphabetic(name[0]) or name[0] == '_')) return error.InvalidDeclaration;
        for (name[1..]) |byte| {
            if (!std.ascii.isAlphanumeric(byte) and byte != '-' and byte != '_') return error.InvalidDeclaration;
        }
        return .{ .name = name, .width = try pixels(std.mem.trim(u8, raw, whitespace)) };
    }

    /// Borrow category names from the declaration. Either order is valid.
    pub fn parse(spec: []const u8) error{InvalidDeclaration}!Breakpoints {
        if (spec.len > max_declaration_bytes) return error.InvalidDeclaration;
        var parts = std.mem.splitScalar(u8, spec, ',');
        const a = try threshold(parts.first());
        const b = try threshold(parts.next() orelse return .{ .lower = a });
        if (parts.next() != null or a.width == b.width or std.mem.eql(u8, a.name, b.name))
            return error.InvalidDeclaration;
        return if (a.width < b.width) .{ .lower = a, .upper = b } else .{ .lower = b, .upper = a };
    }

    /// Return a borrowed category name or the static label "standard".
    pub fn at(self: Breakpoints, width: f64) error{InvalidWidth}![]const u8 {
        if (!std.math.isFinite(width) or width < 0) return error.InvalidWidth;
        if (width < self.lower.width) return self.lower.name;
        if (self.upper) |upper| if (width >= upper.width) return upper.name;
        return "standard";
    }

    pub fn choose(spec: []const u8, width: f64) error{ InvalidDeclaration, InvalidWidth }![]const u8 {
        return (try parse(spec)).at(width);
    }
};

test "size observations keep fractional widths and use half-open ranges in either order" {
    for ([_][]const u8{ "compact:400.5,expanded:800", " expanded : 800.0, compact:400.50 " }) |spec| {
        const parsed = try Breakpoints.parse(spec);
        try std.testing.expectEqualStrings("compact", try parsed.at(0));
        try std.testing.expectEqualStrings("compact", try parsed.at(400.49));
        try std.testing.expectEqualStrings("standard", try parsed.at(400.5));
        try std.testing.expectEqualStrings("standard", try parsed.at(799.999));
        try std.testing.expectEqualStrings("expanded", try parsed.at(800));
    }
    const one = "small-card:0.1";
    try std.testing.expectEqualStrings("small-card", try Breakpoints.choose(one, 0.099));
    try std.testing.expectEqualStrings("standard", try Breakpoints.choose(one, 0.1));
    try std.testing.expectEqualStrings("standard", try Breakpoints.choose(one, 99999));
    try std.testing.expectEqualStrings("standard", try Breakpoints.choose("a:4294967295.000000", 4294967295));
}

test "size declarations reject malformed or ambiguous names, thresholds and lengths" {
    for ([_][]const u8{
        "",      " ",     "a",        "a:",          ":1",             "a:b",
        "a:1px", "a:1e2", "a:1:2",    "a:-1",        "a:NaN",          "a:Infinity",
        "a:1.",  "a:.1",  "a:1..2",   "a:1.0000001", "a:4294967295.1", "a:4294967296",
        "a:1,",  ",a:1",  "a:1,,b:2", "a:1,a:2",     "a:1,b:1.0",      "a:1,b:2,c:3",
        "a b:1", "a\":2", "\xff:7",
    }) |spec| try std.testing.expectError(error.InvalidDeclaration, Breakpoints.choose(spec, 0));
    const limit = @as([Breakpoints.max_declaration_bytes - 2]u8, @splat('a')) ++ ":1";
    try std.testing.expectEqual(Breakpoints.max_declaration_bytes - 2, (try Breakpoints.choose(limit, 0)).len);
    try std.testing.expectError(error.InvalidDeclaration, Breakpoints.choose(limit ++ " ", 0));
    for ([_]f64{ -0.1, std.math.nan(f64), std.math.inf(f64), -std.math.inf(f64) }) |width|
        try std.testing.expectError(error.InvalidWidth, Breakpoints.choose("compact:400", width));
}
