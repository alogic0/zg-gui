const std = @import("std");

/// Accept one browser observation per event. Control values stay in the host.
pub const Dispatch = struct {
    pub const Event = enum(u32) { click, input, change };
    pub const Control = enum(u32) { other, select, checkbox, radio };
    pub const Command = enum(u32) { native, action, edit };
    pub const Observation = struct {
        event: Event,
        control: Control = .other,
        disabled: bool = false,
        inert: bool = false,
        primary: bool = true,
        modified: bool = false,
        prevented: bool = false,
    };

    pub fn decide(o: Observation) Command {
        if (o.disabled or o.inert or o.prevented) return .native;
        if (o.event == .click) return if (o.primary and !o.modified) .action else .native;
        const expected: Event = switch (o.control) {
            .other => .input,
            .select, .checkbox, .radio => .change,
        };
        return if (o.event == expected) .edit else .native;
    }
};

test "dispatch accepts only enabled primary clicks and one event per control" {
    const d = Dispatch.decide;
    const expect = std.testing.expect;
    try expect(d(.{ .event = .click }) == .action);
    try expect(d(.{ .event = .click, .modified = true }) == .native);
    try expect(d(.{ .event = .click, .primary = false }) == .native);
    for (std.enums.values(Dispatch.Event)) |event| {
        try expect(d(.{ .event = event, .disabled = true }) == .native);
        try expect(d(.{ .event = event, .inert = true }) == .native);
        try expect(d(.{ .event = event, .prevented = true }) == .native);
    }
    for (std.enums.values(Dispatch.Control)) |kind| {
        const input = d(.{ .event = .input, .control = kind });
        const change = d(.{ .event = .change, .control = kind });
        try expect((input == .edit) == (kind == .other));
        try expect((change == .edit) == (kind != .other));
    }
}
