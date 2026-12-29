//! Focus decisions for one dialog. The host owns each dialog's opener.
const std = @import("std");

pub const Dialog = struct {
    pub const Key = @import("browser_keyboard.zig").Keyboard.Key;
    pub const Event = enum(u32) { open, focus_in, key, close };
    pub const Position = enum(u32) { outside, first, last, single, inside };
    pub const Command = enum(u32) {
        native = 0,
        first = 1,
        last = 2,
        container = 3,
        dismiss = 4,
        remember = 5,
        restore = 6,
        forget = 7,
    };

    /// Describe the active trap only. A remembered opener can become
    /// unavailable while the dialog is open, so recheck it on close.
    pub const Observation = struct {
        event: Event,
        key: Key = .{ .key = "" },
        current: Position = .outside,
        has_items: bool = false,
        remembered: bool = false,
        can_restore: bool = false,
        related_outside: bool = false,
    };

    /// Escape requests dismissal. Only a subsequent close releases the
    /// opener, allowing the application to keep its dialog open.
    pub fn decide(input: Observation) Command {
        switch (input.event) {
            .open => return if (input.has_items) .first else .container,
            .focus_in => return if (input.related_outside and !input.remembered) .remember else .native,
            .close => return if (input.remembered and input.can_restore) .restore else .forget,
            .key => {},
        }
        const key = input.key;
        if (key.composing or key.prevented or key.ctrl or key.meta or key.alt) return .native;
        if (std.mem.eql(u8, key.key, "Escape")) return .dismiss;
        if (!std.mem.eql(u8, key.key, "Tab")) return .native;
        if (!input.has_items) return .container;
        return switch (input.current) {
            .outside, .single => if (key.shift) .last else .first,
            .first => if (key.shift) .last else .native,
            .last => if (key.shift) .native else .first,
            .inside => .native,
        };
    }
};

test "dialog entry, capture and restoration use the current trap's opener" {
    const decide = Dialog.decide;
    const expect = std.testing.expect;
    try expect(decide(.{ .event = .open }) == .container);
    try expect(decide(.{ .event = .open, .has_items = true }) == .first);
    try expect(decide(.{ .event = .focus_in }) == .native);
    try expect(decide(.{ .event = .focus_in, .related_outside = true }) == .remember);
    try expect(decide(.{ .event = .focus_in, .related_outside = true, .remembered = true }) == .native);
    try expect(decide(.{ .event = .close, .remembered = true, .can_restore = true }) == .restore);
    try expect(decide(.{ .event = .close, .remembered = true }) == .forget);
    try expect(decide(.{ .event = .close, .can_restore = true }) == .forget);
}

test "Tab wraps only at dialog boundaries, including single and empty traps" {
    const expect = std.testing.expectEqual;
    const positions = [_]Dialog.Position{ .outside, .first, .last, .single, .inside };
    const forward = [_]Dialog.Command{ .first, .native, .first, .first, .native };
    const backward = [_]Dialog.Command{ .last, .last, .native, .last, .native };
    for (positions, forward, backward) |position, next, previous| {
        var input = Dialog.Observation{
            .event = .key,
            .key = .{ .key = "Tab", .editing = true },
            .current = position,
            .has_items = true,
        };
        try expect(next, Dialog.decide(input));
        input.key.shift = true;
        try expect(previous, Dialog.decide(input));
        input.has_items = false;
        try expect(Dialog.Command.container, Dialog.decide(input));
    }
}

test "dialog Escape requests dismissal and unrelated or consumed keys remain native" {
    try std.testing.expect(Dialog.decide(.{ .event = .key, .key = .{ .key = "Escape", .editing = true } }) == .dismiss);
    for ([_]Dialog.Key{
        .{ .key = "" },
        .{ .key = "Enter" },
        .{ .key = "Escape", .composing = true },
        .{ .key = "Escape", .prevented = true },
        .{ .key = "Tab", .ctrl = true },
        .{ .key = "Tab", .alt = true },
        .{ .key = "Tab", .meta = true },
    }) |key| try std.testing.expect(Dialog.decide(.{ .event = .key, .key = key }) == .native);
}
