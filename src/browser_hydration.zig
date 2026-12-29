//! Deferred activation decisions for one island. The browser holds the
//! registration token, observer and cancellable idle or timer handle.
const std = @import("std");

pub const Hydration = struct {
    pub const Mode = enum(u32) { none, visible, idle };
    pub const Event = enum(u32) { scan, intersecting, outside, idle, cancel };
    pub const Command = enum(u32) { ignore, observe, schedule, activate, cancel };

    pub const Observation = struct {
        mode: Mode,
        event: Event,
        /// The declaration at registration time, even for an idle fallback.
        pending: Mode = .none,
        owned: bool,
        hydrated: bool = false,
        disposed: bool = false,
        can_observe: bool,
        /// A callback belongs to an older registration for the same element.
        stale: bool = false,
    };

    /// Observe and schedule replace any previous registration. Activate and
    /// cancel release the current registration before any further effects.
    pub fn decide(input: Observation) Command {
        if (input.stale) return .ignore;
        const waiting = input.pending != .none;
        if (!input.owned or input.hydrated or input.disposed or input.mode == .none or input.event == .cancel)
            return if (waiting) .cancel else .ignore;

        const visible = input.mode == .visible and input.can_observe;
        if (input.event == .scan) {
            if (input.pending == input.mode) return .ignore;
            return if (visible) .observe else .schedule;
        }
        if (!waiting) return .ignore;
        if (input.pending != input.mode) return .cancel;
        const trigger: Event = if (visible) .intersecting else .idle;
        return if (input.event == trigger) .activate else .ignore;
    }

    pub fn fromWire(input: struct { event: u32, mode: u32, pending: u32, flags: u32 }) i32 {
        if (input.flags > 31) return -1;
        const command = decide(.{
            .event = std.enums.fromInt(Event, input.event) orelse return -1,
            .mode = std.enums.fromInt(Mode, input.mode) orelse return -1,
            .pending = std.enums.fromInt(Mode, input.pending) orelse return -1,
            .owned = input.flags & 1 != 0,
            .hydrated = input.flags & 2 != 0,
            .disposed = input.flags & 4 != 0,
            .can_observe = input.flags & 8 != 0,
            .stale = input.flags & 16 != 0,
        });
        return @intCast(@backingInt(command));
    }
};

test "visible islands wait for intersection and preserve their mode during idle fallback" {
    var item = Hydration.Observation{ .mode = .visible, .event = .scan, .owned = true, .can_observe = true };
    try std.testing.expect(Hydration.decide(item) == .observe);
    item.pending = .visible;
    try std.testing.expect(Hydration.decide(item) == .ignore);
    for ([_]Hydration.Event{ .idle, .outside, .intersecting }) |event| {
        item.event = event;
        try std.testing.expectEqual(event == .intersecting, Hydration.decide(item) == .activate);
    }
    item.can_observe = false;
    item.pending = .none;
    item.event = .scan;
    try std.testing.expect(Hydration.decide(item) == .schedule);
    item.pending = .visible;
    item.event = .idle;
    try std.testing.expect(Hydration.decide(item) == .activate);
    item.mode = .idle;
    try std.testing.expect(Hydration.decide(item) == .cancel);
}

test "mode replacement supersedes pending callbacks without cancelling a newer registration" {
    var item = Hydration.Observation{ .mode = .idle, .event = .scan, .owned = true, .can_observe = true };
    try std.testing.expect(Hydration.decide(item) == .schedule);
    item.pending = .idle;
    item.mode = .visible;
    try std.testing.expect(Hydration.decide(item) == .observe);
    item.pending = .visible;
    item.mode = .idle;
    try std.testing.expect(Hydration.decide(item) == .schedule);
    item.pending = .idle;
    item.event = .idle;
    item.stale = true;
    try std.testing.expect(Hydration.decide(item) == .ignore);
    item.stale = false;
    try std.testing.expect(Hydration.decide(item) == .activate);
    item.pending = .none;
    try std.testing.expect(Hydration.decide(item) == .ignore);
}

test "removed, detached, hydrated and disposed islands cancel pending work only once" {
    const item = Hydration.Observation{ .mode = .idle, .event = .idle, .owned = true, .can_observe = false, .pending = .idle };
    for (0..5) |i| {
        var invalid = item;
        switch (i) {
            0 => invalid.mode = .none,
            1 => invalid.owned = false,
            2 => invalid.hydrated = true,
            3 => invalid.disposed = true,
            4 => invalid.event = .cancel,
            else => unreachable,
        }
        try std.testing.expect(Hydration.decide(invalid) == .cancel);
        invalid.pending = .none;
        try std.testing.expect(Hydration.decide(invalid) == .ignore);
        if (invalid.event == .cancel) continue;
        invalid.event = .scan;
        try std.testing.expect(Hydration.decide(invalid) == .ignore);
    }
}

test "hydration wire protocol rejects unknown tags and flags" {
    const fromWire = Hydration.fromWire;
    try std.testing.expectEqual(-1, fromWire(.{ .event = 5, .mode = 1, .pending = 1, .flags = 9 }));
    try std.testing.expectEqual(-1, fromWire(.{ .event = 0, .mode = 3, .pending = 1, .flags = 9 }));
    try std.testing.expectEqual(-1, fromWire(.{ .event = 0, .mode = 1, .pending = 3, .flags = 9 }));
    try std.testing.expectEqual(-1, fromWire(.{ .event = 0, .mode = 1, .pending = 1, .flags = 32 }));
    try std.testing.expectEqual(1, fromWire(.{ .event = 0, .mode = 1, .pending = 0, .flags = 9 }));
    try std.testing.expectEqual(3, fromWire(.{ .event = 3, .mode = 1, .pending = 1, .flags = 1 }));
}
