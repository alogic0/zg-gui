//! Stateless decisions for DOM hosts that opt into native interactions.
//! No references, keyboard bytes or file contents survive a call.
const std = @import("std");

pub const Interactions = struct {
    pub const Event = enum(u32) {
        sync,
        dismiss,
        summary,
        activate,
        outside,
        drawer,
        drawer_click,
        dragenter,
        dragover,
        dragleave,
        drop,
        pick,
        restore,
    };
    pub const Command = enum(u32) {
        ignore,
        show,
        close,
        release,
        focus,
        request,
        prevent,
        collapse,
        conceal,
        highlight,
        clear,
        deliver,
        pick,
        restore,
    };
    pub const Facts = packed struct(u16) {
        mounted: bool = false,
        tracked: bool = false,
        open: bool = false,
        requested: bool = false,
        top: bool = false,
        within: bool = false,
        disabled: bool = false,
        drawer: bool = false,
        exit: bool = false,
        link: bool = false,
        outside: bool = false,
        single: bool = false,
        reserved: u4 = 0,
    };

    pub fn decide(event: Event, f: Facts) Command {
        if (f.reserved != 0) return .ignore;
        if (!f.mounted) return if (event == .sync and f.tracked) .release else .ignore;
        return switch (event) {
            .sync => {
                if (!f.requested) return if (f.tracked) .close else .ignore;
                if (!f.open) return .show;
                return if (f.tracked and f.top and !f.within) .focus else .ignore;
            },
            .dismiss => if (!f.tracked or !f.open or !f.top) .ignore else if (f.drawer) .close else .request,
            .summary => if (f.disabled) .prevent else .ignore,
            .activate => if (f.open and !f.disabled) .collapse else .ignore,
            .outside => if (f.open and !f.within and (!f.drawer or f.top)) .conceal else .ignore,
            .drawer => if (!f.requested) (if (f.tracked) .conceal else .ignore) else if (!f.open and !f.disabled) .show else .ignore,
            .drawer_click => if (!f.top or !f.open or !f.tracked) .ignore else if (f.exit or f.outside) .close else if (f.link) .conceal else .ignore,
            .dragenter, .dragover => if (f.disabled) .clear else .highlight,
            .dragleave => if (f.within) .ignore else .clear,
            .drop => if (!f.disabled and f.single) .deliver else .clear,
            .pick => if (f.disabled) .ignore else .pick,
            .restore => if (f.disabled) .ignore else .restore,
        };
    }

    pub fn fromWire(event: u32, flags: u32) Command {
        const kind = std.enums.fromInt(Event, event) orelse return .ignore;
        const bits = std.math.cast(u16, flags) orelse return .ignore;
        return decide(kind, @bitCast(bits));
    }
};

test "native dialogs retain the top layer and ignore obsolete dismissal" {
    const run = Interactions.decide;
    const expect = std.testing.expect;
    var f = Interactions.Facts{ .mounted = true, .requested = true };
    try expect(run(.sync, f) == .show);
    f.tracked = true;
    f.open = true;
    try expect(run(.sync, f) == .ignore);
    try expect(run(.dismiss, f) == .ignore);
    f.top = true;
    try expect(run(.sync, f) == .focus);
    f.within = true;
    try expect(run(.sync, f) == .ignore);
    try expect(run(.dismiss, f) == .request);
    f.drawer = true;
    try expect(run(.dismiss, f) == .close);
    f.requested = false;
    try expect(run(.sync, f) == .close);
    f.mounted = false;
    try expect(run(.sync, f) == .release);
    try expect(run(.dismiss, f) == .ignore);
}

test "disclosure, drawer and file commands respect ownership and disabled inputs" {
    const run = Interactions.decide;
    const expect = std.testing.expect;
    var f = Interactions.Facts{ .mounted = true, .open = true, .top = true, .tracked = true };
    try expect(run(.activate, f) == .collapse);
    try expect(run(.outside, f) == .conceal);
    f.drawer = true;
    f.top = false;
    try expect(run(.outside, f) == .ignore);
    f.top = true;
    try expect(run(.outside, f) == .conceal);
    try expect(run(.drawer, f) == .conceal);
    f.link = true;
    try expect(run(.drawer_click, f) == .conceal);
    f.outside = true;
    try expect(run(.drawer_click, f) == .close);
    f.within = true;
    try expect(run(.outside, f) == .ignore);
    try expect(run(.dragleave, f) == .ignore);
    try expect(run(.dragenter, f) == .highlight);
    try expect(run(.drop, f) == .clear);
    f.single = true;
    try expect(run(.drop, f) == .deliver);
    try expect(run(.pick, f) == .pick);
    try expect(run(.restore, f) == .restore);
    f.disabled = true;
    try expect(run(.pick, f) == .ignore);
    try expect(run(.restore, f) == .ignore);
    try expect(run(.drop, f) == .clear);
    try expect(run(.dragover, f) == .clear);
    try expect(run(.summary, f) == .prevent);
    try expect(run(.activate, f) == .ignore);
    f.mounted = false;
    try expect(run(.drop, f) == .ignore);
    try expect(Interactions.fromWire(1000, 1) == .ignore);
    try expect(Interactions.fromWire(@backingInt(Interactions.Event.pick), 0x10001) == .ignore);
    try expect(Interactions.fromWire(@backingInt(Interactions.Event.pick), 0x8001) == .ignore);
    try expect(Interactions.fromWire(@backingInt(Interactions.Event.pick), 1) == .pick);
}
