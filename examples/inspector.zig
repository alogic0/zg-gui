//! Example-only inspector. Its own UI never changes the workspace's last render.
const std = @import("std");
const gui = @import("zg_gui");

const limit = 24;
const Op = enum {
    T,
    V,
    C,
    A,
    R,
    H,
    J,
    D,
    M,
    F,

    fn label(self: Op) []const u8 {
        return switch (self) {
            .T => "Set text",
            .V => "Set value",
            .C => "Set checked",
            .A => "Set attribute",
            .R => "Clear attribute",
            .H => "Replace children",
            .J => "Append",
            .D => "Remove",
            .M => "Move",
            .F => "Focus",
        };
    }
};
const Command = struct { op: Op, node: u32 };
const Input = struct { mode: gui.patch.RenderMode, stream: []const u8 };

fn nodeId(field: []const u8) !u32 {
    for (field) |byte| if (!std.ascii.isDigit(byte)) return error.InvalidCommand;
    return std.fmt.parseUnsigned(u32, field, 10) catch error.InvalidCommand;
}

// Validate framing only. The host already handled payloads and target types.
// Only the opcode and node number survive parsing, never a slice of user data.
fn command(line: []const u8) !Command {
    if (std.mem.indexOfScalar(u8, line, '\r') != null) return error.InvalidCommand;
    var fields = std.mem.splitScalar(u8, line, '\t');
    const op = std.meta.stringToEnum(Op, fields.first()) orelse return error.InvalidCommand;
    const node = try nodeId(fields.next() orelse return error.InvalidCommand);
    const value = fields.next();
    switch (op) {
        .D => if (value != null) return error.InvalidCommand,
        .F => if (value) |target| {
            if (!std.mem.eql(u8, target, "nearest") and !std.mem.eql(u8, target, "end")) return error.InvalidCommand;
        },
        .T, .V, .H, .J => {
            const text = value orelse return error.InvalidCommand;
            if (text.len < 2 or text[0] != '"' or text[text.len - 1] != '"') return error.InvalidCommand;
        },
        .C => {
            const flag = value orelse return error.InvalidCommand;
            if (!std.mem.eql(u8, flag, "true") and !std.mem.eql(u8, flag, "false")) return error.InvalidCommand;
        },
        .A, .R => {
            if ((value orelse return error.InvalidCommand).len == 0) return error.InvalidCommand;
            if (op == .A and fields.next() == null) return error.InvalidCommand;
        },
        .M => {
            _ = try nodeId(value orelse return error.InvalidCommand);
            const placement = fields.next() orelse return error.InvalidCommand;
            _ = std.meta.stringToEnum(gui.patch.Placement, placement) orelse return error.InvalidCommand;
        },
    }
    if (fields.next() != null) return error.InvalidCommand;
    return .{ .op = op, .node = node };
}

const Preview = struct {
    prefix: [limit]Command = undefined,
    count: usize = 0,

    fn commands(self: *const Preview) []const Command {
        return self.prefix[0..@min(limit, self.count)];
    }
};

fn readPreview(input: Input) !Preview {
    if (input.stream.len > std.math.maxInt(u32)) return error.Overflow;
    var result = Preview{};
    if (input.mode == .patch) {
        var bytes = input.stream;
        while (bytes.len != 0) {
            const line, const rest = std.mem.cutScalar(u8, bytes, '\n') orelse return error.InvalidCommand;
            const item = try command(line);
            if (result.count < limit) result.prefix[result.count] = item;
            result.count += 1;
            bytes = rest;
        }
    }
    return result;
}

pub fn summarize(input: Input, buffer: []u8) !u32 {
    const preview = try readPreview(input);
    var out = gui.html.Writer{ .buffer = buffer };
    out.print("{{\"mode\":\"{s}\",\"bytes\":{d},\"count\":{d},\"commands\":[", .{ @tagName(input.mode), input.stream.len, preview.count });
    for (preview.commands(), 0..) |item, index| {
        if (index != 0) out.add(",");
        out.print("{{\"op\":\"{s}\",\"node\":{d}}}", .{ @tagName(item.op), item.node });
    }
    out.add("]}");
    if (out.failed) return error.NoSpaceLeft;
    return @intCast(out.len);
}

