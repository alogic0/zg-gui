//! Decide effects for one owner after the entire request batch is admitted.
//! Each host retains its own native handles and supplies the previous revision.
const std = @import("std");

pub const Reconcile = struct {
    pub const Kind = enum(u32) { dialog, focus, scroll, scheme, frame, preferences };
    pub const Event = enum(u32) { sync, omit, deliver };
    pub const Command = enum(u32) { ignore, consume, apply, show, close, schedule, cancel, observe, emit, release };

    pub const Observation = struct {
        kind: Kind,
        event: Event = .sync,
        revision: u32 = 0,
        previous: ?u32 = null,
        guarded: bool = false,
        body_active: bool = false,
        wants_open: bool = false,
        is_open: bool = false,
        same_key: bool = false,
        same_event: bool = false,
        current: bool = false,
        disposed: bool = false,
    };

    /// A declined focus guard consumes the revision even if focus later moves.
    pub fn decide(o: Observation) Command {
        if (o.event == .omit) return switch (o.kind) {
            .frame => .cancel,
            .dialog => if (o.is_open) .close else .release,
            else => .release,
        };
        if (o.disposed) return .ignore;
        if (o.event == .deliver) {
            if (!o.current) return .ignore;
            return switch (o.kind) {
                .dialog => if (o.wants_open) .emit else .ignore,
                .frame, .preferences => .emit,
                else => .ignore,
            };
        }
        const repeated = o.previous == o.revision;
        return switch (o.kind) {
            .dialog => if (o.is_open == o.wants_open) .ignore else if (o.wants_open and o.revision != 0) .show else if (!o.wants_open) .close else .ignore,
            .focus => if (repeated or o.revision == 0) .ignore else if (o.guarded and !o.body_active) .consume else .apply,
            .scroll, .scheme => if (repeated or o.revision == 0) .ignore else .apply,
            .frame => if (repeated or o.revision == 0) .ignore else .schedule,
            .preferences => if (o.same_key and o.same_event) .ignore else .observe,
        };
    }

    pub fn fromWire(input: struct { kind: u32, event: u32, revision: u32, previous: u32, flags: u32 }) i32 {
        const f = input.flags;
        if (f > 511) return -1;
        return @intCast(@backingInt(decide(.{
            .kind = std.enums.fromInt(Kind, input.kind) orelse return -1,
            .event = std.enums.fromInt(Event, input.event) orelse return -1,
            .revision = input.revision,
            .previous = if (f & 1 != 0) input.previous else null,
            .guarded = f & 2 != 0,
            .body_active = f & 4 != 0,
            .wants_open = f & 8 != 0,
            .is_open = f & 16 != 0,
            .same_key = f & 32 != 0,
            .same_event = f & 64 != 0,
            .current = f & 128 != 0,
            .disposed = f & 256 != 0,
        })));
    }
};

test "consume guarded focus once and readmit an omitted owner" {
    var o = Reconcile.Observation{ .kind = .focus, .revision = 2, .guarded = true };
    try std.testing.expect(Reconcile.decide(o) == .consume);
    o.body_active = true;
    o.previous = 2;
    try std.testing.expect(Reconcile.decide(o) == .ignore);
    o.event = .omit;
    try std.testing.expect(Reconcile.decide(o) == .release);
    o.event = .sync;
    o.previous = null;
    try std.testing.expect(Reconcile.decide(o) == .apply);
    for ([_]Reconcile.Kind{ .scroll, .scheme, .focus }) |kind| {
        try std.testing.expect(Reconcile.decide(.{ .kind = kind }) == .ignore);
        try std.testing.expect(Reconcile.decide(.{ .kind = kind, .revision = 1, .previous = 1 }) == .ignore);
        try std.testing.expect(Reconcile.decide(.{ .kind = kind, .revision = 2, .previous = 1 }) == .apply);
    }
}

test "reconcile native dialogs and distinct preference subscriptions" {
    const d = Reconcile.decide;
    try std.testing.expect(d(.{ .kind = .dialog, .revision = 1, .wants_open = true }) == .show);
    try std.testing.expect(d(.{ .kind = .dialog, .is_open = true }) == .close);
    try std.testing.expect(d(.{ .kind = .dialog, .is_open = true, .event = .omit }) == .close);
    try std.testing.expect(d(.{ .kind = .preferences, .same_key = true, .same_event = true }) == .ignore);
    try std.testing.expect(d(.{ .kind = .preferences, .same_key = true }) == .observe);
    try std.testing.expect(d(.{ .kind = .preferences, .same_event = true }) == .observe);
}

test "only current callback registrations may deliver" {
    const d = Reconcile.decide;
    try std.testing.expect(d(.{ .kind = .frame, .revision = 3, .previous = 2 }) == .schedule);
    try std.testing.expect(d(.{ .kind = .frame, .revision = 3, .previous = 3 }) == .ignore);
    try std.testing.expect(d(.{ .kind = .frame, .event = .omit }) == .cancel);
    for ([_]Reconcile.Kind{ .dialog, .preferences, .frame }) |kind| {
        var o = Reconcile.Observation{ .kind = kind, .event = .deliver, .wants_open = true };
        try std.testing.expect(d(o) == .ignore);
        o.current = true;
        try std.testing.expect(d(o) == .emit);
        o.disposed = true;
        try std.testing.expect(d(o) == .ignore);
    }
    try std.testing.expectEqual(-1, Reconcile.fromWire(.{ .kind = 99, .event = 0, .revision = 1, .previous = 0, .flags = 0 }));
    try std.testing.expectEqual(-1, Reconcile.fromWire(.{ .kind = 1, .event = 0, .revision = 1, .previous = 0, .flags = 512 }));
}
