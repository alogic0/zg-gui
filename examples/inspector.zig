//! Example-only inspector. Its own UI never changes the workspace's last render.
const std = @import("std");
const gui = @import("zg_gui");

const ui = @import("inspector_view.zig");
const limit = ui.limit;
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
// the event name and a one-based position in the current list.
const Text = []const u8;
const Step = ui.Step;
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

const Transition = struct {
    view: ui.View,
    effect: Effect = .none,
    value: u32 = 0,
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

    fn transition(self: *Panel, event: Event, context: Context) !Transition {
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
            .view = .{
                .open = self.open,
                .paused = self.paused,
                .shortcuts = self.open and !self.paused and self.step == null,
                .steps = self.open and !self.paused and self.step != null,
                .step = self.step,
                .hint = if (self.paused) "This update is frozen. Resume to see the latest changes." else hint,
                .state = if (self.paused) "Paused" else "Live",
                .pause = if (self.paused) "Resume" else "Pause",
                .filter = if (context.filtered) "3. Restore" else "3. Filter",
                .move = if (can_move and context.first) "Move down" else "Move up",
                .can_next = context.following != 0,
                .can_edit = context.selected != 0,
                .can_move = can_move,
            },
            .effect = effect,
            .value = value,
        };
    }

    pub const Request = struct { name: Text, detail: u32 = 0, context: Context };
};

// Only structural observations cross from the workspace DOM to the inspector.
// Copy them before the next browser call reuses the exchange buffer.
const Target = struct {
    node: u32,
    description: [64]u8 = undefined,
    description_len: u8 = 0,
    label: [24]u8 = undefined,
    label_len: u8 = 0,

    fn observe(node: u32, text: Text) !Target {
        var target = Target{ .node = node };
        if (text.len == 0) return target;
        const label, const description = std.mem.cutScalar(u8, text, '\t') orelse return error.InvalidTarget;
        if (label.len > target.label.len or description.len == 0 or description.len > target.description.len) return error.InvalidTarget;
        for (label) |ch| if (!std.ascii.isAlphabetic(ch) and ch != ' ') return error.InvalidTarget;
        for (description) |ch| {
            if (!std.ascii.isAlphanumeric(ch) and std.mem.indexOfScalar(u8, "-_#.[=\"]", ch) == null) return error.InvalidTarget;
        }
        @memcpy(target.label[0..label.len], label);
        @memcpy(target.description[0..description.len], description);
        target.label_len = @intCast(label.len);
        target.description_len = @intCast(description.len);
        return target;
    }
};

const Report = struct {
    mode: gui.patch.RenderMode = .full,
    bytes: usize = 0,
    preview: Preview = .{},
    targets: [limit]Target = undefined,
    len: usize = 0,
    pressed: u32 = 0,

    fn add(self: *Report, node: u32, text: Text) !void {
        if (self.len == limit) return error.InvalidTarget;
        const target = try Target.observe(node, text);
        if (self.preview.count == 0) {
            if (target.label_len == 0) return error.InvalidTarget;
            for (self.targets[0..self.len]) |previous| if (previous.node == node) return error.InvalidTarget;
        } else {
            const commands = self.preview.commands();
            if (self.len >= commands.len or commands[self.len].node != node or target.label_len != 0) return error.InvalidTarget;
        }
        self.targets[self.len] = target;
        self.len += 1;
    }

    fn entry(self: *const Report, i: usize) ui.Entry {
        const target = &self.targets[i];
        const op: ?Op = if (self.preview.count == 0) null else self.preview.prefix[i].op;
        return .{
            .position = @intCast(i + 1),
            .node = target.node,
            .op = if (op) |kind| @tagName(kind) else null,
            .label = if (op) |kind| kind.label() else target.label[0..target.label_len],
            .description = if (op == .D) "Removed node" else if (target.description_len == 0) "Unavailable" else target.description[0..target.description_len],
            .disabled = op == .D or target.description_len == 0,
            .pressed = self.pressed == i + 1,
        };
    }

    fn locate(self: *Report, position: u32) !Text {
        if (position == 0 or position > self.len or self.entry(position - 1).disabled) return error.InvalidEvent;
        self.pressed = position;
        if (self.preview.count == 0) return "This is a live element. Change the workspace to trace an update.";
        return switch (self.preview.prefix[position - 1].op) {
            .M => "The same element moved. Its browser state stayed intact.",
            else => "The highlighted element received this command.",
        };
    }

    fn summary(self: *const Report, buffer: []u8) !Text {
        if (self.mode == .full) return std.fmt.bufPrint(buffer, "Full render · {d} bytes", .{self.bytes});
        const count = self.preview.count;
        return std.fmt.bufPrint(buffer, "{d} command{s} · {d} bytes", .{ count, if (count == 1) @as(Text, "") else "s", self.bytes });
    }
};

