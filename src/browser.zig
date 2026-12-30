//! Finite post-projection browser requests. All storage belongs to the caller.
const std = @import("std");
const Html = @import("html.zig").Writer;
pub const Keyboard = @import("browser_keyboard.zig").Keyboard;
pub const Dialog = @import("browser_dialog.zig").Dialog;
pub const Interactions = @import("browser_interactions.zig").Interactions;
pub const Dispatch = @import("browser_dispatch.zig").Dispatch;
pub const Breakpoints = @import("browser_breakpoints.zig").Breakpoints;
pub const Optimistic = @import("browser_optimistic.zig").Optimistic;
pub const Lifecycle = @import("browser_lifecycle.zig").Lifecycle;
pub const Navigation = @import("browser_navigation.zig").Navigation;
pub const Hydration = @import("browser_hydration.zig").Hydration;
pub const DateTime = @import("browser_datetime.zig").DateTime;
pub const Reconcile = @import("browser_reconcile.zig").Reconcile;
pub const Motion = @import("browser_motion.zig").Motion;
pub const Files = @import("browser_files.zig").Files;
test {
    _ = Keyboard;
    _ = Files;
    _ = Motion;
    _ = Reconcile;
    _ = DateTime;
    _ = Hydration;
    _ = Navigation;
    _ = Lifecycle;
    _ = Optimistic;
    _ = Breakpoints;
    _ = Dispatch;
    _ = Dialog;
    _ = Interactions;
}
pub const FocusMode = @import("patch.zig").FocusMode;
pub const Scheme = enum { light, dark };
pub const Guard = enum { always, if_body };
pub const max_bytes = 4096;
pub const max_requests = 16;
pub const max_key_bytes = 128;
pub const max_scroll = 16_777_216;

/// Interaction metadata for one form control. The host owns the live value
/// and supplies the previous flags, including any restored during hydration.
pub const FormState = struct {
    dirty: bool = false,
    touched: bool = false,

    pub const Event = enum(u32) { mount, edit, blur, reset, reset_canceled };

    pub fn pristine(self: FormState) bool {
        return !self.dirty;
    }

    pub fn flags(self: FormState) u32 {
        return @as(u32, @intFromBool(self.pristine())) |
            @as(u32, @intFromBool(self.dirty)) << 1 |
            @as(u32, @intFromBool(self.touched)) << 2;
    }

    pub fn transition(self: FormState, event: Event) FormState {
        return switch (event) {
            .mount, .reset_canceled => self,
            .edit => .{ .dirty = true, .touched = self.touched },
            .blur => .{ .dirty = self.dirty, .touched = true },
            .reset => .{},
        };
    }
};

test "form state preserves independent edit and blur observations through reset and hydration" {
    const initial = FormState{};
    const blurred = initial.transition(.blur);
    try std.testing.expect(blurred.pristine() and blurred.touched);
    const edited = initial.transition(.edit);
    try std.testing.expect(!edited.pristine() and !edited.touched);
    const both = blurred.transition(.edit);
    try std.testing.expectEqual(edited.transition(.blur), both);
    for ([_]FormState{ initial, blurred, edited, both }, [_]u32{ 1, 5, 2, 6 }) |state, bits| {
        try std.testing.expectEqual(bits, state.flags());
        try std.testing.expectEqual(state, state.transition(.mount));
        try std.testing.expectEqual(state, state.transition(.reset_canceled));
        try std.testing.expectEqual(initial, state.transition(.reset));
        try std.testing.expectEqual(edited, state.transition(.reset).transition(.edit));
    }
}

/// Decide how a delegated editor should handle a browser observation.
/// The caller owns the draft, original value and DOM focus. No event data
/// or string slices are retained. Tab and ordinary textarea line breaks
/// are native, with a possible commit when the control loses focus.
pub const Edit = struct {
    pub const Control = enum { text, multiline, choice, menu, grip };
    pub const Event = union(enum) {
        change,
        focusout,
        keydown: struct {
            key: []const u8,
            control_or_meta: bool = false,
            composing: bool = false,
        },
    };
    pub const Observation = struct {
        control: Control,
        event: Event,
        changed: bool = false,
        valid: bool = true,
    };
    pub const Command = enum {
        native,
        commit,
        restore,
        submit,
        cancel,
        blur,
        report,
        dismiss,
        up,
        down,
    };

    /// Only non-native key decisions consume the browser event. Commit
    /// and restore leave focus alone, submit and cancel also blur.
    pub fn decide(input: Observation) Command {
        const text = input.control == .text or input.control == .multiline;
        switch (input.event) {
            .change, .focusout => {
                const choice = input.control == .choice and input.event == .change;
                if (!input.changed or (!text and !choice)) return .native;
                return if (input.valid) .commit else .restore;
            },
            .keydown => |key| {
                if (key.composing) return .native;
                if (std.mem.eql(u8, key.key, "Escape")) {
                    if (input.control == .menu) return .dismiss;
                    if (text) return .cancel;
                }
                if (input.control == .grip) {
                    if (std.mem.eql(u8, key.key, "ArrowUp")) return .up;
                    if (std.mem.eql(u8, key.key, "ArrowDown")) return .down;
                }
                if (!text or !std.mem.eql(u8, key.key, "Enter")) return .native;
                if (input.control == .multiline and !key.control_or_meta) return .native;
                if (!input.valid) return .report;
                return if (input.changed) .submit else .blur;
            },
        }
    }
};

