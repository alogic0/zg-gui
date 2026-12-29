//! Decide ownership of an optimistic update without keeping DOM references.
const std = @import("std");

pub const Optimistic = struct {
    pub const max_pending = 64;
    pub const Event = enum(u32) { apply, confirm, rollback };
    pub const Command = enum(u32) { reject, begin, confirm, restore, discard };

    /// Supply the observations for one action ID in one host.
    pub const Observation = struct {
        event: Event,
        pending: u32,
        /// The target is connected and belongs to the active host.
        owned: bool,
        /// The action ID already has a pending snapshot in this host.
        known: bool,
        /// The proposed target contains or is contained by a pending target.
        overlap: bool = false,
        replaces_children: bool = false,
        /// The pending marker and the fields written by this action still match.
        current: bool = false,
    };

    /// Reject leaves the pending records untouched. Discard releases a stale
    /// record without writing its snapshot back to the target.
    pub fn decide(input: Observation) Command {
        if (input.pending > max_pending or (input.known and input.pending == 0)) return .reject;
        switch (input.event) {
            .apply => {
                if (!input.owned or input.known or input.pending == max_pending or
                    input.overlap or input.replaces_children) return .reject;
                return .begin;
            },
            .confirm, .rollback => {
                if (!input.known) return .reject;
                if (!input.owned or !input.current) return .discard;
                return if (input.event == .confirm) .confirm else .restore;
            },
        }
    }

    pub fn fromWire(input: struct { event: u32, pending: u32, flags: u32 }) Command {
        if (input.flags > 31) return .reject;
        return decide(.{
            .event = std.enums.fromInt(Event, input.event) orelse return .reject,
            .pending = input.pending,
            .owned = input.flags & 1 != 0,
            .known = input.flags & 2 != 0,
            .overlap = input.flags & 4 != 0,
            .replaces_children = input.flags & 8 != 0,
            .current = input.flags & 16 != 0,
        });
    }
};

test "optimistic admission protects action IDs, nested targets and capacity" {
    const expect = std.testing.expectEqual;
    var input = Optimistic.Observation{ .event = .apply, .pending = 0, .owned = true, .known = false };
    try expect(Optimistic.Command.begin, Optimistic.decide(input));
    input.pending = Optimistic.max_pending - 1;
    try expect(Optimistic.Command.begin, Optimistic.decide(input));
    inline for (.{ "owned", "known", "overlap", "replaces_children" }) |name| {
        var invalid = input;
        @field(invalid, name) = !@field(invalid, name);
        try expect(Optimistic.Command.reject, Optimistic.decide(invalid));
    }
    input.pending += 1;
    try expect(Optimistic.Command.reject, Optimistic.decide(input));
}

test "optimistic completion releases stale records and leaves unknown actions alone" {
    const expect = std.testing.expectEqual;
    const Command = Optimistic.Command;
    for ([_]Optimistic.Event{ .confirm, .rollback }, [_]Command{ .confirm, .restore }) |event, command| {
        var input = Optimistic.Observation{
            .event = event,
            .pending = Optimistic.max_pending,
            .owned = true,
            .known = true,
            .current = true,
        };
        try expect(command, Optimistic.decide(input));
        input.current = false;
        try expect(Command.discard, Optimistic.decide(input));
        input.owned = false;
        input.current = true;
        try expect(Command.discard, Optimistic.decide(input));
        input.known = false;
        try expect(Command.reject, Optimistic.decide(input));
    }
}

test "optimistic wire flags and event tags reject invalid observations" {
    const expect = std.testing.expectEqual;
    const Command = Optimistic.Command;
    const wire = Optimistic.fromWire;
    try expect(Command.begin, wire(.{ .event = 0, .pending = 1, .flags = 1 }));
    try expect(Command.confirm, wire(.{ .event = 1, .pending = 1, .flags = 19 }));
    try expect(Command.restore, wire(.{ .event = 2, .pending = 1, .flags = 19 }));
    try expect(Command.discard, wire(.{ .event = 2, .pending = 1, .flags = 3 }));
    for ([_]u32{ 0, 3, 5, 9, 33 }) |flags|
        try expect(Command.reject, wire(.{ .event = 0, .pending = 1, .flags = flags }));
    try expect(Command.reject, wire(.{ .event = 1, .pending = 0, .flags = 19 }));
    try expect(Command.reject, wire(.{ .event = 1, .pending = 65, .flags = 19 }));
    try expect(Command.reject, wire(.{ .event = 3, .pending = 1, .flags = 19 }));
}
