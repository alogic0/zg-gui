//! History decisions for a single browser window. The host retains live
//! history entries, route callbacks, offsets and the scheduled animation frame.
const std = @import("std");

pub const Navigation = struct {
    /// The browser resolves the URL. The caller owns route admission and
    /// cancellation after this check, including any unsaved-edit prompt.
    pub const Link = struct {
        primary: bool,
        cancelable: bool,
        http: bool,
        same_origin: bool,
        modified: bool = false,
        prevented: bool = false,
        targeted: bool = false,
        download: bool = false,
        credentials: bool = false,
        same_path_query: bool = false,
        fragment: bool = false,
    };

    pub fn linkCandidate(in: Link) bool {
        return in.primary and in.cancelable and in.http and in.same_origin and
            !in.modified and !in.prevented and !in.targeted and !in.download and
            !in.credentials and !(in.same_path_query and in.fragment);
    }

    pub fn linkWire(flags: u32) bool {
        if (flags > 0x7ff) return false;
        return linkCandidate(.{
            .primary = flags & 1 != 0,
            .cancelable = flags & 2 != 0,
            .http = flags & 4 != 0,
            .same_origin = flags & 8 != 0,
            .modified = flags & 16 != 0,
            .prevented = flags & 32 != 0,
            .targeted = flags & 64 != 0,
            .download = flags & 128 != 0,
            .credentials = flags & 256 != 0,
            .same_path_query = flags & 512 != 0,
            .fragment = flags & 1024 != 0,
        });
    }

    pub const Guard = enum(u32) { none, available, blocked };
    pub const Traversal = struct {
        same_path: bool,
        managed: bool,
        retrying: bool = false,
        guard: Guard = .none,
    };
    pub const Pop = enum(u32) { anchor, notify, enter, check_guard, restore };

    /// Only ask the application about changes away from a managed route.
    /// A blocked traversal first restores the editor, then notifies it.
    pub fn pop(input: Traversal) Pop {
        if (input.same_path) return if (input.retrying) .notify else .anchor;
        if (!input.managed) return .enter;
        return switch (input.guard) {
            .none => .enter,
            .available => .check_guard,
            .blocked => .restore,
        };
    }

    pub fn popWire(flags: u32) u32 {
        return @backingInt(pop(.{
            .same_path = flags & 1 != 0,
            .managed = flags & 2 != 0,
            .retrying = flags & 4 != 0,
            .guard = std.enums.fromInt(Guard, flags >> 3) orelse return std.math.maxInt(u32),
        }));
    }

    /// Browser numbers are doubles. Check their range before narrowing or
    /// negating an offset for history.go.
    pub fn canTraverse(delta: f64) bool {
        return delta != 0 and delta >= std.math.minInt(i32) and delta <= std.math.maxInt(i32) and @trunc(delta) == delta;
    }

    pub const Distance = struct {
        from_step: ?f64 = null,
        to_step: ?f64 = null,
        from_index: ?f64 = null,
        to_index: ?f64 = null,
    };

    fn tracked(number: ?f64) bool {
        const n = number orelse return false;
        return n >= 0 and n <= std.math.maxInt(u53) and @trunc(n) == n;
    }

    /// Live entry indices include native fragments and account for eviction.
    /// A pair of managed steps is the fallback when either index is missing.
    /// The return value must work for both restoration and the approved retry.
    pub fn distance(input: Distance) ?i32 {
        const delta = if (tracked(input.from_index) and tracked(input.to_index))
            input.to_index.? - input.from_index.?
        else if (tracked(input.from_step) and tracked(input.to_step))
            input.to_step.? - input.from_step.?
        else
            return null;
        if (!canTraverse(delta) or !canTraverse(-delta)) return null;
        return @intFromFloat(delta);
    }

    pub const Position = struct {
        current: bool,
        fragment: bool,
        remembered: ?f64 = null,
        stored: ?f64 = null,
    };
    pub const Scroll = enum(u32) { ignore, remembered, stored, fragment };

    fn validOffset(number: ?f64) bool {
        const y = number orelse return false;
        return std.math.isFinite(y) and y >= 0;
    }

    /// Choose a vertical offset or defer fragment lookup to the browser.
    pub fn scroll(input: Position) Scroll {
        if (!input.current) return .ignore;
        if (validOffset(input.remembered)) return .remembered;
        if (validOffset(input.stored)) return .stored;
        return if (input.fragment) .fragment else .ignore;
    }

    pub fn scrollWire(input: struct { flags: u32, remembered: f64, stored: f64 }) u32 {
        if (input.flags > 3) return std.math.maxInt(u32);
        return @backingInt(scroll(.{
            .current = input.flags & 1 != 0,
            .fragment = input.flags & 2 != 0,
            .remembered = input.remembered,
            .stored = input.stored,
        }));
    }
};