test "editing decisions respect native keys, IME, validation and duplicate blur" {
    const enter = Edit.Event{ .keydown = .{ .key = "Enter" } };
    const escape = Edit.Event{ .keydown = .{ .key = "Escape" } };
    const expect = std.testing.expectEqual;
    for ([_]Edit.Control{ .text, .multiline }) |control| {
        try expect(Edit.Command.cancel, Edit.decide(.{ .control = control, .event = escape, .changed = true, .valid = false }));
        try expect(Edit.Command.native, Edit.decide(.{ .control = control, .event = .focusout }));
        try expect(Edit.Command.commit, Edit.decide(.{ .control = control, .event = .focusout, .changed = true }));
        try expect(Edit.Command.restore, Edit.decide(.{ .control = control, .event = .change, .changed = true, .valid = false }));
        try expect(Edit.Command.native, Edit.decide(.{ .control = control, .event = .{ .keydown = .{ .key = "Tab" } } }));
        try expect(Edit.Command.native, Edit.decide(.{ .control = control, .event = .{ .keydown = .{ .key = "Enter", .composing = true } }, .changed = true }));
    }
    try expect(Edit.Command.submit, Edit.decide(.{ .control = .text, .event = enter, .changed = true }));
    try expect(Edit.Command.blur, Edit.decide(.{ .control = .text, .event = enter }));
    try expect(Edit.Command.report, Edit.decide(.{ .control = .text, .event = enter, .valid = false }));
    try expect(Edit.Command.native, Edit.decide(.{ .control = .multiline, .event = enter, .changed = true }));
    try expect(Edit.Command.submit, Edit.decide(.{ .control = .multiline, .event = .{ .keydown = .{ .key = "Enter", .control_or_meta = true } }, .changed = true }));
    try expect(Edit.Command.native, Edit.decide(.{ .control = .choice, .event = escape }));
    try expect(Edit.Command.commit, Edit.decide(.{ .control = .choice, .event = .change, .changed = true }));
    try expect(Edit.Command.native, Edit.decide(.{ .control = .choice, .event = .focusout, .changed = true }));
    try expect(Edit.Command.dismiss, Edit.decide(.{ .control = .menu, .event = escape }));
    try expect(Edit.Command.up, Edit.decide(.{ .control = .grip, .event = .{ .keydown = .{ .key = "ArrowUp" } } }));
    try expect(Edit.Command.down, Edit.decide(.{ .control = .grip, .event = .{ .keydown = .{ .key = "ArrowDown" } } }));
    try expect(Edit.Command.native, Edit.decide(.{ .control = .grip, .event = .{ .keydown = .{ .key = "unknown" } } }));
}