// Nothing from an editable field enters the view. The browser supplies only
// the event name and a one-based command position (zero for a live element).
const Text = []const u8;
const Step = enum { edit, move, filter };
const Event = enum { patch, toggle, close, pause, next, move, edit, how, link, guide_edit, guide_move, guide_filter, locate, hidden };
const Effect = enum { none, heading, select, edit, up, down, filter, guide, highlight, hidden };

pub const Context = struct {
    render: Input,
    selected: u32 = 0,
    following: u32 = 0,
    first: bool = false,
    manual: bool = true,
    filtered: bool = false,
    visible: usize = 0,
};

const Entry = struct { op: Op, node: u32, label: Text };
const Report = struct {
    mode: gui.patch.RenderMode,
    bytes: usize,
    count: usize,
    commands: []const Entry,
    summary: Text,
    heading: Text,
    live: bool,
};
const View = struct {
    open: bool,
    how: bool,
    paused: bool,
    controls: enum { none, shortcuts, steps },
    step: ?Step,
    status: Text,
    hint: Text,
    state: Text,
    pause: Text,
    filter: Text,
    move: Text,
    canNext: bool,
    canEdit: bool,
    canMove: bool,
    effect: Effect = .none,
    value: u32 = 0,
    report: ?Report = null,
};

const initial_status = "Each step uses your current tasks and opens the DOM inspector.";
const edit_hint = "Type a new name and press Enter to see Set value. Esc cancels the edit.";
const move_hint = "Select a Move command to locate the same row in its new position.";
const empty_hint = "No tasks are visible. Clear the filters or add a task first.";
const order_hint = "Show at least two tasks and choose Manual order to move a row.";

