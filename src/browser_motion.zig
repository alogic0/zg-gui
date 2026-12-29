//! Layout and transition decisions. The host owns each live registration.
const std = @import("std");

pub const Motion = struct {
    pub const Event = enum(u32) { layout, frame, remove, reuse, end, cancel, capture };
    pub const Phase = enum(u32) { idle, invert, playing, exiting, entering };
    pub const Command = enum(u32) { ignore, invert, play, remove, exit, enter, release };
    pub const Point = struct { x: f64 = 0, y: f64 = 0 };

    pub const Observation = struct {
        event: Event,
        phase: Phase = .idle,
        reduced: bool = false,
        named: bool = false,
        owned: bool = true,
        stale: bool = false,
        timeout_ms: ?f64 = null,
        first: Point = .{},
        last: Point = .{},
    };

    pub const Decision = struct {
        command: Command,
        delay_ms: u32 = 0,
        delta: Point = .{},
    };

    pub const default_timeout_ms = 500;
    pub const layout_duration_ms = 200;
    pub const max_timeout_ms = 60_000;

    fn deadline(value: ?f64) u32 {
        const ms = value orelse return default_timeout_ms;
        if (!(ms >= 0 and ms <= max_timeout_ms) or @trunc(ms) != ms) return default_timeout_ms;
        return @intFromFloat(ms);
    }

    /// A stale event belongs to an earlier registration. It cannot even
    /// release the current one. A canceled exit releases without removal.
    pub fn decide(o: Observation) Decision {
        const ignore = Decision{ .command = .ignore };
        const release = if (o.phase == .idle) ignore else Decision{ .command = .release };
        if (o.stale) return ignore;
        if (!o.owned or o.event == .cancel) return release;
        switch (o.event) {
            .capture => return switch (o.phase) {
                .invert, .playing => release,
                else => ignore,
            },
            .layout => {
                if (o.phase == .exiting or o.phase == .entering) return ignore;
                const dx = o.first.x - o.last.x;
                const dy = o.first.y - o.last.y;
                if (o.reduced or !std.math.isFinite(dx) or !std.math.isFinite(dy) or
                    (dx == 0 and dy == 0)) return release;
                return .{ .command = .invert, .delta = .{ .x = dx, .y = dy }, .delay_ms = default_timeout_ms };
            },
            .frame => {
                if (o.phase != .invert) return ignore;
                if (o.reduced) return release;
                return .{ .command = .play, .delay_ms = layout_duration_ms };
            },
            .remove => {
                if (o.reduced or !o.named) return .{ .command = .remove };
                if (o.phase == .exiting) return ignore;
                return .{ .command = .exit, .delay_ms = deadline(o.timeout_ms) };
            },
            .reuse => {
                if (o.phase != .exiting) return ignore;
                if (o.reduced or !o.named) return release;
                return .{ .command = .enter, .delay_ms = deadline(o.timeout_ms) };
            },
            .end => return if (o.phase == .exiting) .{ .command = .remove } else release,
            .cancel => unreachable,
        }
    }

    pub fn fromWire(input: struct {
        event: u32,
        phase: u32,
        flags: u32,
        timeout: f64,
        x0: f64,
        y0: f64,
        x1: f64,
        y1: f64,
    }) [4]f64 {
        const invalid = [4]f64{ -1, 0, 0, 0 };
        if (input.flags > 15) return invalid;
        const result = decide(.{
            .event = std.enums.fromInt(Event, input.event) orelse return invalid,
            .phase = std.enums.fromInt(Phase, input.phase) orelse return invalid,
            .reduced = input.flags & 1 != 0,
            .named = input.flags & 2 != 0,
            .owned = input.flags & 4 != 0,
            .stale = input.flags & 8 != 0,
            .timeout_ms = input.timeout,
            .first = .{ .x = input.x0, .y = input.y0 },
            .last = .{ .x = input.x1, .y = input.y1 },
        });
        return .{ @floatFromInt(@backingInt(result.command)), @floatFromInt(result.delay_ms), result.delta.x, result.delta.y };
    }
};

