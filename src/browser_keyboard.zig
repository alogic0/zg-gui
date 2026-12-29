//! Stateless decisions for delegated shortcuts and roving tabindex.
const std = @import("std");

pub const Keyboard = struct {
    pub const max_key_bytes = 64;
    pub const max_declaration_bytes = 1024;

    /// All strings are borrowed for the call. The host supplies actual
    /// KeyboardEvent.key values and the editability of the event target.
    pub const Key = struct {
        key: []const u8,
        ctrl: bool = false,
        meta: bool = false,
        alt: bool = false,
        shift: bool = false,
        composing: bool = false,
        prevented: bool = false,
        editing: bool = false,

        fn usable(self: Key) bool {
            if (self.composing or self.prevented or self.key.len == 0 or self.key.len > max_key_bytes) return false;
            for (self.key) |byte| if (std.ascii.isControl(byte)) return false;
            return std.unicode.utf8ValidateSlice(self.key);
        }
    };

    pub const Match = struct { event: Key, declaration: []const u8 };
    pub const Roving = struct {
        event: Key,
        orientation: []const u8 = "",
        count: u32,
        current: ?u32 = null,
    };

    const equal = std.ascii.eqlIgnoreCase;

    fn space(key: []const u8) bool {
        return equal(key, " ") or equal(key, "space") or equal(key, "spacebar");
    }

    // Consume each held modifier at most once. A final '+' is a key,
    // including in a chord such as "ctrl++".
    fn chord(event: Key, declaration: []const u8) bool {
        var primary = event.ctrl or event.meta;
        var alt = event.alt;
        var shift = event.shift;
        var key = std.mem.trim(u8, declaration, &std.ascii.whitespace);
        while (key.len > 1) {
            const part, const rest = std.mem.cutScalar(u8, key, '+') orelse break;
            const modifier = std.mem.trim(u8, part, &std.ascii.whitespace);
            if (primary and (equal(modifier, "ctrl") or equal(modifier, "meta"))) {
                primary = false;
            } else if (alt and equal(modifier, "alt")) {
                alt = false;
            } else if (shift and equal(modifier, "shift")) {
                shift = false;
            } else return false;
            key = std.mem.trim(u8, rest, &std.ascii.whitespace);
        }
        if (primary or alt or shift or key.len == 0) return false;
        return equal(key, event.key) or (space(key) and space(event.key));
    }

    /// Match any comma-separated shortcut. Plain typing and Shift alone
    /// belong to the editor. Escape is also available while editing.
    pub fn matches(input: Match) bool {
        const event = input.event;
        if (!event.usable() or input.declaration.len > max_declaration_bytes) return false;
        if (event.editing and !event.ctrl and !event.meta and !event.alt and !equal(event.key, "Escape")) return false;
        if (!std.unicode.utf8ValidateSlice(input.declaration)) return false;
        var shortcuts = std.mem.splitScalar(u8, input.declaration, ',');
        while (shortcuts.next()) |shortcut| if (chord(event, shortcut)) return true;
        return false;
    }

    /// Return a zero-based destination among eligible items. A null result
    /// leaves the event to the browser. A null current index means focus
    /// is outside the items, so navigation starts at the appropriate end.
    pub fn rove(input: Roving) ?u32 {
        const event = input.event;
        if (!event.usable() or event.editing or event.ctrl or event.meta or event.alt or event.shift) return null;
        if (input.count == 0 or (input.current != null and input.current.? >= input.count)) return null;
        const horizontal = input.orientation.len == 0 or equal(input.orientation, "horizontal");
        if (!horizontal and !equal(input.orientation, "vertical")) return null;
        const last = input.count - 1;
        if (equal(event.key, "Home")) return 0;
        if (equal(event.key, "End")) return last;
        if (equal(event.key, if (horizontal) "ArrowRight" else "ArrowDown")) {
            const current = input.current orelse return 0;
            return if (current == last) 0 else current + 1;
        }
        if (equal(event.key, if (horizontal) "ArrowLeft" else "ArrowUp")) {
            const current = input.current orelse return last;
            return if (current == 0) last else current - 1;
        }
        return null;
    }
};