pub const Panel = struct {
    open: bool = false,
    paused: bool = false,
    how: bool = false,
    step: ?Step = null,
    status: Text = initial_status,
    pending: ?union(enum) { move, filter: usize } = null,

    // A guided action runs through the same button as a normal action. Its
    // synchronous workspace patch supplies the outcome shown to the visitor.
    fn outcome(self: *Panel, context: Context) ?Text {
        const pending = self.pending orelse return null;
        self.pending = null;
        self.status = switch (pending) {
            .move => move_hint,
            .filter => |before| if (before == context.visible)
                "No rows changed. Try clearing the search or changing a task’s status."
            else if (context.filtered)
                "Remove took rows out of the table. Choose Restore to bring them back."
            else
                "Append brought rows back with their saved values.",
        };
        return self.status;
    }

    fn transition(self: *Panel, event: Event, context: Context) !View {
        var effect: Effect = .none;
        var value: u32 = 0;
        var hint: Text = "";
        const can_move = context.manual and context.following != 0;
        const guided: ?Step = switch (event) {
            .guide_edit => .edit,
            .guide_move => .move,
            .guide_filter => .filter,
            else => null,
        };
        if (guided) |step| {
            if (!self.how) return error.InvalidEvent;
            self.step = step;
            self.open = true;
            self.paused = false;
        }
        switch (event) {
            .next, .move, .edit, .locate, .hidden => if (!self.open or self.paused) return error.InvalidEvent,
            else => {},
        }
        switch (event) {
            .patch => hint = self.outcome(context) orelse "",
            .toggle, .close => {
                self.open = event == .toggle and !self.open;
                self.paused = false;
                if (self.open) effect = .heading;
            },
            .pause => {
                if (!self.open) return error.InvalidEvent;
                self.paused = !self.paused;
            },
            .how, .link => {
                self.how = event == .link or !self.how;
                if (!self.how) {
                    self.step = null;
                    self.status = initial_status;
                }
                if (event == .link) effect = .guide;
            },
            .next => if (context.following != 0) {
                effect = .select;
                value = context.following;
            },
            .guide_edit, .edit => {
                hint = empty_hint;
                if (context.selected != 0) {
                    effect = .edit;
                    value = context.selected;
                    hint = edit_hint;
                }
            },
            .guide_move, .move => {
                if (can_move) {
                    effect = if (context.first) .down else .up;
                    value = context.selected;
                    if (guided != null) self.pending = .move;
                } else {
                    hint = if (context.visible == 0) empty_hint else order_hint;
                }
            },
            .guide_filter => {
                effect = .filter;
                value = if (context.filtered) 0 else 2;
                self.pending = .{ .filter = context.visible };
            },
            .locate => effect = .highlight,
            .hidden => {
                effect = .hidden;
                hint = "This target is hidden in the current layout.";
            },
        }
        if (guided != null and hint.len != 0) self.status = hint;
        return .{
            .open = self.open,
            .how = self.how,
            .paused = self.paused,
            .controls = if (!self.open or self.paused) .none else if (self.step == null) .shortcuts else .steps,
            .step = self.step,
            .status = self.status,
            .hint = if (self.paused) "This update is frozen. Resume to see the latest changes." else hint,
            .state = if (self.paused) "Paused" else "Live",
            .pause = if (self.paused) "Resume" else "Pause",
            .filter = if (context.filtered) "3. Restore" else "3. Filter",
            .move = if (can_move and context.first) "Move down" else "Move up",
            .canNext = context.following != 0,
            .canEdit = context.selected != 0,
            .canMove = can_move,
            .effect = effect,
            .value = value,
        };
    }

    pub const Request = struct { name: Text, detail: u32 = 0, context: Context };
    pub fn present(self: *Panel, request: Request, buffer: []u8) !u32 {
        var writer = std.Io.Writer.fixed(buffer);
        const key = std.mem.startsWith(u8, request.name, "key.");
        if (request.detail > limit or (request.detail != 0 and !std.mem.eql(u8, request.name, "locate"))) return error.InvalidEvent;
        if (key and !std.mem.eql(u8, request.name, "key.Escape")) {
            try writer.writeAll("null");
            return @intCast(writer.end);
        }
        const event = if (key) Event.close else std.meta.stringToEnum(Event, request.name) orelse return error.InvalidEvent;
        var candidate = self.*;
        var view = try candidate.transition(event, request.context);
        var items: [limit]Entry = undefined;
        var summary: [64]u8 = undefined;
        if (view.open and !view.paused and event != .hidden) {
            const render = request.context.render;
            const preview = try readPreview(render);
            if (event == .locate) {
                view.hint = try locationHint(&preview, request.detail);
            } else {
                for (preview.commands(), 0..) |item, i| {
                    items[i] = .{ .op = item.op, .node = item.node, .label = item.op.label() };
                }
                view.report = .{
                    .mode = render.mode,
                    .bytes = render.stream.len,
                    .count = preview.count,
                    .live = preview.count == 0,
                    .commands = items[0..preview.commands().len],
                    .summary = if (render.mode == .full)
                        try std.fmt.bufPrint(&summary, "Full render · {d} bytes", .{render.stream.len})
                    else
                        try std.fmt.bufPrint(&summary, "{d} command{s} · {d} bytes", .{ preview.count, if (preview.count == 1) @as(Text, "") else "s", render.stream.len }),
                    .heading = if (preview.count == 0) "Live workspace elements" else "Commands in execution order",
                };
                if (view.hint.len == 0) view.hint = reportHint(preview.count, view.canNext);
            }
        }
        try std.json.Stringify.value(view, .{}, &writer);
        self.* = candidate;
        return @intCast(writer.end);
    }
};

