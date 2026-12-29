//! The page header must work before any application loads, including on Source.
const std = @import("std");

const Scheme = enum { light, dark };
const Presentation = struct {
    color: []const u8,
    label: []const u8,
    aria: []const u8,
    next: Scheme,
};

const preference = struct {
    key: []const u8 = "zg-gui.demo.theme",
    initial: Scheme = .light,
    choices: std.enums.EnumFieldStruct(Scheme, Presentation, null) = .{
        .light = .{ .color = "#f7f8fa", .label = "Dark theme", .aria = "Use dark theme", .next = .dark },
        .dark = .{ .color = "#171a23", .label = "Light theme", .aria = "Use light theme", .next = .light },
    },
}{};

pub const initial = @field(preference.choices, @tagName(preference.initial));

// Only static, HTML-safe values may be interpolated into the button or head.
comptime {
    for (std.enums.values(Scheme)) |scheme| {
        const p = @field(preference.choices, @tagName(scheme));
        for ([_][]const u8{ p.label, p.aria, p.color, @tagName(scheme), preference.key }) |value| {
            if (value.len == 0 or std.mem.indexOfAny(u8, value, "&<>\"'") != null)
                @compileError("Expected a nonempty plain theme attribute");
        }
    }
}

pub fn head(allocator: std.mem.Allocator) ![]const u8 {
    const data = try std.json.Stringify.valueAlloc(allocator, preference, .{});
    defer allocator.free(data);
    return std.fmt.allocPrint(allocator,
        \\<meta name="theme-color" content="{s}">
        \\  <script src="demo-theme.js?v=@version@" data-preference='{s}'></script>
    , .{ initial.color, data });
}

test "each appearance has a distinct, reversible action and a matching initial header" {
    inline for (std.enums.values(Scheme)) |scheme| {
        const p = @field(preference.choices, @tagName(scheme));
        const other = @field(preference.choices, @tagName(p.next));
        try std.testing.expect(p.next != scheme and other.next == scheme);
        try std.testing.expect(!std.mem.eql(u8, p.color, other.color));
        try std.testing.expect(std.ascii.findIgnoreCase(p.label, @tagName(p.next)) != null);
        try std.testing.expect(std.ascii.findIgnoreCase(p.aria, @tagName(p.next)) != null);
    }
    const markup = try head(std.testing.allocator);
    defer std.testing.allocator.free(markup);
    try std.testing.expect(std.mem.indexOf(u8, markup, "content=\"" ++ initial.color ++ "\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, markup, "\"initial\":\"light\"") != null);
}