const State = struct {
    panel: Panel = .{},
    report: Report = .{},
};

const Frame = struct {
    state: State,
    view: ui.View,
    refresh: bool,
};

// Stage the control transition and gather browser observations before
// publishing the next snapshot. Never borrow the workspace render across calls.
pub const Controller = struct {
    renderer: ui.Renderer = .{},
    current: State = .{},
    pending: ?Frame = null,

    pub fn init(self: *Controller, output: []u8) !u32 {
        self.* = .{};
        return self.renderer.render(.{}, .full, output);
    }

    pub fn begin(self: *Controller, request: Panel.Request, exchange: []u8) !u32 {
        self.pending = null;
        const key = std.mem.startsWith(u8, request.name, "key.");
        if (request.detail > limit or (request.detail != 0 and !std.mem.eql(u8, request.name, "locate"))) return error.InvalidEvent;
        var writer = std.Io.Writer.fixed(exchange);
        if (key and !std.mem.eql(u8, request.name, "key.Escape")) {
            try writer.writeAll("null");
            return @intCast(writer.end);
        }
        const event = if (key) Event.close else std.meta.stringToEnum(Event, request.name) orelse return error.InvalidEvent;
        var candidate = self.current;
        const change = try candidate.panel.transition(event, request.context);
        var view = change.view;
        const refresh = view.open and !view.paused and event != .hidden and event != .locate;
        var nodes: [limit]u32 = undefined;
        if (!view.open) {
            candidate.report = .{};
        } else if (view.paused) {
            candidate.report.pressed = 0;
        } else if (event == .locate) {
            view.hint = try candidate.report.locate(request.detail);
        } else if (refresh) {
            const source = request.context.render;
            const preview = try readPreview(source);
            candidate.report = .{ .mode = source.mode, .bytes = source.stream.len, .preview = preview };
            for (preview.commands(), 0..) |item, i| nodes[i] = item.node;
            if (view.hint.len == 0) view.hint = reportHint(preview.count, view.can_next);
        }
        // Only effects outside the panel and target queries go to the adapter.
        const targets: ?[]const u32 = if (refresh) nodes[0..candidate.report.preview.commands().len] else null;
        try std.json.Stringify.value(.{
            .open = view.open,
            .how = candidate.panel.how,
            .step = view.step,
            .status = candidate.panel.status,
            .effect = change.effect,
            .value = change.value,
            .targets = targets,
        }, .{}, &writer);
        self.pending = .{ .state = candidate, .view = view, .refresh = refresh };
        return @intCast(writer.end);
    }

    pub fn observe(self: *Controller, node: u32, text: Text) !void {
        const frame = if (self.pending) |*frame| frame else return error.InvalidEvent;
        if (!frame.refresh) return error.InvalidEvent;
        try frame.state.report.add(node, text);
    }

    pub fn render(self: *Controller, output: []u8) !u32 {
        const frame = if (self.pending) |*frame| frame else return error.InvalidEvent;
        const report = &frame.state.report;
        if (report.preview.count != 0 and report.len != report.preview.commands().len) return error.MissingTarget;
        var rows: [limit]ui.Entry = undefined;
        for (0..report.len) |i| rows[i] = report.entry(i);
        var summary: [64]u8 = undefined;
        var view = frame.view;
        view.summary = if (view.open) try report.summary(&summary) else "";
        view.heading = if (report.preview.count == 0) "Live workspace elements" else "Commands in execution order";
        view.entries = rows[0..report.len];
        const length = try self.renderer.render(view, .patch, output);
        self.current = frame.state;
        self.pending = null;
        return length;
    }

    // A malformed stream can have partially changed the panel DOM. Give
    // this host its own full recovery without replaying any workspace action.
    pub fn unavailable(self: *Controller, output: []u8) !u32 {
        const open = if (self.pending) |*frame| frame.state.panel.open else self.current.panel.open;
        const length = try self.renderer.render(.{
            .open = open,
            .summary = "Report unavailable",
            .hint = "The workspace still works. Try another edit or reload the page.",
        }, .full, output);
        self.current.panel.open = open;
        self.current.panel.paused = false;
        self.current.panel.pending = null;
        self.current.report = .{};
        self.pending = null;
        return length;
    }
};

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
    try std.testing.expect(panel.how and !link.view.open and link.effect == .guide);
    const edit = try panel.transition(.guide_edit, fixture);
    try std.testing.expect(edit.view.open and edit.view.steps and edit.effect == .edit and edit.value == 3);
    try std.testing.expectEqualStrings(edit_hint, edit.view.hint);
    const move = try panel.transition(.guide_move, fixture);
    try std.testing.expect(move.effect == .up and move.value == 3);
    const moved = try panel.transition(.patch, fixture);
    try std.testing.expectEqualStrings(move_hint, moved.view.hint);
    try std.testing.expectEqualStrings("", (try panel.transition(.patch, fixture)).view.hint);
    const filter = try panel.transition(.guide_filter, fixture);
    try std.testing.expect(filter.effect == .filter and filter.value == 2);
    var filtered = fixture;
    filtered.filtered = true;
    filtered.visible = 2;
    const narrowed = try panel.transition(.patch, filtered);
    try std.testing.expect(std.mem.startsWith(u8, narrowed.view.hint, "Remove"));
    try std.testing.expectEqualStrings("3. Restore", narrowed.view.filter);
    const restore = try panel.transition(.guide_filter, filtered);
    try std.testing.expect(restore.effect == .filter and restore.value == 0);
    try std.testing.expect(std.mem.startsWith(u8, (try panel.transition(.patch, fixture)).view.hint, "Append"));
    _ = try panel.transition(.guide_filter, fixture);
    try std.testing.expect(std.mem.startsWith(u8, (try panel.transition(.patch, fixture)).view.hint, "No rows"));
    const closed = try panel.transition(.how, fixture);
    try std.testing.expect(!panel.how and closed.view.open and panel.step == null and closed.view.shortcuts);
}