fn locationHint(preview: *const Preview, index: usize) !Text {
    if (index == 0 and preview.count == 0) return "This is a live element. Change the workspace to trace an update.";
    if (index == 0 or index > preview.commands().len) return error.InvalidEvent;
    return switch (preview.prefix[index - 1].op) {
        .M => "The same element moved. Its browser state stayed intact.",
        .D => error.InvalidEvent,
        else => "The highlighted element received this command.",
    };
}

fn reportHint(count: usize, can_next: bool) Text {
    if (count > limit) return std.fmt.comptimePrint("First {d} shown. Select a command to locate its target.", .{limit});
    if (count != 0) return "Select a command to locate its target.";
    return if (can_next) "Inspect a live element or try Next task to see Zig’s commands." else "Inspect a live element or change the workspace to see commands.";
}

test "inspection keeps only kinds and decimal node IDs" {
    var buffer: [1024]u8 = undefined;
    const stream = "T\t20\t\"private\\ttext\"\nM\t2\t17\tbefore\nD\t4294967295\n";
    const length = try summarize(.{ .mode = .patch, .stream = stream }, &buffer);
    try std.testing.expectEqualStrings(std.fmt.comptimePrint(
        \\{{"mode":"patch","bytes":{d},"count":3,"commands":[{{"op":"T","node":20}},{{"op":"M","node":2}},{{"op":"D","node":4294967295}}]}}
    , .{stream.len}), buffer[0..length]);
    const empty = try summarize(.{ .mode = .patch, .stream = "" }, &buffer);
    try std.testing.expectEqualStrings(
        \\{"mode":"patch","bytes":0,"count":0,"commands":[]}
    , buffer[0..empty]);
}

test "inspection counts and validates beyond its bounded preview" {
    var buffer: [1024]u8 = undefined;
    const stream = comptime blk: {
        var bytes: []const u8 = "";
        for (0..24) |_| bytes = bytes ++ "A\t4294967295\thidden\t\n";
        break :blk bytes ++ "F\t1\tend\n";
    };
    const length = try summarize(.{ .mode = .patch, .stream = stream }, &buffer);
    const summary = buffer[0..length];
    try std.testing.expectEqual(24, std.mem.count(u8, summary, "\"op\":\"A\""));
    try std.testing.expect(std.mem.indexOf(u8, summary, "\"count\":25,") != null);
    try std.testing.expect(std.mem.indexOf(u8, summary, "\"op\":\"F\"") == null);
    try std.testing.expectError(error.InvalidCommand, summarize(.{ .mode = .patch, .stream = stream ++ "?\t3\n" }, &buffer));
    try std.testing.expectError(error.NoSpaceLeft, summarize(.{ .mode = .patch, .stream = stream }, buffer[0..20]));
}

test "inspection accepts each command shape and drops all payloads" {
    const stream = "T\t1\t\"private\"\nV\t2\t\"private\"\nC\t3\tfalse\nA\t4\tclass\tprivate\nR\t5\thidden\n" ++
        "H\t6\t\"<p>private</p>\"\nJ\t7\t\"private\"\nD\t8\nM\t9\t8\tafter\nF\t10\nF\t11\tnearest\nF\t12\tend\n";
    var buffer: [1024]u8 = undefined;
    const len = try summarize(.{ .mode = .patch, .stream = stream }, &buffer);
    const summary = buffer[0..len];
    try std.testing.expectEqual(12, std.mem.count(u8, summary, "\"op\":"));
    for ([_][]const u8{ "private", "false", "class", "hidden", "after", "nearest", "end" }) |payload| {
        try std.testing.expect(std.mem.indexOf(u8, summary, payload) == null);
    }
}