test "layout inversion uses fractional offsets and skips reduced or invalid movement" {
    const expect = std.testing.expectEqual;
    var o = Motion.Observation{ .event = .layout, .first = .{ .x = 3.25, .y = -2 }, .last = .{ .x = -1, .y = 2 } };
    const result = Motion.decide(o);
    try expect(Motion.Command.invert, result.command);
    try expect(Motion.Point{ .x = 4.25, .y = -4 }, result.delta);
    o.reduced = true;
    try expect(Motion.Command.ignore, Motion.decide(o).command);
    o.reduced = false;
    o.last = o.first;
    try expect(Motion.Command.ignore, Motion.decide(o).command);
    o.first.x = std.math.floatMax(f64);
    o.last.x = -o.first.x;
    try expect(Motion.Command.ignore, Motion.decide(o).command);
    o.first.x = std.math.nan(f64);
    try expect(Motion.Command.ignore, Motion.decide(o).command);
    try expect(Motion.Command.play, Motion.decide(.{ .event = .frame, .phase = .invert }).command);
    try expect(Motion.Command.release, Motion.decide(.{ .event = .frame, .phase = .invert, .reduced = true }).command);
    for (std.enums.values(Motion.Phase)) |phase| {
        const command: Motion.Command = if (phase == .invert or phase == .playing) .release else .ignore;
        try expect(command, Motion.decide(.{ .event = .capture, .phase = phase }).command);
    }
}

test "exit handles interruption, retention, reduced motion and bounded timeouts" {
    const expect = std.testing.expectEqual;
    var o = Motion.Observation{ .event = .remove };
    try expect(Motion.Command.remove, Motion.decide(o).command);
    o.named = true;
    try expect(Motion.Command.exit, Motion.decide(o).command);
    try expect(500, Motion.decide(o).delay_ms);
    for ([_]f64{ -1, 1.5, 60_001, std.math.inf(f64), std.math.nan(f64) }) |bad| {
        o.timeout_ms = bad;
        try expect(500, Motion.decide(o).delay_ms);
    }
    o.timeout_ms = 60_000;
    try expect(60_000, Motion.decide(o).delay_ms);
    o.timeout_ms = 0;
    try expect(0, Motion.decide(o).delay_ms);
    o.phase = .exiting;
    try expect(Motion.Command.ignore, Motion.decide(o).command);
    o.event = .reuse;
    try expect(Motion.Command.enter, Motion.decide(o).command);
    o.reduced = true;
    try expect(Motion.Command.release, Motion.decide(o).command);
    o.event = .remove;
    try expect(Motion.Command.remove, Motion.decide(o).command);
    o.phase = .entering;
    o.reduced = false;
    try expect(Motion.Command.exit, Motion.decide(o).command);
    o.event = .layout;
    try expect(Motion.Command.ignore, Motion.decide(o).command);
}

test "stale callbacks and detached targets never retire a newer registration" {
    const expect = std.testing.expectEqual;
    for (std.enums.values(Motion.Phase)) |phase| {
        for (std.enums.values(Motion.Event)) |event| {
            try expect(Motion.Command.ignore, Motion.decide(.{ .event = event, .phase = phase, .stale = true }).command);
        }
        if (phase == .idle) continue;
        try expect(Motion.Command.release, Motion.decide(.{ .event = .cancel, .phase = phase }).command);
        try expect(Motion.Command.release, Motion.decide(.{ .event = .end, .phase = phase, .owned = false }).command);
        const command: Motion.Command = if (phase == .exiting) .remove else .release;
        try expect(command, Motion.decide(.{ .event = .end, .phase = phase }).command);
    }
}

test "motion wire rejects unknown tags and preserves both offsets" {
    const expect = std.testing.expectEqual;
    const result = Motion.fromWire(.{ .event = 0, .phase = 0, .flags = 4, .timeout = 0, .x0 = 1.25, .y0 = 3, .x1 = 0, .y1 = 5 });
    try expect([4]f64{ 1, 500, 1.25, -2 }, result);
    for ([_][3]u32{ .{ 7, 0, 4 }, .{ 0, 5, 4 }, .{ 0, 0, 16 } }) |bad| {
        const invalid = Motion.fromWire(.{ .event = bad[0], .phase = bad[1], .flags = bad[2], .timeout = 0, .x0 = 0, .y0 = 0, .x1 = 0, .y1 = 0 });
        try expect(-1, invalid[0]);
    }
}