test "panel shortcuts respect ordering, single row, paused and empty states" {
    var panel = Panel{};
    try std.testing.expectError(error.InvalidEvent, panel.transition(.pause, fixture));
    const open = try panel.transition(.toggle, fixture);
    try std.testing.expect(open.view.open and open.view.can_move and open.view.can_next and open.effect == .heading);
    const next = try panel.transition(.next, fixture);
    try std.testing.expect(next.effect == .select and next.value == 7);
    var context = fixture;
    context.first = true;
    try std.testing.expectEqual(Effect.down, (try panel.transition(.move, context)).effect);
    context.manual = false;
    _ = try panel.transition(.how, context);
    const blocked = try panel.transition(.guide_move, context);
    try std.testing.expect(!blocked.view.can_move and blocked.effect == .none);
    try std.testing.expectEqualStrings(order_hint, panel.status);
    context.following = 0;
    context.visible = 1;
    const one = try panel.transition(.next, context);
    try std.testing.expect(!one.view.can_next and one.view.can_edit and one.effect == .none);
    context.selected = 0;
    context.visible = 0;
    const empty = try panel.transition(.guide_edit, context);
    try std.testing.expect(!empty.view.can_edit and empty.effect == .none);
    try std.testing.expectEqualStrings(empty_hint, empty.view.hint);
    const frozen = try panel.transition(.pause, context);
    try std.testing.expect(frozen.view.paused and !frozen.view.steps and !frozen.view.shortcuts);
    try std.testing.expectError(error.InvalidEvent, panel.transition(.move, context));
    try std.testing.expect(!(try panel.transition(.pause, context)).view.paused);
}