test "inspection rejects malformed commands and integer overflow" {
    var buffer: [1024]u8 = undefined;
    for ([_][]const u8{
        "\n",                        "D\t1",            "D\t\n",            "DD\t3\n",          "D\t+1\n",   "D\t1_2\n", "D\t4294967296\n",
        "D\t4\t5\n",                 "F\t4\tother\n",   "T\t1\tunquoted\n", "V\t2\t\"x\"\t3\n", "C\t1\t1\n", "R\t1\t\n", "A\t1\tfoo\n",
        "M\t1\t4294967296\tafter\n", "M\t1\t2\tnear\n",
    }) |stream| try std.testing.expectError(error.InvalidCommand, summarize(.{ .mode = .patch, .stream = stream }, &buffer));
}

const fixture = Context{
    .render = .{ .mode = .patch, .stream = "V\t54\t\"private\"\nM\t53\t12\tbefore\nD\t85\n" },
    .selected = 3,
    .following = 7,
    .visible = 5,
};

test "guided actions use current visible order and report the result of the real patch" {
    var panel = Panel{};
    try std.testing.expectError(error.InvalidEvent, panel.transition(.guide_edit, fixture));
    const link = try panel.transition(.link, fixture);
    try std.testing.expect(link.how and !link.open and link.effect == .guide);
    const edit = try panel.transition(.guide_edit, fixture);
    try std.testing.expect(edit.open and edit.controls == .steps and edit.effect == .edit and edit.value == 3);
    try std.testing.expectEqualStrings(edit_hint, edit.hint);
    const move = try panel.transition(.guide_move, fixture);
    try std.testing.expect(move.effect == .up and move.value == 3);
    const moved = try panel.transition(.patch, fixture);
    try std.testing.expectEqualStrings(move_hint, moved.hint);
    try std.testing.expectEqualStrings("", (try panel.transition(.patch, fixture)).hint);
    const filter = try panel.transition(.guide_filter, fixture);
    try std.testing.expect(filter.effect == .filter and filter.value == 2);
    var filtered = fixture;
    filtered.filtered = true;
    filtered.visible = 2;
    const narrowed = try panel.transition(.patch, filtered);
    try std.testing.expect(std.mem.startsWith(u8, narrowed.hint, "Remove"));
    try std.testing.expectEqualStrings("3. Restore", narrowed.filter);
    const restore = try panel.transition(.guide_filter, filtered);
    try std.testing.expect(restore.effect == .filter and restore.value == 0);
    try std.testing.expect(std.mem.startsWith(u8, (try panel.transition(.patch, fixture)).hint, "Append"));
    _ = try panel.transition(.guide_filter, fixture);
    try std.testing.expect(std.mem.startsWith(u8, (try panel.transition(.patch, fixture)).hint, "No rows"));
    const closed = try panel.transition(.how, fixture);
    try std.testing.expect(!closed.how and closed.open and closed.step == null and closed.controls == .shortcuts);
}

test "panel shortcuts respect ordering, single row, paused and empty states" {
    var panel = Panel{};
    try std.testing.expectError(error.InvalidEvent, panel.transition(.pause, fixture));
    const open = try panel.transition(.toggle, fixture);
    try std.testing.expect(open.open and open.canMove and open.canNext and open.effect == .heading);
    const next = try panel.transition(.next, fixture);
    try std.testing.expect(next.effect == .select and next.value == 7);
    var context = fixture;
    context.first = true;
    try std.testing.expectEqual(Effect.down, (try panel.transition(.move, context)).effect);
    context.manual = false;
    _ = try panel.transition(.how, context);
    const blocked = try panel.transition(.guide_move, context);
    try std.testing.expect(!blocked.canMove and blocked.effect == .none);
    try std.testing.expectEqualStrings(order_hint, blocked.status);
    context.following = 0;
    context.visible = 1;
    const one = try panel.transition(.next, context);
    try std.testing.expect(!one.canNext and one.canEdit and one.effect == .none);
    context.selected = 0;
    context.visible = 0;
    const empty = try panel.transition(.guide_edit, context);
    try std.testing.expect(!empty.canEdit and empty.effect == .none);
    try std.testing.expectEqualStrings(empty_hint, empty.hint);
    const frozen = try panel.transition(.pause, context);
    try std.testing.expect(frozen.paused and frozen.controls == .none);
    try std.testing.expectError(error.InvalidEvent, panel.transition(.move, context));
    try std.testing.expect(!(try panel.transition(.pause, context)).paused);
}