test "only ordinary same-origin clicks become routing candidates" {
    const expect = std.testing.expect;
    const plain: Navigation.Link = .{ .primary = true, .cancelable = true, .http = true, .same_origin = true };
    try expect(Navigation.linkCandidate(plain));
    inline for (.{ "primary", "cancelable", "http", "same_origin", "modified", "prevented", "targeted", "download", "credentials" }) |field| {
        var native = plain;
        @field(native, field) = !@field(plain, field);
        try expect(!Navigation.linkCandidate(native));
    }
    try expect(Navigation.linkWire(15));
    try expect(Navigation.linkWire(15 | 512));
    try expect(Navigation.linkWire(15 | 1024));
    try expect(!Navigation.linkWire(15 | 512 | 1024));
    try expect(!Navigation.linkWire(15 | 2048));
    try expect(!Navigation.linkWire(std.math.maxInt(u32)));
}

test "guards run only for route changes and notify after restoring the editor" {
    const expect = std.testing.expectEqual;
    const Pop = Navigation.Pop;
    var input = Navigation.Traversal{ .same_path = false, .managed = false, .guard = .available };
    try expect(Pop.enter, Navigation.pop(input));
    input.managed = true;
    try expect(Pop.check_guard, Navigation.pop(input));
    input.guard = .none;
    try expect(Pop.enter, Navigation.pop(input));
    input.guard = .blocked;
    try expect(Pop.restore, Navigation.pop(input));
    input.same_path = true;
    try expect(Pop.anchor, Navigation.pop(input));
    input.retrying = true;
    try expect(Pop.notify, Navigation.pop(input));
    try expect(@backingInt(Pop.notify), Navigation.popWire(7));
    try expect(@backingInt(Pop.restore), Navigation.popWire(18));
    try expect(std.math.maxInt(u32), Navigation.popWire(24));
}

test "history distances count native fragments and fall back to safe managed steps" {
    const expect = std.testing.expectEqual;
    const distance = Navigation.distance;
    var pair = Navigation.Distance{ .from_step = 9, .to_step = 8, .from_index = 49, .to_index = 47 };
    try expect(@as(?i32, -2), distance(pair));
    pair.from_index = -1;
    try expect(@as(?i32, -1), distance(pair));
    pair.from_index = 44;
    pair.to_step = null;
    try expect(@as(?i32, 3), distance(pair));
    pair.from_index = null;
    try expect(null, distance(pair));
    for ([_]f64{ -1, 5.5, 9007199254740992, std.math.nan(f64), std.math.inf(f64) }) |bad|
        try expect(null, distance(.{ .from_step = 0, .to_step = bad }));
    try expect(@as(?i32, -1), distance(.{ .from_step = 9007199254740991, .to_step = 9007199254740990 }));
    try expect(null, distance(.{ .from_index = 7, .to_index = 7 }));
}

test "a guard round trip requires a reversible signed history offset" {
    const expect = std.testing.expect;
    for ([_]f64{ 0, 0.25, -2147483649, 2147483648, std.math.nan(f64), std.math.inf(f64) }) |bad|
        try expect(!Navigation.canTraverse(bad));
    try expect(Navigation.canTraverse(-2147483648));
    try expect(Navigation.canTraverse(2147483647));
    try expect(Navigation.distance(.{ .from_step = 2147483648, .to_step = 0 }) == null);
    try expect(Navigation.distance(.{ .from_step = 0, .to_step = 2147483648 }) == null);
}

test "scroll decisions ignore stale frames and restore zero before considering a fragment" {
    const expect = std.testing.expectEqual;
    const Scroll = Navigation.Scroll;
    var input = Navigation.Position{ .current = false, .fragment = true, .remembered = 0, .stored = 245 };
    try expect(Scroll.ignore, Navigation.scroll(input));
    input.current = true;
    try expect(Scroll.remembered, Navigation.scroll(input));
    for ([_]?f64{ null, -1, std.math.nan(f64), std.math.inf(f64) }) |bad| {
        input.remembered = bad;
        try expect(Scroll.stored, Navigation.scroll(input));
    }
    input.stored = null;
    try expect(Scroll.fragment, Navigation.scroll(input));
    input.fragment = false;
    try expect(Scroll.ignore, Navigation.scroll(input));
    try expect(@backingInt(Scroll.remembered), Navigation.scrollWire(.{ .flags = 3, .remembered = 0, .stored = 22 }));
    try expect(std.math.maxInt(u32), Navigation.scrollWire(.{ .flags = 4, .remembered = 0, .stored = 22 }));
}