test "shortcuts distinguish shifted letters and accept platform and space aliases" {
    const match = Keyboard.matches;
    const expect = std.testing.expect;
    const shifted = Keyboard.Key{ .key = "K", .ctrl = true, .shift = true };
    try expect(!match(.{ .event = shifted, .declaration = "ctrl+k" }));
    try expect(match(.{ .event = shifted, .declaration = " F1, Ctrl+Shift+K " }));
    try expect(match(.{ .event = shifted, .declaration = "shift + meta + k" }));
    try expect(match(.{ .event = .{ .key = "k", .meta = true }, .declaration = "CTRL+K" }));
    try expect(!match(.{ .event = .{ .key = "k", .ctrl = true }, .declaration = "ctrl+shift+k" }));
    try expect(match(.{ .event = .{ .key = "+", .ctrl = true }, .declaration = "ctrl++" }));
    try expect(match(.{ .event = .{ .key = " " }, .declaration = "Spacebar" }));
    try expect(match(.{ .event = .{ .key = "Spacebar" }, .declaration = "space" }));
    try expect(match(.{ .event = .{ .key = "λ" }, .declaration = "λ" }));
}

test "editing, cancellation, malformed and oversized shortcut observations" {
    const match = Keyboard.matches;
    const expect = std.testing.expect;
    try expect(!match(.{ .event = .{ .key = "a", .editing = true }, .declaration = "a" }));
    try expect(!match(.{ .event = .{ .key = "A", .shift = true, .editing = true }, .declaration = "shift+a" }));
    try expect(match(.{ .event = .{ .key = "Escape", .editing = true }, .declaration = "escape" }));
    try expect(match(.{ .event = .{ .key = "n", .editing = true, .alt = true }, .declaration = "alt+n" }));
    try expect(!match(.{ .event = .{ .key = "k", .composing = true, .ctrl = true }, .declaration = "ctrl+k" }));
    try expect(!match(.{ .event = .{ .key = "k", .prevented = true }, .declaration = "k" }));
    for ([_][]const u8{ "", "ctrl+", "ctrl+meta+k", "ctrl+ctrl+k", "super+k", "ctrl+alt+k", "ctrl+k,\xff" }) |declaration| {
        try expect(!match(.{ .event = .{ .key = "k", .ctrl = true }, .declaration = declaration }));
    }
    const long: [Keyboard.max_key_bytes + 1]u8 = @splat('k');
    for ([_][]const u8{ "", "\xff", "bad\x00key", &long }) |key| {
        try expect(!match(.{ .event = .{ .key = key }, .declaration = key }));
    }
    const limit = "k," ++ @as([Keyboard.max_declaration_bytes - 2]u8, @splat('x'));
    try expect(match(.{ .event = .{ .key = "k" }, .declaration = limit }));
    try expect(!match(.{ .event = .{ .key = "k" }, .declaration = limit ++ "x" }));
}

test "roving focus wraps on the configured axis and rejects invalid observations" {
    const rove = Keyboard.rove;
    const expect = std.testing.expect;
    const right = Keyboard.Key{ .key = "ArrowRight" };
    try expect(rove(.{ .event = right, .count = 3, .current = 1 }) == 2);
    try expect(rove(.{ .event = right, .count = 3, .current = 2 }) == 0);
    try expect(rove(.{ .event = .{ .key = "ArrowLeft" }, .count = 3, .current = 0 }) == 2);
    try expect(rove(.{ .event = .{ .key = "ArrowUp" }, .orientation = "vertical", .count = 3 }) == 2);
    try expect(rove(.{ .event = .{ .key = "ArrowDown" }, .orientation = "vertical", .count = 3 }) == 0);
    try expect(rove(.{ .event = .{ .key = "Home" }, .count = 3, .current = 2 }) == 0);
    try expect(rove(.{ .event = .{ .key = "End" }, .count = 3, .current = 0 }) == 2);
    try expect(rove(.{ .event = right, .count = 1, .current = 0 }) == 0);
    const max = std.math.maxInt(u32);
    try expect(rove(.{ .event = right, .count = max, .current = max - 1 }) == 0);
    try expect(rove(.{ .event = right, .count = 0 }) == null);
    try expect(rove(.{ .event = right, .count = 3, .current = 3 }) == null);
    try expect(rove(.{ .event = right, .count = 3, .orientation = "vertical" }) == null);
    try expect(rove(.{ .event = right, .count = 3, .orientation = "diagonal" }) == null);
    for ([_]Keyboard.Key{
        .{ .key = "Tab" },
        .{ .key = "ArrowDown" },
        .{ .key = "Home", .composing = true },
        .{ .key = "Home", .editing = true },
        .{ .key = "Home", .prevented = true },
        .{ .key = "End", .shift = true },
        .{ .key = "ArrowRight", .ctrl = true },
    }) |event| try expect(rove(.{ .event = event, .count = 2 }) == null);
}