test "panel validates diagnostics before publication and never emits task content" {
    var panel = Panel{};
    var buffer: [4096]u8 = undefined;
    const open = Panel.Request{ .name = "toggle", .context = fixture };
    try std.testing.expectError(error.WriteFailed, panel.present(open, buffer[0..6]));
    try std.testing.expect(!panel.open);
    var malformed = fixture;
    malformed.render.stream = "D\tnan\n";
    try std.testing.expectError(error.InvalidCommand, panel.present(.{ .name = "toggle", .context = malformed }, &buffer));
    try std.testing.expect(!panel.open);
    const report = buffer[0..try panel.present(open, &buffer)];
    try std.testing.expect(std.mem.indexOf(u8, report, "private") == null);
    try std.testing.expect(std.mem.indexOf(u8, report, "Set value") != null);
    const preview = try readPreview(fixture.render);
    try std.testing.expect(std.mem.startsWith(u8, try locationHint(&preview, 2), "The same element moved"));
    for ([_]u32{ 0, 3, 4, 25 }) |index| {
        try std.testing.expectError(error.InvalidEvent, panel.present(.{ .name = "locate", .detail = index, .context = fixture }, &buffer));
    }
    try std.testing.expectError(error.InvalidEvent, panel.present(.{ .name = "unknown", .context = fixture }, &buffer));
    try std.testing.expectError(error.InvalidEvent, panel.present(.{ .name = "close", .detail = 1, .context = fixture }, &buffer));
    const ignored = try panel.present(.{ .name = "key.Enter", .context = fixture }, &buffer);
    try std.testing.expectEqualStrings("null", buffer[0..ignored]);
    try std.testing.expect(panel.open);
    _ = try panel.present(.{ .name = "pause", .context = malformed }, &buffer);
    const frozen = buffer[0..try panel.present(.{ .name = "patch", .context = malformed }, &buffer)];
    try std.testing.expect(std.mem.indexOf(u8, frozen, "\"report\":null") != null);
    _ = try panel.present(.{ .name = "key.Escape", .context = malformed }, &buffer);
    try std.testing.expect(!panel.open and !panel.paused);
}

test "panel displays only the bounded command prefix and keeps report labels accurate" {
    var panel = Panel{};
    var buffer: [4096]u8 = undefined;
    var context = fixture;
    context.render.stream = comptime blk: {
        var bytes: []const u8 = "";
        for (0..25) |_| bytes = bytes ++ "H\t4294967295\t\"private\"\n";
        break :blk bytes;
    };
    const report = buffer[0..try panel.present(.{ .name = "toggle", .context = context }, &buffer)];
    try std.testing.expectEqual(limit, std.mem.count(u8, report, "Replace children"));
    try std.testing.expect(std.mem.indexOf(u8, report, "First 24 shown") != null);
    try std.testing.expect(std.mem.indexOf(u8, report, "25 commands") != null);
    context.render = .{ .mode = .full, .stream = "private" };
    const full = buffer[0..try panel.present(.{ .name = "patch", .context = context }, &buffer)];
    try std.testing.expect(std.mem.indexOf(u8, full, "Full render · 7 bytes") != null);
    try std.testing.expect(std.mem.indexOf(u8, full, "private") == null);
    const live = buffer[0..try panel.present(.{ .name = "locate", .context = context }, &buffer)];
    try std.testing.expect(std.mem.indexOf(u8, live, "live element") != null);
    context.render = .{ .mode = .patch, .stream = "T\t1\t\"a\"\n" };
    const one = buffer[0..try panel.present(.{ .name = "patch", .context = context }, &buffer)];
    try std.testing.expect(std.mem.indexOf(u8, one, "1 command · 8 bytes") != null);
}