pub const Writer = struct {
    const Kind = Reconcile.Kind;
    const Identity = struct { kind: Kind, owner: u32 };
    output: *Html,
    count: usize = 0,
    finished: bool = false,
    identities: [max_requests]Identity = undefined,

    pub fn init(output: *Html) Writer {
        output.add("[");
        return .{ .output = output };
    }
    fn request(self: *Writer, value: anytype) void {
        if (self.finished or self.count == max_requests) {
            self.output.failed = true;
            return;
        }
        const identity = Identity{ .kind = comptime std.meta.stringToEnum(Kind, value.kind).?, .owner = if (@hasField(@TypeOf(value), "owner")) value.owner else if (@hasField(@TypeOf(value), "node")) value.node else 0 };
        for (self.identities[0..self.count]) |old| if (std.meta.eql(old, identity)) {
            self.output.failed = true;
            return;
        };
        self.identities[self.count] = identity;
        if (self.count > 0) self.output.add(",");
        self.count += 1;
        var stream = self.output.openStream();
        std.json.Stringify.value(value, .{}, &stream.writer) catch {
            self.output.failed = true;
        };
        stream.finish();
        if (self.output.len > max_bytes) self.output.failed = true;
    }
    fn positive(self: *Writer, value: u32) bool {
        if (value == 0) self.output.failed = true;
        return value > 0;
    }
    fn key(self: *Writer, value: []const u8) bool {
        if (value.len == 0 or value.len > max_key_bytes) {
            self.output.failed = true;
            return false;
        }
        for (value) |c| if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_' or c == '.')) {
            self.output.failed = true;
            return false;
        };
        return true;
    }
    pub fn dialog(self: *Writer, input: struct { node: u32, open: bool, cancel: u32, revision: u32 = 0 }) void {
        if (!self.positive(input.node) or !self.positive(input.cancel)) return;
        if (input.open and !self.positive(input.revision)) return;
        self.request(.{ .kind = "dialog", .node = input.node, .open = input.open, .cancel = input.cancel, .revision = input.revision });
    }
    pub fn focus(self: *Writer, input: struct { owner: u32, node: u32, revision: u32, mode: FocusMode = .preserve_scroll, guard: Guard = .always }) void {
        if (!self.positive(input.owner) or !self.positive(input.node) or !self.positive(input.revision)) return;
        self.request(.{ .kind = "focus", .owner = input.owner, .node = input.node, .revision = input.revision, .mode = input.mode, .guard = input.guard });
    }
    pub fn scroll(self: *Writer, input: struct { owner: u32, revision: u32, x: u32 = 0, y: u32 = 0 }) void {
        if (!self.positive(input.owner) or !self.positive(input.revision)) return;
        if (input.x > max_scroll or input.y > max_scroll) {
            self.output.failed = true;
            return;
        }
        self.request(.{ .kind = "scroll", .owner = input.owner, .revision = input.revision, .x = input.x, .y = input.y });
    }
    pub fn scheme(self: *Writer, input: struct { value: Scheme, key: []const u8, revision: u32 = 0 }) void {
        if (!self.key(input.key)) return;
        self.request(.{ .kind = "scheme", .value = input.value, .key = input.key, .revision = input.revision });
    }
    pub fn frame(self: *Writer, input: struct { owner: u32, revision: u32, event: u32 }) void {
        if (!self.positive(input.owner) or !self.positive(input.revision) or !self.positive(input.event)) return;
        self.request(.{ .kind = "frame", .owner = input.owner, .revision = input.revision, .event = input.event });
    }
    pub fn preferences(self: *Writer, input: struct { owner: u32, event: u32, key: []const u8 }) void {
        if (!self.positive(input.owner) or !self.positive(input.event) or !self.key(input.key)) return;
        self.request(.{ .kind = "preferences", .owner = input.owner, .event = input.event, .key = input.key });
    }
    pub fn finish(self: *Writer) void {
        if (self.finished) {
            self.output.failed = true;
            return;
        }
        self.output.add("]");
        self.finished = true;
        if (self.output.len > max_bytes) self.output.failed = true;
    }
};

test "browser requests serialize finite state and reject invalid candidates" {
    var bytes: [max_bytes]u8 = undefined;
    var output = Html{ .buffer = &bytes };
    var writer = Writer.init(&output);
    writer.dialog(.{ .node = 4, .open = true, .cancel = 2, .revision = 1 });
    writer.focus(.{ .owner = 1, .node = 5, .revision = 1, .guard = .if_body });
    writer.frame(.{ .owner = 1, .revision = 7, .event = 1 });
    writer.preferences(.{ .owner = 2, .event = 3, .key = "appearance" });
    writer.scheme(.{ .value = .dark, .key = "appearance", .revision = 1 });
    writer.scroll(.{ .owner = 1, .revision = 1 });
    writer.finish();
    try std.testing.expect(!output.failed);
    const parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, output.slice(), .{});
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 6), parsed.value.array.items.len);
    output = .{ .buffer = &bytes };
    writer = Writer.init(&output);
    writer.scheme(.{ .value = .light, .key = "bad key" });
    try std.testing.expect(output.failed);
    output = .{ .buffer = &bytes };
    writer = Writer.init(&output);
    writer.frame(.{ .owner = 0, .revision = 1, .event = 1 });
    try std.testing.expect(output.failed);
    output = .{ .buffer = &bytes };
    writer = Writer.init(&output);
    writer.frame(.{ .owner = 1, .revision = 1, .event = 1 });
    writer.frame(.{ .owner = 1, .revision = 2, .event = 1 });
    try std.testing.expect(output.failed);
}
test "browser request capacity failure is isolated to caller candidate storage" {
    var tiny: [12]u8 = undefined;
    var output = Html{ .buffer = &tiny };
    var writer = Writer.init(&output);
    writer.dialog(.{ .node = 1, .open = true, .cancel = 1, .revision = 1 });
    writer.finish();
    try std.testing.expect(output.failed);
    var bytes: [max_bytes]u8 = undefined;
    output = .{ .buffer = &bytes };
    writer = Writer.init(&output);
    for (0..max_requests + 1) |i| writer.frame(.{ .owner = @intCast(i + 1), .revision = 1, .event = 1 });
    writer.finish();
    try std.testing.expect(output.failed);
    output = .{ .buffer = &bytes };
    writer = Writer.init(&output);
    writer.frame(.{ .owner = 1, .revision = 1, .event = 1 });
    writer.finish();
    try std.testing.expect(!output.failed);
}