test "panel publishes only complete observations and never emits task content" {
    var panel = Controller{};
    var output: [32 * 1024]u8 = undefined;
    var buffer: [4096]u8 = undefined;
    _ = try panel.init(&output);
    const open = Panel.Request{ .name = "toggle", .context = fixture };
    try std.testing.expectError(error.WriteFailed, panel.begin(open, buffer[0..6]));
    try std.testing.expect(!panel.current.panel.open);
    var malformed = fixture;
    malformed.render.stream = "D\tnan\n";
    try std.testing.expectError(error.InvalidCommand, panel.begin(.{ .name = "toggle", .context = malformed }, &buffer));
    try std.testing.expectError(error.InvalidEvent, panel.render(&output));
    const request = buffer[0..try panel.begin(open, &buffer)];
    try std.testing.expect(std.mem.indexOf(u8, request, "private") == null);
    try std.testing.expect(std.mem.indexOf(u8, request, "\"targets\":[54,53,85]") != null);
    try std.testing.expectError(error.InvalidTarget, panel.observe(55, "\tinput"));
    try std.testing.expectError(error.InvalidTarget, panel.observe(54, "\t<script>"));
    try std.testing.expectError(error.InvalidTarget, panel.observe(54, "Name\tinput"));
    try panel.observe(54, "\tinput");
    try panel.observe(53, "\ttr");
    try std.testing.expectError(error.MissingTarget, panel.render(&output));
    try panel.observe(85, "");
    try std.testing.expectError(error.NoSpaceLeft, panel.render(output[0..2]));
    try std.testing.expect(!panel.current.panel.open);
    const report = output[0..try panel.render(&output)];
    try std.testing.expect(std.mem.indexOf(u8, report, "private") == null);
    try std.testing.expect(std.mem.indexOf(u8, report, "Set value") != null);
    try std.testing.expect(std.mem.indexOf(u8, report, "Removed node") != null);
    try std.testing.expectError(error.InvalidEvent, panel.observe(85, ""));
    for ([_]u32{ 0, 3, 4, 25 }) |index| {
        try std.testing.expectError(error.InvalidEvent, panel.begin(.{ .name = "locate", .detail = index, .context = fixture }, &buffer));
    }
    try std.testing.expectError(error.InvalidEvent, panel.begin(.{ .name = "unknown", .context = fixture }, &buffer));
    try std.testing.expectError(error.InvalidEvent, panel.begin(.{ .name = "close", .detail = 1, .context = fixture }, &buffer));
    const ignored = buffer[0..try panel.begin(.{ .name = "key.Enter", .context = fixture }, &buffer)];
    try std.testing.expectEqualStrings("null", ignored);
    try std.testing.expect(panel.current.panel.open);
    _ = try panel.begin(.{ .name = "locate", .detail = 2, .context = fixture }, &buffer);
    const located = output[0..try panel.render(&output)];
    try std.testing.expect(std.mem.indexOf(u8, located, "The same element moved") != null);
    _ = try panel.begin(.{ .name = "pause", .context = malformed }, &buffer);
    _ = try panel.render(&output);
    const frozen = buffer[0..try panel.begin(.{ .name = "patch", .context = malformed }, &buffer)];
    try std.testing.expect(std.mem.indexOf(u8, frozen, "\"targets\":null") != null);
    try std.testing.expectEqual(0, try panel.render(&output));
    _ = try panel.begin(.{ .name = "key.Escape", .context = malformed }, &buffer);
    _ = try panel.render(&output);
    try std.testing.expect(!panel.current.panel.open and !panel.current.panel.paused);
}

test "panel bounds previews, admits structural live labels and retains summary counts" {
    var panel = Controller{};
    var buffer: [4096]u8 = undefined;
    var output: [32 * 1024]u8 = undefined;
    _ = try panel.init(&output);
    var context = fixture;
    context.render.stream = comptime blk: {
        var bytes: []const u8 = "";
        for (0..25) |_| bytes = bytes ++ "H\t4294967295\t\"private\"\n";
        break :blk bytes;
    };
    _ = try panel.begin(.{ .name = "toggle", .context = context }, &buffer);
    for (0..limit) |_| try panel.observe(std.math.maxInt(u32), "\tdiv");
    try std.testing.expectError(error.InvalidTarget, panel.observe(std.math.maxInt(u32), "\tdiv"));
    const report = output[0..try panel.render(&output)];
    try std.testing.expectEqual(limit, std.mem.count(u8, report, "Replace children"));
    try std.testing.expect(std.mem.indexOf(u8, report, "First 24 shown") != null);
    try std.testing.expect(std.mem.indexOf(u8, report, "25 commands") != null);
    context.render = .{ .mode = .full, .stream = "private" };
    _ = try panel.begin(.{ .name = "patch", .context = context }, &buffer);
    try std.testing.expectError(error.InvalidTarget, panel.observe(1, ""));
    try std.testing.expectError(error.InvalidTarget, panel.observe(1, "Too long for a live label\tinput"));
    try std.testing.expectError(error.InvalidTarget, panel.observe(1, "Name\t" ++ @as([65]u8, @splat('a'))));
    try panel.observe(1, "Name\tinput[data-field=\"title\"]");
    try std.testing.expectError(error.InvalidTarget, panel.observe(1, "Name\tinput"));
    const full = output[0..try panel.render(&output)];
    try std.testing.expect(std.mem.indexOf(u8, full, "Full render · 7 bytes") != null);
    try std.testing.expect(std.mem.indexOf(u8, full, "private") == null);
    _ = try panel.begin(.{ .name = "locate", .detail = 1, .context = context }, &buffer);
    const live = output[0..try panel.render(&output)];
    try std.testing.expect(std.mem.indexOf(u8, live, "live element") != null);
    context.render = .{ .mode = .patch, .stream = "T\t1\t\"a\"\n" };
    _ = try panel.begin(.{ .name = "patch", .context = context }, &buffer);
    try panel.observe(1, "\tspan");
    const one = output[0..try panel.render(&output)];
    try std.testing.expect(std.mem.indexOf(u8, one, "1 command · 8 bytes") != null);
}
