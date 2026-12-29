//! Mount and recovery protocol shared by direct and worker-driven renderers.
const std = @import("std");

pub const Lifecycle = struct {
    pub const State = enum(u32) { starting, mounting, active, recovering, replacing, failed, disposed };
    pub const Event = enum(u32) { full, patch, ready, committed, patch_failed, failure, dispose, input, reported_error };
    pub const Command = enum(u32) { ignore, initialize, hydrate, apply, resolve, resync, reject, fail, release, forward };

    pub const Observation = struct {
        state: State = .starting,
        event: Event,
        hydrate: bool = false,
    };

    pub const Decision = struct {
        state: State,
        command: Command,
    };

    /// Decode the host's scalars before admitting events. Reserve a negative
    /// result for invalid input and pack valid tags in two independent bytes.
    pub fn fromWire(input: struct { state: u32, event: u32, hydrate: u32 }) i32 {
        const result = decide(.{
            .state = std.enums.fromInt(State, input.state) orelse return -1,
            .event = std.enums.fromInt(Event, input.event) orelse return -1,
            .hydrate = switch (input.hydrate) {
                0 => false,
                1 => true,
                else => return -1,
            },
        });
        return @intCast((@backingInt(result.state) << 8) | @backingInt(result.command));
    }

    /// Store the returned state before executing its command. Report a successful
    /// full render with committed, a failed patch with patch_failed, and a fatal
    /// initialization, transport or recovery error with failure.
    pub fn decide(input: Observation) Decision {
        const state = input.state;
        const ignore = Decision{ .state = state, .command = .ignore };
        const reject = Decision{ .state = state, .command = .reject };
        const fail = Decision{ .state = .failed, .command = .fail };
        if (state == .disposed) return ignore;
        if (input.event == .dispose) return .{ .state = .disposed, .command = .release };
        if (state == .failed) return ignore;
        return switch (input.event) {
            // A worker handshake cannot attest that the DOM accepted the render.
            .ready => ignore,
            .full => switch (state) {
                .starting => .{ .state = .mounting, .command = if (input.hydrate) .hydrate else .initialize },
                .recovering => .{ .state = .replacing, .command = .initialize },
                else => reject,
            },
            .committed => switch (state) {
                .mounting => .{ .state = .active, .command = .resolve },
                .replacing => .{ .state = .active, .command = .ignore },
                else => reject,
            },
            .patch => switch (state) {
                .starting, .mounting => fail,
                .active => .{ .state = state, .command = .apply },
                // The worker may have posted more deltas before receiving resync.
                .recovering, .replacing => ignore,
                .failed, .disposed => unreachable,
            },
            .patch_failed => switch (state) {
                .active => .{ .state = .recovering, .command = .resync },
                .recovering, .replacing => ignore,
                else => reject,
            },
            .input => if (state == .active) .{ .state = state, .command = .forward } else ignore,
            .reported_error => if (state == .active) reject else fail,
            .failure => fail,
            .dispose => unreachable,
        };
    }
};

fn expectDecision(item: struct {
    from: Lifecycle.State,
    event: Lifecycle.Event,
    to: Lifecycle.State,
    command: Lifecycle.Command,
    hydrate: bool = false,
}) !void {
    const expected = Lifecycle.Decision{ .state = item.to, .command = item.command };
    try std.testing.expectEqual(expected, Lifecycle.decide(.{ .state = item.from, .event = item.event, .hydrate = item.hydrate }));
}

test "only a committed initial full render resolves readiness" {
    try expectDecision(.{ .from = .starting, .event = .ready, .to = .starting, .command = .ignore });
    try expectDecision(.{ .from = .starting, .event = .patch, .to = .failed, .command = .fail });
    try expectDecision(.{ .from = .starting, .event = .full, .to = .mounting, .command = .initialize });
    try expectDecision(.{ .from = .starting, .event = .full, .to = .mounting, .command = .hydrate, .hydrate = true });
    try expectDecision(.{ .from = .mounting, .event = .ready, .to = .mounting, .command = .ignore });
    try expectDecision(.{ .from = .mounting, .event = .committed, .to = .active, .command = .resolve });
    try expectDecision(.{ .from = .active, .event = .committed, .to = .active, .command = .reject });
    try expectDecision(.{ .from = .active, .event = .full, .to = .active, .command = .reject });
    try expectDecision(.{ .from = .active, .event = .patch, .to = .active, .command = .apply });
}

test "request one resync, discard queued patches and replace a corrupted tree even after hydration" {
    try expectDecision(.{ .from = .active, .event = .patch_failed, .to = .recovering, .command = .resync });
    for ([_]Lifecycle.State{ .recovering, .replacing }) |state| {
        for ([_]Lifecycle.Event{ .patch, .patch_failed, .ready }) |event| {
            try expectDecision(.{ .from = state, .event = event, .to = state, .command = .ignore });
        }
    }
    try expectDecision(.{ .from = .recovering, .event = .full, .to = .replacing, .command = .initialize, .hydrate = true });
    try expectDecision(.{ .from = .replacing, .event = .committed, .to = .active, .command = .ignore });
}

test "input requires a live mount and terminal states ignore late callbacks" {
    for (std.enums.values(Lifecycle.State)) |state| {
        try expectDecision(.{ .from = state, .event = .input, .to = state, .command = if (state == .active) .forward else .ignore });
        try expectDecision(.{ .from = state, .event = .dispose, .to = .disposed, .command = if (state == .disposed) .ignore else .release });
        if (state == .failed or state == .disposed) continue;
        try expectDecision(.{ .from = state, .event = .failure, .to = .failed, .command = .fail });
        try expectDecision(.{
            .from = state,
            .event = .reported_error,
            .to = if (state == .active) .active else .failed,
            .command = if (state == .active) .reject else .fail,
        });
    }
    for (std.enums.values(Lifecycle.Event)) |event| {
        try expectDecision(.{ .from = .disposed, .event = event, .to = .disposed, .command = .ignore });
        if (event != .dispose) try expectDecision(.{ .from = .failed, .event = event, .to = .failed, .command = .ignore });
    }
}

test "lifecycle bridge rejects unknown states, events and non-Boolean flags" {
    const fromWire = Lifecycle.fromWire;
    try std.testing.expectEqual(-1, fromWire(.{ .state = 7, .event = 0, .hydrate = 0 }));
    try std.testing.expectEqual(-1, fromWire(.{ .state = 0, .event = 9, .hydrate = 0 }));
    try std.testing.expectEqual(-1, fromWire(.{ .state = 0, .event = 0, .hydrate = 2 }));
    try std.testing.expectEqual(0x102, fromWire(.{ .state = 0, .event = 0, .hydrate = 1 }));
    try std.testing.expectEqual(0x305, fromWire(.{ .state = 2, .event = 4, .hydrate = 0 }));
}
