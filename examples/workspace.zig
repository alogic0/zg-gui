//! A bounded synthetic planning workspace using the public template and host APIs.
const std = @import("std");
const gui = @import("zg_gui");
const template = @import("workspace_template");
const inspector = @import("inspector.zig");
const P = gui.Projection(template.snapshot_capacity);
const max_tasks = 24;
const max_activity = 5;

fn Text(comptime capacity: usize) type {
    return struct {
        bytes: [capacity]u8 = @splat(0),
        len: usize = 0,
        fn from(value: []const u8) @This() {
            var result: @This() = .{};
            if (!result.set(value)) unreachable;
            return result;
        }
        fn set(self: *@This(), value: []const u8) bool {
            if (value.len > capacity or !std.unicode.utf8ValidateSlice(value)) return false;
            @memcpy(self.bytes[0..value.len], value);
            self.len = value.len;
            return true;
        }
        fn slice(self: *const @This()) []const u8 {
            return self.bytes[0..self.len];
        }
    };
}
const Status = enum { planned, active, done };
const Priority = enum { high, medium, low };
const Task = struct {
    id: u32 = 0,
    code: Text(16) = .{},
    title: Text(192) = .{},
    notes: Text(1024) = .{},
    notes_open: bool = false,
    status: Status = .planned,
    priority: Priority = .medium,
    owner: u8 = 0,
};
const Activity = struct {
    id: u32 = 0,
    task: u32 = 0,
    label: []const u8 = "",
    detail: Text(192) = .{},
    time: []const u8 = "Just now",
};
const State = struct {
    tasks: [max_tasks]Task = @splat(.{}),
    len: usize = 0,
    selected: u32 = 3,
    next_id: u32 = 9,
    filter: u8 = 0,
    sort: enum { manual, priority, title } = .manual,
    query: Text(192) = .{},
    font_size: u8 = 100,
    activity: [max_activity]Activity = @splat(.{}),
    activity_len: usize = 0,
    next_activity: u32 = 1,
    notice: []const u8 = "Sample workspace.",
};
const Action = enum(u32) { select = 1, complete, filter, add, remove, up, down, reset = 9, clear, font_decrease, font_increase, notes };
const Input = enum(u32) { search = 1, sort = 6, reorder = 8 };
// Each row control carries its task identity. A delayed change must never
// write through the selection, which may already belong to another task.
const Field = enum(u32) {
    title = 1,
    notes,
    status,
    priority,
    owner,

    const stride = 8;
    fn kind(self: Field, id: u32) u32 {
        return id * stride + @backingInt(self);
    }
};
const owners = [_][]const u8{ "Alex Kim", "Jules Lee", "Morgan Reed" };
const initials = [_][]const u8{ "AK", "JL", "MR" };

var state = State{};
var snapshot = P.Snapshot{};
var exchange: [2048]u8 = undefined;
// Full renders write directly into output. Patch renders only need scratch
// for one inserted row, including escaped title and notes, at a time.
var scratch: [16 * 1024]u8 = undefined;
var output: [352 * 1024]u8 = undefined;
var output_len: usize = 0;
var mode: gui.patch.RenderMode = .full;
var inspection: [1024]u8 = undefined;
// Example-specific, versioned snapshot; never expose raw State bytes or pointers.
var session_buffer: [32768]u8 = undefined;
var session_prepared = false;
var mounted = false;

fn seed() State {
    var s = State{};
    const titles = [_][]const u8{
        "Map the site structure",       "Define the visual direction",     "Build the component library",
        "Design the landing page",      "Write the product story",         "Connect the contact form",
        "Check keyboard accessibility", "Gather inspiration & references",
    };
    const statuses = [_]Status{ .done, .done, .active, .active, .planned, .planned, .active, .done };
    for (titles, 0..) |title, i| {
        var code: [16]u8 = undefined;
        s.tasks[i] = .{
            .id = @intCast(i + 1),
            .code = Text(16).from(std.fmt.bufPrint(&code, "FW-{d}", .{101 + i}) catch unreachable),
            .title = Text(192).from(title),
            .notes = Text(1024).from(if (i == 2) "Bring the foundations together: buttons, form fields, and cards. Keep the components small and make every state feel considered.\n\nStart with the pieces we use on the landing page." else "A small step toward a thoughtful, accessible project. Add your notes here."),
            .status = statuses[i],
            .priority = if (i == 2 or i == 3 or i == 6) .high else if (i == 7) .low else .medium,
            .owner = @intCast(i % 3),
        };
    }
    s.len = titles.len;
    s.activity[0] = .{ .id = 1, .task = 3, .label = "Started a task", .detail = Text(192).from(titles[2]), .time = "Sample · 10:24" };
    s.activity[1] = .{ .id = 2, .task = 2, .label = "Completed a task", .detail = Text(192).from(titles[1]), .time = "Sample · 09:48" };
    s.activity[2] = .{ .id = 3, .task = 1, .label = "Completed a task", .detail = Text(192).from(titles[0]), .time = "Sample · 09:12" };
    s.activity_len = 3;
    s.next_activity = 4;
    return s;
}
fn indexOf(s: *const State, id: u32) ?usize {
    for (s.tasks[0..s.len], 0..) |task, i| if (task.id == id) return i;
    return null;
}
fn log(s: *State, input: struct { task: *const Task, label: []const u8 }) void {
    if (s.activity_len > 0 and s.activity[0].task == input.task.id and std.mem.eql(u8, s.activity[0].label, input.label)) {
        s.activity[0].detail = input.task.title;
        return;
    }
    const last = @min(s.activity_len, max_activity - 1);
    var i = last;
    while (i > 0) : (i -= 1) s.activity[i] = s.activity[i - 1];
    s.activity[0] = .{ .id = s.next_activity, .task = input.task.id, .label = input.label, .detail = input.task.title };
    // Compact bounded keys stay safely inside the generated node namespace.
    s.next_activity = if (s.next_activity == 10000) 1 else s.next_activity + 1;
    s.activity_len = @min(max_activity, s.activity_len + 1);
}
fn matches(s: *const State, task: *const Task) bool {
    if (s.filter != 0 and @backingInt(task.status) + 1 != s.filter) return false;
    return s.query.len == 0 or std.ascii.findIgnoreCase(task.title.slice(), s.query.slice()) != null or std.ascii.findIgnoreCase(task.code.slice(), s.query.slice()) != null;
}
fn visibleIndex(s: *const State, id: u32) ?usize {
    const i = indexOf(s, id) orelse return null;
    return if (matches(s, &s.tasks[i])) i else null;
}

// Shift visible tasks into the slots already occupied by visible tasks.
// A filter must not silently move any of the hidden rows.
fn move(s: *State, input: struct { from: usize, to: usize }) void {
    if (s.sort != .manual or input.from == input.to) return;
    const moved = s.tasks[input.from];
    var slot = input.from;
    var i = slot;
    while (i != input.to) {
        i = if (input.to < i) i - 1 else i + 1;
        if (!matches(s, &s.tasks[i])) continue;
        s.tasks[slot] = s.tasks[i];
        slot = i;
    }
    s.tasks[slot] = moved;
    s.selected = moved.id;
    s.notice = "Task moved.";
}

fn moveByOne(s: *State, input: struct { from: usize, up: bool }) void {
    var i = input.from;
    while (if (input.up) i > 0 else i + 1 < s.len) {
        i = if (input.up) i - 1 else i + 1;
        if (matches(s, &s.tasks[i])) return move(s, .{ .from = input.from, .to = i });
    }
}

fn parseId(text: []const u8) ?u32 {
    if (text.len == 0 or text.len > 4 or text[0] == '0') return null;
    for (text) |byte| if (!std.ascii.isDigit(byte)) return null;
    return std.fmt.parseUnsigned(u32, text, 10) catch null;
}

fn reorder(s: *State, value: []const u8) void {
    const source, const target = std.mem.cutScalar(u8, value, ':') orelse return;
    move(s, .{
        .from = visibleIndex(s, parseId(source) orelse return) orelse return,
        .to = visibleIndex(s, parseId(target) orelse return) orelse return,
    });
}

const Metric = struct {
    label: []const u8,
    value: []const u8,
    note: []const u8,
    icon: []const u8,
    progress: struct { @"--progress": gui.template.StyleValue },
    show_progress: bool = false,
    show_chart: bool = false,
    chart_label: []const u8 = "",
    chart: struct { planned_y: u32 = 24, planned_height: u32 = 0, active_y: u32 = 24, active_height: u32 = 0, done_y: u32 = 24, done_height: u32 = 0 } = .{},
};
const Row = struct {
    id: u32,
    code: []const u8,
    title: []const u8,
    notes: []const u8,
    status: []const u8,
    priority: []const u8,
    owner: []const u8,
    owner_value: []const u8,
    initials: []const u8,
    title_kind: u32,
    notes_kind: u32,
    notes_open: bool,
    status_kind: u32,
    priority_kind: u32,
    owner_kind: u32,
    selected: bool,
    done: bool,
    toggle_label: []const u8,
    draggable: bool,
    move_disabled: bool,
    move_hint: []const u8,
    up_disabled: bool,
    down_disabled: bool,
};
const ActivityView = struct { id: u32, label: []const u8, detail: []const u8, time: []const u8 };

const Edit = gui.browser.Edit;
const RowIntent = union(enum) {
    edit: Edit.Command,
    select,
    focus_name,
    focus_notes,
    focus_menu,
    focus_check,
    focus_status,
    focus_add,
    focus_clear,

    fn name(intent: RowIntent) []const u8 {
        return if (intent == .edit) @tagName(intent.edit) else @tagName(intent);
    }
};
const RowEvent = struct {
    event: []const u8,
    id: u32,
    kind: u32 = 0,
    action: ?Action = null,
    grip: bool = false,
    menu_open: bool = false,
    modified: bool = false,
    composing: bool = false,
    changed: bool = false,
    valid: bool = true,
};

fn focusAfterRemoval(s: *const State, target: RowIntent) RowIntent {
    if (visibleIndex(s, s.selected) != null) return target;
    return if (s.len < max_tasks and s.next_id < 10000) .focus_add else .focus_clear;
}

// The runtime has already applied a declared click action. Read that state
// without producing extra patches or replacing the last inspection report.
fn rowIntent(s: *const State, input: RowEvent) ?RowIntent {
    const native = RowIntent{ .edit = .native };
    const index = visibleIndex(s, input.id);
    if (input.kind != 0 and input.kind / Field.stride != input.id) return null;
    const field: ?Field = if (input.kind == 0) null else std.enums.fromInt(Field, input.kind % Field.stride) orelse return null;
    if (std.mem.eql(u8, input.event, "detached")) {
        if (index != null) return null;
        return focusAfterRemoval(s, switch (field orelse return null) {
            .title => .focus_name,
            .status => .focus_status,
            else => return null,
        });
    }
    if (std.mem.eql(u8, input.event, "click")) {
        if (input.action) |action| return switch (action) {
            .add => if (visibleIndex(s, s.selected) != null) .focus_name else native,
            .remove => if (index == null) focusAfterRemoval(s, .focus_menu) else native,
            .complete => if (index == null) focusAfterRemoval(s, .focus_check) else native,
            .up, .down => if (input.menu_open and index != null) .{ .edit = .dismiss } else native,
            .notes => if (index != null and s.tasks[index.?].notes_open) .focus_notes else native,
            else => native,
        };
    } else if (!std.mem.eql(u8, input.event, "focusin")) {
        if (index == null) return native;
        const event: Edit.Event = if (std.mem.startsWith(u8, input.event, "key:"))
            .{ .keydown = .{ .key = input.event[4..], .control_or_meta = input.modified, .composing = input.composing } }
        else if (std.mem.eql(u8, input.event, "change"))
            .change
        else if (std.mem.eql(u8, input.event, "focusout"))
            .focusout
        else
            return null;
        const control: Edit.Control = if (input.menu_open) .menu else if (input.grip) .grip else switch (field orelse return native) {
            .title => .text,
            .notes => .multiline,
            else => .choice,
        };
        return .{ .edit = Edit.decide(.{ .event = event, .control = control, .changed = input.changed, .valid = input.valid }) };
    }
    return if (index != null and s.selected != input.id) .select else native;
}

// Borrowed by this mount until the next observation. This private ABI uses
// scalar DOM facts plus an event or key name and returns a finite JSON tag.
var row_buffer: [64]u8 = undefined;
pub export fn getRowBuffer() usize {
    return @intFromPtr(&row_buffer);
}
pub export fn rowEvent(length: u32, id: u32, kind: u32, action: u32, grip: u32, menu: u32, modified: u32, composing: u32, changed: u32, valid: u32) u32 {
    if (length == 0 or length > row_buffer.len or id >= 10000 or grip | menu | modified | composing | changed | valid > 1) return 0;
    const event = row_buffer[0..length];
    if (!std.unicode.utf8ValidateSlice(event)) return 0;
    const intent = rowIntent(&state, .{
        .event = event,
        .id = id,
        .kind = kind,
        .action = if (action == 0) null else std.enums.fromInt(Action, action) orelse return 0,
        .grip = grip != 0,
        .menu_open = menu != 0,
        .modified = modified != 0,
        .composing = composing != 0,
        .changed = changed != 0,
        .valid = valid != 0,
    }) orelse return 0;
    const result = std.fmt.bufPrint(&row_buffer, "\"{s}\"", .{intent.name()}) catch return 0;
    return @intCast(result.len);
}

fn expectIntent(input: RowEvent, expected: []const u8) !void {
    const intent = rowIntent(&state, input) orelse return error.MissingIntent;
    try std.testing.expectEqualStrings(expected, intent.name());
}

test "row events select visible identities, project notes and focus adjacent controls" {
    _ = init();
    try expectIntent(.{ .event = "focusin", .id = 3 }, "native");
    try expectIntent(.{ .event = "focusin", .id = 5 }, "select");
    try expectIntent(.{ .event = "click", .id = 5 }, "select");
    try expectIntent(.{ .event = "click", .id = 5, .action = .up }, "native");
    try expectIntent(.{ .event = "click", .id = 5, .action = .up, .menu_open = true }, "dismiss");
    _ = dispatch(@backingInt(Action.notes), 5);
    try expectIntent(.{ .event = "click", .id = 5, .action = .notes }, "focus_notes");
    try std.testing.expect(state.tasks[4].notes_open);
    _ = dispatch(@backingInt(Action.notes), 5);
    try expectIntent(.{ .event = "click", .id = 5, .action = .notes }, "native");
    _ = dispatch(@backingInt(Action.remove), 5);
    try expectIntent(.{ .event = "click", .id = 5, .action = .remove }, "focus_menu");
    try expectIntent(.{ .event = "focusin", .id = 5 }, "native");
    _ = dispatch(@backingInt(Action.filter), 2);
    _ = dispatch(@backingInt(Action.complete), 3);
    try expectIntent(.{ .event = "click", .id = 3, .action = .complete }, "focus_check");
    inputForTest(Field.status.kind(4), "done");
    try expectIntent(.{ .event = "detached", .id = 4, .kind = Field.status.kind(4) }, "focus_status");
    inputForTest(Field.status.kind(7), "done");
    try expectIntent(.{ .event = "detached", .id = 7, .kind = Field.status.kind(7) }, "focus_add");
    state.next_id = 10000;
    try expectIntent(.{ .event = "detached", .id = 7, .kind = Field.status.kind(7) }, "focus_clear");
}

test "row observations route typed commands and reject invalid input without rendering" {
    const initial = init();
    try expectIntent(.{ .event = "key:Escape", .id = 3, .menu_open = true }, "dismiss");
    try expectIntent(.{ .event = "key:ArrowDown", .id = 3, .grip = true }, "down");
    try expectIntent(.{ .event = "key:ArrowDown", .id = 3, .kind = Field.title.kind(3) }, "native");
    try expectIntent(.{ .event = "key:Enter", .id = 3, .kind = Field.notes.kind(3), .changed = true }, "native");
    try expectIntent(.{ .event = "key:Enter", .id = 3, .kind = Field.notes.kind(3), .modified = true, .changed = true }, "submit");
    try expectIntent(.{ .event = "key:Enter", .id = 3, .kind = Field.title.kind(3), .composing = true, .changed = true }, "native");
    try expectIntent(.{ .event = "change", .id = 3, .kind = Field.title.kind(3), .changed = true, .valid = false }, "restore");
    try expectIntent(.{ .event = "focusout", .id = 3, .kind = Field.title.kind(3), .changed = true }, "commit");
    try std.testing.expect(rowIntent(&state, .{ .event = "change", .id = 3, .kind = Field.title.kind(5) }) == null);
    try std.testing.expect(rowIntent(&state, .{ .event = "unknown", .id = 3 }) == null);
    @memcpy(row_buffer[0..5], "click");
    try std.testing.expectEqual(0, rowEvent(row_buffer.len + 1, 4, 0, 0, 0, 0, 0, 0, 0, 0));
    try std.testing.expectEqual(0, rowEvent(5, 4, 0, 0, 0, 0, 0, 0, 0, 2));
    try std.testing.expectEqual(0, rowEvent(5, 4, 0, 900, 0, 0, 0, 0, 0, 0));
    const length = rowEvent(5, 4, 0, 0, 0, 0, 0, 0, 0, 1);
    try std.testing.expectEqualStrings("\"select\"", row_buffer[0..length]);
    try std.testing.expectEqual(initial, getRenderLength());
    try std.testing.expectEqual(3, state.selected);
}

fn displayOrder(s: *const State, indices: *[max_tasks]usize) []const usize {
    var count: usize = 0;
    for (s.tasks[0..s.len], 0..) |*task, i| {
        if (matches(s, task)) {
            indices[count] = i;
            count += 1;
        }
    }
    // A bounded stable insertion sort keeps equal-priority rows in manual order.
    if (s.sort != .manual) for (1..@max(count, 1)) |i| {
        var j = i;
        while (j > 0) : (j -= 1) {
            const a = &s.tasks[indices[j - 1]];
            const b = &s.tasks[indices[j]];
            const before = if (s.sort == .priority) @backingInt(b.priority) < @backingInt(a.priority) else std.ascii.orderIgnoreCase(b.title.slice(), a.title.slice()) == .lt;
            if (!before) break;
            std.mem.swap(usize, &indices[j - 1], &indices[j]);
        }
    };
    return indices[0..count];
}

fn neighbor(s: *const State, index: usize) ?u32 {
    var buffer: [max_tasks]usize = undefined;
    const rows = displayOrder(s, &buffer);
    if (rows.len < 2) return null;
    const i = std.mem.indexOfScalar(usize, rows, index) orelse return null;
    return s.tasks[rows[if (i + 1 < rows.len) i + 1 else i - 1]].id;
}

fn render(input: struct { candidate: State, mode: gui.patch.RenderMode }) u32 {
    const s = &input.candidate;
    var rows: [max_tasks]Row = undefined;
    var buffer: [max_tasks]usize = undefined;
    const indices = displayOrder(s, &buffer);
    const count = indices.len;
    var counts = [_]usize{ 0, 0, 0 };
    for (s.tasks[0..s.len]) |*task| counts[@backingInt(task.status)] += 1;
    const can_move = s.sort == .manual and count > 1;
    const selected = if (visibleIndex(s, s.selected) != null or count == 0) s.selected else s.tasks[indices[0]].id;
    for (indices, 0..) |index, i| {
        const task = &s.tasks[index];
        rows[i] = .{
            .id = task.id,
            .code = task.code.slice(),
            .title = task.title.slice(),
            .notes = task.notes.slice(),
            .status = @tagName(task.status),
            .priority = @tagName(task.priority),
            .owner = owners[task.owner],
            .owner_value = switch (task.owner) {
                0 => "0",
                1 => "1",
                else => "2",
            },
            .initials = initials[task.owner],
            .title_kind = Field.title.kind(task.id),
            .notes_kind = Field.notes.kind(task.id),
            .notes_open = task.notes_open,
            .status_kind = Field.status.kind(task.id),
            .priority_kind = Field.priority.kind(task.id),
            .owner_kind = Field.owner.kind(task.id),
            .selected = task.id == selected,
            .done = task.status == .done,
            .toggle_label = if (task.status == .done) "Reopen task" else "Complete task",
            .draggable = can_move,
            .move_disabled = !can_move,
            .move_hint = if (s.sort != .manual) "Choose Manual order to move tasks" else if (count < 2) "Show at least two tasks to reorder" else "Drag or use the up and down arrow keys to move this task",
            .up_disabled = !can_move or i == 0,
            .down_disabled = !can_move or i + 1 == count,
        };
    }
    var activity: [max_activity]ActivityView = undefined;
    for (s.activity[0..s.activity_len], 0..) |*item, i| activity[i] = .{ .id = item.id, .label = item.label, .detail = item.detail.slice(), .time = item.time };
    const percent = if (s.len == 0) 0 else (counts[2] * 100 + s.len / 2) / s.len;
    var font_size_label: [4]u8 = undefined;
    var progress_value: [32]u8 = undefined;
    var progress_note: [64]u8 = undefined;
    var active_value: [32]u8 = undefined;
    var planned_value: [32]u8 = undefined;
    var row_count: [48]u8 = undefined;
    var chart_label: [96]u8 = undefined;
    const peak = @max(1, @max(counts[0], @max(counts[1], counts[2])));
    const planned_height: u32 = @intCast(counts[0] * 24 / peak);
    const active_height: u32 = @intCast(counts[1] * 24 / peak);
    const done_height: u32 = @intCast(counts[2] * 24 / peak);
    const progress: @FieldType(Metric, "progress") = .{ .@"--progress" = gui.template.StyleValue{ .value = @intCast(percent), .unit = .percent } };
    var next = P.Snapshot{};
    var html = gui.html.Writer{ .buffer = if (input.mode == .full) &output else &scratch };
    var stream = gui.html.Writer{ .buffer = &output };
    var patches = gui.patch.Writer{ .output = &stream };
    var p = P{ .html = &html, .next = &next, .previous = if (input.mode == .patch) &snapshot else null, .patches = if (input.mode == .patch) &patches else null, .writing = input.mode == .full };
    template.project(&p, .{
        .font_style = .{ .@"--font-scale" = s.font_size },
        .font_size_label = std.fmt.bufPrint(&font_size_label, "{d}%", .{s.font_size}) catch unreachable,
        .font_decrease_disabled = s.font_size <= 80,
        .font_increase_disabled = s.font_size >= 140,
        .notice = s.notice,
        .query = s.query.slice(),
        .sort = @tagName(s.sort),
        .add_disabled = s.len >= max_tasks or s.next_id >= 10000,
        .select_action = @backingInt(Action.select),
        .drop_kind = @backingInt(Input.reorder),
        .all_active = s.filter == 0,
        .planned_active = s.filter == 1,
        .progress_active = s.filter == 2,
        .done_active = s.filter == 3,
        .total = s.len,
        .rows = rows[0..count],
        .empty = count == 0,
        .row_count = std.fmt.bufPrint(&row_count, "{d} of {d} tasks", .{ count, s.len }) catch unreachable,
        .metric_progress = Metric{ .label = "Progress", .value = std.fmt.bufPrint(&progress_value, "{d}%", .{percent}) catch unreachable, .note = std.fmt.bufPrint(&progress_note, "{d} of {d} tasks complete", .{ counts[2], s.len }) catch unreachable, .icon = "workspace-icons.svg#progress", .progress = progress, .show_progress = true },
        .metric_active = Metric{
            .label = "Active",
            .value = std.fmt.bufPrint(&active_value, "{d}", .{counts[1]}) catch unreachable,
            .note = "Good things are taking shape",
            .icon = "workspace-icons.svg#layers",
            .progress = progress,
            .show_chart = true,
            .chart_label = std.fmt.bufPrint(&chart_label, "{d} to do, {d} in progress, {d} done", .{ counts[0], counts[1], counts[2] }) catch unreachable,
            .chart = .{ .planned_y = 24 - planned_height, .planned_height = planned_height, .active_y = 24 - active_height, .active_height = active_height, .done_y = 24 - done_height, .done_height = done_height },
        },
        .metric_planned = Metric{ .label = "To do", .value = std.fmt.bufPrint(&planned_value, "{d}", .{counts[0]}) catch unreachable, .note = "Ready when you are", .icon = "workspace-icons.svg#arrow", .progress = progress },
        .activity = activity[0..s.activity_len],
        .actions = .{ .complete = Action.complete, .filter = Action.filter, .add = Action.add, .remove = Action.remove, .up = Action.up, .down = Action.down, .notes = Action.notes, .reset = Action.reset, .clear = Action.clear, .font_decrease = Action.font_decrease, .font_increase = Action.font_increase },
        .inputs = .{ .search = Input.search, .sort = Input.sort },
    });
    if (html.failed or stream.failed) {
        output_len = 0;
        mode = .patch;
        return 0;
    }
    output_len = if (input.mode == .full) html.len else stream.len;
    state = input.candidate;
    state.selected = selected;
    snapshot = next;
    mode = input.mode;
    if (mode == .full) invalidateFeedback();
    return @intCast(output_len);
}

pub export fn init() u32 {
    const candidate = if (session_prepared) state else seed();
    save_feedback = saving;
    session_prepared = false;
    mounted = true;
    return render(.{ .candidate = candidate, .mode = .full });
}
pub export fn resync() u32 {
    return render(.{ .candidate = state, .mode = .full });
}
pub export fn dispatch(action_id: u32, value: i32) u32 {
    var next = state;
    const action = std.enums.fromInt(Action, action_id) orelse return render(.{ .candidate = next, .mode = .patch });
    const row = if (value > 0) visibleIndex(&next, @intCast(value)) else null;
    switch (action) {
        .select => if (row != null) {
            next.selected = @intCast(value);
        },
        .notes => if (row) |i| {
            next.selected = next.tasks[i].id;
            next.tasks[i].notes_open = !next.tasks[i].notes_open;
        },
        .complete => if (row) |i| {
            next.selected = if (next.filter == 0) next.tasks[i].id else neighbor(&next, i) orelse next.tasks[i].id;
            next.tasks[i].status = if (next.tasks[i].status == .done) .planned else .done;
            log(&next, .{ .task = &next.tasks[i], .label = if (next.tasks[i].status == .done) "Completed a task" else "Reopened a task" });
            next.notice = "Task updated.";
        },
        .filter => if (value >= 0 and value <= 3) {
            next.filter = @intCast(value);
        },
        .add => if (next.len < max_tasks and next.next_id < 10000) {
            var code: [16]u8 = undefined;
            next.tasks[next.len] = .{ .id = next.next_id, .code = Text(16).from(std.fmt.bufPrint(&code, "FW-{d}", .{100 + next.next_id}) catch unreachable), .title = Text(192).from("Untitled task") };
            next.selected = next.next_id;
            next.next_id += 1;
            next.len += 1;
            next.filter = 0;
            next.query = .{};
            next.sort = .manual;
            log(&next, .{ .task = &next.tasks[next.len - 1], .label = "Created a task" });
            next.notice = if (next.len == max_tasks) "All 24 task slots are in use. Delete a task to add another." else "Task added. Enter a name in the new row.";
        },
        .remove => if (row) |i| {
            log(&next, .{ .task = &next.tasks[i], .label = "Removed a task" });
            if (next.selected == value) next.selected = neighbor(&next, i) orelse 0;
            for (i..next.len - 1) |j| next.tasks[j] = next.tasks[j + 1];
            next.len -= 1;
            if (next.selected == 0 and next.len > 0) next.selected = next.tasks[0].id;
            next.notice = "Task removed. Reset the demo to restore the sample.";
        },
        .up, .down => if (row) |i| moveByOne(&next, .{ .from = i, .up = action == .up }),
        .font_decrease => next.font_size = @max(80, next.font_size - 10),
        .font_increase => next.font_size = @min(140, next.font_size + 10),
        .reset => {
            const font_size = next.font_size;
            next = seed();
            next.font_size = font_size;
            next.notice = "Sample workspace restored.";
        },
        .clear => {
            next.filter = 0;
            next.query = .{};
        },
    }
    return render(.{ .candidate = next, .mode = .patch });
}
// Browser maxlength counts UTF-16 code units. Preserve the older byte-bounded
// session format while enforcing the control limits on every new edit.
fn fitsControl(value: []const u8, comptime limit: usize) bool {
    const units = std.unicode.calcUtf16LeLen(value) catch return false;
    return units <= limit;
}

fn validTitle(value: []const u8) bool {
    if (!fitsControl(value, 48)) return false;
    // Match the name input's required, non-whitespace pattern.
    var points = std.unicode.Utf8View.initUnchecked(value).iterator();
    var has_text = false;
    while (points.nextCodepoint()) |point| switch (point) {
        '\n', '\r', 0x2028, 0x2029 => return false,
        '\t', 0xb, 0xc, ' ', 0xa0, 0x1680, 0x2000...0x200a, 0x202f, 0x205f, 0x3000, 0xfeff => {},
        else => has_text = true,
    };
    return has_text;
}

fn edit(s: *State, input: struct { kind: u32, value: []const u8 }) void {
    const field = std.enums.fromInt(Field, input.kind % Field.stride) orelse return;
    const index = visibleIndex(s, input.kind / Field.stride) orelse return;
    const task = &s.tasks[index];
    const value = input.value;
    const may_hide = (field == .status and s.filter != 0) or (field == .title and s.query.len != 0);
    const fallback = if (may_hide) neighbor(s, index) else null;
    switch (field) {
        .title => {
            if (!validTitle(value)) {
                s.notice = "Enter a task name of up to 48 characters. The previous name was kept.";
                return;
            }
            if (!task.title.set(value)) return;
        },
        .notes => if (!fitsControl(value, 256) or !task.notes.set(value)) return,
        .status => task.status = std.meta.stringToEnum(Status, value) orelse return,
        .priority => task.priority = std.meta.stringToEnum(Priority, value) orelse return,
        .owner => {
            if (value.len != 1 or !std.ascii.isDigit(value[0]) or value[0] - '0' >= owners.len) return;
            task.owner = value[0] - '0';
        },
    }
    s.selected = if (matches(s, task)) task.id else fallback orelse task.id;
    log(s, .{ .task = task, .label = "Updated task details" });
    s.notice = "Task updated.";
}

pub export fn setInput(kind_id: u32, length: u32) u32 {
    var next = state;
    if (length > exchange.len) return render(.{ .candidate = next, .mode = .patch });
    const value = exchange[0..length];
    if (!std.unicode.utf8ValidateSlice(value) or std.mem.indexOfScalar(u8, value, 0) != null) return render(.{ .candidate = next, .mode = .patch });
    if (std.enums.fromInt(Input, kind_id)) |kind| {
        switch (kind) {
            .search => if (fitsControl(value, 48)) {
                _ = next.query.set(value);
            },
            .sort => {
                if (std.meta.stringToEnum(@TypeOf(next.sort), value)) |v| next.sort = v;
            },
            .reorder => reorder(&next, value),
        }
    } else {
        edit(&next, .{ .kind = kind_id, .value = value });
    }
    return render(.{ .candidate = next, .mode = .patch });
}
pub export fn getRenderBuffer() usize {
    return @intFromPtr(&output);
}
pub export fn getRenderLength() u32 {
    return @intCast(output_len);
}
pub export fn getRenderMode() u32 {
    return @backingInt(mode);
}
// The caller borrows the summary until the next inspection. A zero length
// signals failure and leaves the current render and snapshot untouched.
pub export fn getInspectionBuffer() usize {
    return @intFromPtr(&inspection);
}
pub export fn inspectRender() u32 {
    return inspector.summarize(.{ .mode = mode, .stream = output[0..output_len] }, &inspection) catch 0;
}

// Panel events have their own exchange so inspection cannot overwrite
// the last patch, session or input bytes. Borrow until the next event.
var inspection_panel = inspector.Controller{};
var inspection_view: [4096]u8 = undefined;
var panel_output: [32 * 1024]u8 = undefined;
pub export fn getInspectorBuffer() usize {
    return @intFromPtr(&panel_output);
}
pub export fn getInspectorCapacity() u32 {
    return panel_output.len;
}
pub export fn initInspector() u32 {
    return inspection_panel.init(&panel_output) catch 0;
}
pub export fn getInspectorViewBuffer() usize {
    return @intFromPtr(&inspection_view);
}
pub export fn inspectEvent(length: u32, detail: u32) u32 {
    if (length == 0 or length > inspection_view.len) {
        inspection_panel.pending = null;
        return 0;
    }
    var buffer: [max_tasks]usize = undefined;
    const rows = displayOrder(&state, &buffer);
    var context = inspector.Context{
        .render = .{ .mode = mode, .stream = output[0..output_len] },
        .manual = state.sort == .manual,
        .filtered = state.filter != 0,
        .visible = rows.len,
    };
    for (rows, 0..) |row, i| {
        if (state.tasks[row].id != state.selected) continue;
        context.selected = state.selected;
        context.first = i == 0;
        if (rows.len > 1) context.following = state.tasks[rows[(i + 1) % rows.len]].id;
        break;
    }
    return inspection_panel.begin(.{ .name = inspection_view[0..length], .detail = detail, .context = context }, &inspection_view) catch 0;
}
pub export fn observeInspectorTarget(node: u32, length: u32) u32 {
    if (length > inspection_view.len) return 0;
    inspection_panel.observe(node, inspection_view[0..length]) catch return 0;
    return 1;
}
// Empty patches are valid. Use a separate failure sentinel.
pub export fn renderInspector() i32 {
    return @intCast(inspection_panel.render(&panel_output) catch return -1);
}
pub export fn unavailableInspector() u32 {
    return inspection_panel.unavailable(&panel_output) catch 0;
}

// Feedback has a separate projection and output. It never replaces the task
// patch, invokes storage, or makes presentation changes part of the report.
const saving = "Saving workspace…";
var save_feedback: []const u8 = saving;
var feedback = @import("workspace_feedback.zig").Feedback{};
var feedback_output: [1024]u8 = undefined;
pub export fn getFeedbackBuffer() usize {
    return @intFromPtr(&feedback_output);
}
pub export fn getFeedbackCapacity() u32 {
    return feedback_output.len;
}
pub export fn invalidateFeedback() void {
    feedback.invalidate();
}
pub export fn renderFeedback() i32 {
    const panel = &inspection_panel.current.panel;
    return @intCast(feedback.project(.{
        .open = panel.open,
        .how = panel.how,
        .step = panel.step,
        .status = panel.status,
        .save = save_feedback,
    }, &feedback_output) catch return -1);
}

pub export fn getExchangeBuffer() usize {
    return @intFromPtr(&exchange);
}
pub export fn getExchangeCapacity() u32 {
    return exchange.len;
}

// Session hooks belong to this example, not the framework mount ABI.
const activity_labels = [_][]const u8{ "Started a task", "Completed a task", "Reopened a task", "Created a task", "Removed a task", "Updated task details" };
const activity_times = [_][]const u8{ "Just now", "Sample · 10:24", "Sample · 09:48", "Sample · 09:12" };
fn stringIndex(values: []const []const u8, value: []const u8) !u8 {
    for (values, 0..) |item, i| if (std.mem.eql(u8, item, value)) return @intCast(i);
    return error.InvalidSession;
}
fn writeText(w: *std.Io.Writer, value: []const u8) !void {
    try w.writeInt(u16, @intCast(value.len), .little);
    try w.writeAll(value);
}
fn readText(r: *std.Io.Reader, target: anytype) !void {
    const value = try r.take(try r.takeInt(u16, .little));
    if (!target.set(value)) return error.InvalidSession;
}
fn readEnum(r: *std.Io.Reader, comptime T: type) !T {
    return std.enums.fromInt(T, try r.takeByte()) orelse error.InvalidSession;
}
fn encodeSession(s: *const State, bytes: []u8) !u32 {
    var w = std.Io.Writer.fixed(bytes);
    try w.writeAll("ZGW1");
    try w.writeByte(@intCast(s.len));
    try w.writeInt(u16, @intCast(s.selected), .little);
    try w.writeInt(u16, @intCast(s.next_id), .little);
    try w.writeByte(s.filter);
    try w.writeByte(@backingInt(s.sort));
    try w.writeByte(s.font_size);
    try writeText(&w, s.query.slice());
    for (s.tasks[0..s.len]) |*task| {
        try w.writeInt(u16, @intCast(task.id), .little);
        try writeText(&w, task.title.slice());
        try writeText(&w, task.notes.slice());
        try w.writeByte(@backingInt(task.status));
        try w.writeByte(@backingInt(task.priority));
        try w.writeByte(task.owner);
    }
    try w.writeByte(@intCast(s.activity_len));
    try w.writeInt(u16, @intCast(s.next_activity), .little);
    for (s.activity[0..s.activity_len]) |*item| {
        try w.writeInt(u16, @intCast(item.id), .little);
        try w.writeInt(u16, @intCast(item.task), .little);
        try w.writeByte(try stringIndex(&activity_labels, item.label));
        try w.writeByte(try stringIndex(&activity_times, item.time));
        try writeText(&w, item.detail.slice());
    }
    return @intCast(w.buffered().len);
}
fn decodeSession(bytes: []const u8) !State {
    var r = std.Io.Reader.fixed(bytes);
    if (!std.mem.eql(u8, try r.take(4), "ZGW1")) return error.InvalidSession;
    var next = State{};
    next.len = try r.takeByte();
    next.selected = try r.takeInt(u16, .little);
    next.next_id = try r.takeInt(u16, .little);
    next.filter = try r.takeByte();
    next.sort = try readEnum(&r, @TypeOf(next.sort));
    next.font_size = try r.takeByte();
    if (next.len > max_tasks or next.next_id < 1 or next.next_id > 10000 or next.filter > 3 or
        next.font_size < 80 or next.font_size > 140 or next.font_size % 10 != 0) return error.InvalidSession;
    try readText(&r, &next.query);
    for (next.tasks[0..next.len], 0..) |*task, i| {
        task.id = try r.takeInt(u16, .little);
        if (task.id == 0 or task.id >= next.next_id) return error.InvalidSession;
        for (next.tasks[0..i]) |previous| if (previous.id == task.id) return error.InvalidSession;
        var code: [16]u8 = undefined;
        task.code = Text(16).from(try std.fmt.bufPrint(&code, "FW-{d}", .{100 + task.id}));
        try readText(&r, &task.title);
        try readText(&r, &task.notes);
        task.status = try readEnum(&r, Status);
        task.priority = try readEnum(&r, Priority);
        task.owner = try r.takeByte();
        if (task.owner >= owners.len) return error.InvalidSession;
    }
    if (if (next.len == 0) next.selected != 0 else indexOf(&next, next.selected) == null) return error.InvalidSession;
    next.activity_len = try r.takeByte();
    next.next_activity = try r.takeInt(u16, .little);
    if (next.activity_len > max_activity or next.next_activity == 0 or next.next_activity > 10000) return error.InvalidSession;
    for (next.activity[0..next.activity_len], 0..) |*item, i| {
        item.id = try r.takeInt(u16, .little);
        item.task = try r.takeInt(u16, .little);
        const label = try r.takeByte();
        const time = try r.takeByte();
        if (item.id == 0 or item.id > 10000 or item.id == next.next_activity or
            item.task == 0 or item.task >= next.next_id or label >= activity_labels.len or time >= activity_times.len) return error.InvalidSession;
        for (next.activity[0..i]) |previous| if (previous.id == item.id) return error.InvalidSession;
        item.label = activity_labels[label];
        item.time = activity_times[time];
        try readText(&r, &item.detail);
    }
    if (r.bufferedLen() != 0) return error.InvalidSession;
    next.notice = "Workspace restored for this tab.";
    return next;
}
pub export fn getSessionBuffer() usize {
    return @intFromPtr(&session_buffer);
}
pub export fn getSessionCapacity() u32 {
    return session_buffer.len;
}
pub export fn saveSession() u32 {
    return encodeSession(&state, &session_buffer) catch 0;
}
// Call only before mount/init; invalid input leaves state untouched.
pub export fn restoreSession(length: u32) u32 {
    if (mounted or length > session_buffer.len) return 0;
    const next = decodeSession(session_buffer[0..length]) catch return 0;
    state = next;
    session_prepared = true;
    return 1;
}

// The browser stores text. Keep the binary ZGW1 hooks compatible with
// previous builds and use a separate bounded transfer for the stored form.
const base64 = std.base64.standard;
var session_text: [base64.Encoder.calcSize(session_buffer.len)]u8 = undefined;
var restore_failed = false;
const WriteResult = enum(u32) { unavailable, saved };

pub export fn getSessionTextBuffer() usize {
    return @intFromPtr(&session_text);
}
pub export fn getSessionTextCapacity() u32 {
    return session_text.len;
}
pub export fn saveStored() u32 {
    const length = saveSession();
    if (length == 0) return 0;
    return @intCast(base64.Encoder.encode(&session_text, session_buffer[0..length]).len);
}
pub export fn restoreStored(length: u32) u32 {
    if (mounted or session_prepared) return 0;
    restore_failed = true;
    if (length > session_text.len) return 0;
    const encoded = session_text[0..length];
    const size = base64.Decoder.calcSizeForSlice(encoded) catch return 0;
    if (size > session_buffer.len) return 0;
    base64.Decoder.decode(session_buffer[0..size], encoded) catch return 0;
    if (restoreSession(@intCast(size)) == 0) return 0;
    restore_failed = false;
    return 1;
}

// A storage report never replaces the render being inspected. The borrowed
// status string shares the text transfer buffer with the encoded snapshot.
pub export fn sessionFeedback(result: u32) u32 {
    const write = std.enums.fromInt(WriteResult, result) orelse return 0;
    if (mode == .patch and output_len != 0) restore_failed = false;
    const message: []const u8 = switch (write) {
        .unavailable => "Saving unavailable · leaving or reloading may lose changes",
        .saved => if (restore_failed)
            "Saved data could not be restored · sample loaded in this tab"
        else
            "Saved in this tab · survives page changes and reloads",
    };
    save_feedback = message;
    @memcpy(session_text[0..message.len], message);
    return @intCast(message.len);
}

test "secondary projection preserves task output and session text, and republishes on resync" {
    try std.testing.expect(initInspector() > 0 and init() > 0);
    const task = try std.testing.allocator.dupe(u8, output[0..output_len]);
    defer std.testing.allocator.free(task);
    try std.testing.expect(sessionFeedback(0) > 0);
    const encoded = try std.testing.allocator.dupe(u8, session_text[0..saveStored()]);
    defer std.testing.allocator.free(encoded);
    const first = renderFeedback();
    try std.testing.expect(first > 0);
    try std.testing.expect(std.mem.indexOf(u8, feedback_output[0..@intCast(first)], "Saving unavailable") != null);
    try std.testing.expectEqual(0, renderFeedback());
    @memcpy(inspection_view[0..3], "how");
    try std.testing.expect(inspectEvent(3, 0) > 0 and renderInspector() >= 0);
    const delta = renderFeedback();
    try std.testing.expect(delta > 0 and delta < first);
    try std.testing.expectEqual(0, renderFeedback());
    try std.testing.expectEqualStrings(task, output[0..output_len]);
    try std.testing.expectEqualStrings(encoded, session_text[0..encoded.len]);
    invalidateFeedback();
    const replay = renderFeedback();
    try std.testing.expect(replay > delta);
    try std.testing.expect(resync() > 0);
    try std.testing.expectEqual(replay, renderFeedback());
    try std.testing.expect(initInspector() > 0);
}

test "stored text round trips legacy bytes and rejects hostile lengths before mount" {
    _ = init();
    inputForTest(Field.title.kind(3), "Retain <&> 🧭");
    const original = try std.testing.allocator.dupe(u8, session_buffer[0..saveSession()]);
    defer std.testing.allocator.free(original);
    const text = try std.testing.allocator.dupe(u8, session_text[0..saveStored()]);
    defer std.testing.allocator.free(text);
    try std.testing.expect(std.mem.startsWith(u8, text, "WkdXMQ"));
    mounted = false;
    defer {
        mounted = true;
        session_prepared = false;
        restore_failed = false;
    }
    state = seed();
    @memset(&session_text, 'A');
    for ([_]u32{ 0, 1, 4, session_text.len, session_text.len + 1 }) |length| {
        try std.testing.expectEqual(@as(u32, 0), restoreStored(length));
        try std.testing.expect(!session_prepared);
        try std.testing.expectEqualStrings("Build the component library", state.tasks[2].title.slice());
    }
    @memcpy(session_text[0..text.len], text);
    session_text[5] = '%';
    try std.testing.expectEqual(@as(u32, 0), restoreStored(@intCast(text.len)));
    @memcpy(session_text[0..text.len], text);
    try std.testing.expectEqual(@as(u32, 1), restoreStored(@intCast(text.len)));
    try std.testing.expectEqual(@as(u32, 0), restoreStored(0));
    _ = init();
    try std.testing.expectEqualStrings("Retain <&> 🧭", state.tasks[2].title.slice());
    try std.testing.expectEqualSlices(u8, original, session_buffer[0..saveSession()]);
    try std.testing.expectEqual(@as(u32, 0), restoreStored(@intCast(text.len)));
}

test "session feedback reflects restore and storage outcomes without disturbing patches" {
    mounted = false;
    _ = restoreStored(0);
    _ = init();
    try std.testing.expectEqual(@as(u32, 0), sessionFeedback(2));
    try std.testing.expect(std.mem.indexOf(u8, session_text[0..sessionFeedback(1)], "could not be restored") != null);
    _ = dispatch(999, 0);
    try std.testing.expect(std.mem.indexOf(u8, session_text[0..sessionFeedback(1)], "could not be restored") != null);
    _ = dispatch(@backingInt(Action.add), 0);
    const stream = try std.testing.allocator.dupe(u8, output[0..output_len]);
    defer std.testing.allocator.free(stream);
    try std.testing.expect(std.mem.startsWith(u8, session_text[0..sessionFeedback(0)], "Saving unavailable"));
    try std.testing.expect(std.mem.startsWith(u8, session_text[0..sessionFeedback(1)], "Saved in this tab"));
    try std.testing.expectEqualSlices(u8, stream, output[0..output_len]);
}

fn inputForTest(kind: u32, value: []const u8) void {
    @memcpy(exchange[0..value.len], value);
    _ = setInput(kind, @intCast(value.len));
}
test "workspace inspection reports mounts and retained edits without touching output" {
    _ = init();
    try std.testing.expectEqual(@intFromPtr(&inspection), getInspectionBuffer());
    const mounted_summary = inspection[0..inspectRender()];
    try std.testing.expect(std.mem.startsWith(u8, mounted_summary, "{\"mode\":\"full\",\"bytes\":"));
    try std.testing.expect(std.mem.endsWith(u8, mounted_summary, ",\"count\":0,\"commands\":[]}"));

    const title = "Private draft 🧭";
    inputForTest(Field.title.kind(3), title);
    const original = try std.testing.allocator.dupe(u8, output[0..output_len]);
    defer std.testing.allocator.free(original);
    const report = inspection[0..inspectRender()];
    try std.testing.expect(std.mem.indexOf(u8, report, "\"op\":\"T\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, report, "\"op\":\"V\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, report, title) == null);
    try std.testing.expectEqualStrings(original, output[0..output_len]);
    try std.testing.expectEqualStrings(title, state.tasks[2].title.slice());

    _ = dispatch(@backingInt(Action.up), 3);
    try std.testing.expect(std.mem.indexOf(u8, inspection[0..inspectRender()], "\"op\":\"M\"") != null);
}
test "workspace edits and reorders emit leaf and move patches" {
    try std.testing.expect(init() > 0);
    inputForTest(Field.title.kind(3), "Reusable controls <&>");
    try std.testing.expectEqualStrings("Reusable controls <&>", state.tasks[2].title.slice());
    try std.testing.expect(std.mem.indexOf(u8, output[0..output_len], "H\t") == null);
    _ = dispatch(@backingInt(Action.up), 3);
    try std.testing.expectEqual(@as(u32, 3), state.tasks[1].id);
    try std.testing.expect(std.mem.indexOf(u8, output[0..output_len], "M\t") != null);
    try std.testing.expect(std.mem.indexOf(u8, output[0..output_len], "H\t") == null);
    try std.testing.expect(resync() > 0);
}

test "edits and row actions target their own task even after selection changes" {
    _ = init();
    _ = dispatch(@backingInt(Action.select), 5);
    try std.testing.expect(std.mem.indexOf(u8, output[0..output_len], "F\t") == null);
    inputForTest(Field.title.kind(2), "New name");
    inputForTest(Field.notes.kind(2), "First line\nSecond line");
    inputForTest(Field.status.kind(2), "active");
    inputForTest(Field.priority.kind(2), "low");
    inputForTest(Field.owner.kind(2), "2");
    try std.testing.expectEqualStrings("New name", state.tasks[1].title.slice());
    try std.testing.expectEqualStrings("First line\nSecond line", state.tasks[1].notes.slice());
    try std.testing.expectEqual(Status.active, state.tasks[1].status);
    try std.testing.expectEqual(Priority.low, state.tasks[1].priority);
    try std.testing.expectEqual(@as(u8, 2), state.tasks[1].owner);
    try std.testing.expectEqual(@as(u32, 2), state.selected);
    try std.testing.expectEqualStrings("Write the product story", state.tasks[4].title.slice());
    try std.testing.expectEqual(@as(u32, 2), state.activity[0].task);
    _ = dispatch(@backingInt(Action.complete), 5);
    try std.testing.expectEqual(Status.done, state.tasks[4].status);
    try std.testing.expectEqual(@as(u32, 5), state.selected);
    _ = dispatch(@backingInt(Action.remove), 2);
    try std.testing.expect(indexOf(&state, 2) == null);
    try std.testing.expectEqual(@as(u32, 5), state.selected);
    inputForTest(Field.title.kind(2), "Stale edit");
    try std.testing.expectEqual(@as(usize, 0), output_len);
    try std.testing.expectEqualStrings("Build the component library", state.tasks[1].title.slice());
    for ([_]Action{ .select, .up, .down, .remove, .complete }) |action| {
        for ([_]i32{ -1, 0, 2, 9999 }) |id| try std.testing.expectEqual(@as(u32, 0), dispatch(@backingInt(action), id));
    }
}

test "removing a visible task keeps selection adjacent in sorted and filtered order" {
    _ = init();
    _ = dispatch(@backingInt(Action.filter), 2);
    inputForTest(@backingInt(Input.sort), "title");
    // The visible order is 3, 7, 4. Deleting the middle task selects its
    // visible successor. Completing that last task selects its predecessor.
    _ = dispatch(@backingInt(Action.select), 7);
    _ = dispatch(@backingInt(Action.remove), 7);
    try std.testing.expectEqual(@as(u32, 4), state.selected);
    _ = dispatch(@backingInt(Action.complete), 4);
    try std.testing.expectEqual(@as(u32, 3), state.selected);
    _ = dispatch(@backingInt(Action.remove), 3);
    try std.testing.expect(indexOf(&state, state.selected) != null);
    try std.testing.expect(saveSession() > 0);

    _ = init();
    _ = dispatch(@backingInt(Action.filter), 2);
    inputForTest(Field.status.kind(4), "done");
    try std.testing.expectEqual(@as(u32, 7), state.selected);
}

test "field validation follows browser lengths and rejects malformed controls" {
    _ = init();
    const name = "🧭" ++ @as([46]u8, @splat('x'));
    const notes = "界" ++ @as([255]u8, @splat('x'));
    inputForTest(Field.title.kind(3), name);
    inputForTest(Field.notes.kind(3), notes);
    const previous_activity = state.next_activity;
    for ([_][]const u8{ name ++ "x", "", " \t", "\u{a0}\u{2009}", "a\nb", "a\x00b", "a\xf0" }) |value| {
        inputForTest(Field.title.kind(3), value);
        try std.testing.expectEqualStrings(name, state.tasks[2].title.slice());
    }
    inputForTest(Field.notes.kind(3), notes ++ "x");
    try std.testing.expectEqualStrings(notes, state.tasks[2].notes.slice());
    const malformed = [_]struct { kind: u32, value: []const u8 }{
        .{ .kind = Field.status.kind(3), .value = "Active" },
        .{ .kind = Field.priority.kind(3), .value = "critical" },
        .{ .kind = Field.owner.kind(3), .value = "01" },
        .{ .kind = Field.owner.kind(3), .value = "3" },
        .{ .kind = Field.owner.kind(3), .value = "-1" },
        .{ .kind = Field.stride * 3 + 7, .value = "Invalid field" },
        .{ .kind = std.math.maxInt(u32), .value = "Invalid id" },
        .{ .kind = @backingInt(Input.search), .value = name ++ "x" },
    };
    for (malformed) |invalid| {
        inputForTest(invalid.kind, invalid.value);
        try std.testing.expectEqual(@as(usize, 0), output_len);
    }
    try std.testing.expectEqual(previous_activity, state.next_activity);
    try std.testing.expectEqualStrings(name, state.activity[0].detail.slice());
}

test "drag and keyboard moves preserve filtered slots and reject impossible moves" {
    _ = init();
    _ = dispatch(@backingInt(Action.filter), 2);
    // Active tasks occupy slots 3, 4 and 7.
    const drop = @backingInt(Input.reorder);
    inputForTest(drop, "3:7");
    try std.testing.expect(std.mem.indexOf(u8, output[0..output_len], "M\t") != null);
    try std.testing.expect(std.mem.indexOf(u8, output[0..output_len], "J\t") == null);
    try std.testing.expect(std.mem.indexOf(u8, output[0..output_len], "D\t") == null);
    for ([_]u32{ 1, 2, 4, 7, 5, 6, 3, 8 }, 0..) |id, i| try std.testing.expectEqual(id, state.tasks[i].id);
    try std.testing.expectEqual(@as(u32, 0), dispatch(@backingInt(Action.down), 3));
    try std.testing.expectEqual(@as(u32, 0), dispatch(@backingInt(Action.up), 4));
    _ = dispatch(@backingInt(Action.up), 3);
    for ([_]u32{ 1, 2, 4, 3, 5, 6, 7, 8 }, 0..) |id, i| try std.testing.expectEqual(id, state.tasks[i].id);
    inputForTest(drop, "3:4");
    for (state.tasks[0..8], 1..) |task, id| try std.testing.expectEqual(id, task.id);
    for ([_][]const u8{ "", ":", "3", "3:", "3:3", "03:4", "3:+4", "3:4:7", "3:10000", "1:3", "3:5", "7:9" }) |value| {
        inputForTest(drop, value);
        try std.testing.expectEqual(@as(usize, 0), output_len);
    }
    inputForTest(Field.title.kind(1), "Hidden task");
    try std.testing.expectEqual(@as(usize, 0), output_len);
    inputForTest(@backingInt(Input.sort), "title");
    inputForTest(drop, "3:7");
    try std.testing.expectEqual(@as(usize, 0), output_len);
    try std.testing.expectEqual(@as(u32, 0), dispatch(@backingInt(Action.down), 3));
    for (state.tasks[0..8], 1..) |task, id| try std.testing.expectEqual(id, task.id);
}

test "workspace font preference is bounded retained on reset and recovered" {
    _ = init();
    inputForTest(Field.notes.kind(3), "Keep my draft");
    _ = dispatch(@backingInt(Action.font_increase), 0);
    try std.testing.expect(std.mem.indexOf(u8, output[0..output_len], "--font-scale:110") != null);
    try std.testing.expect(std.mem.indexOf(u8, output[0..output_len], "H\t") == null);
    try std.testing.expectEqualStrings("Keep my draft", state.tasks[2].notes.slice());
    for (0..30) |_| _ = dispatch(@backingInt(Action.font_increase), 0);
    try std.testing.expectEqual(@as(u8, 140), state.font_size);
    try std.testing.expectEqual(@as(u32, 0), dispatch(@backingInt(Action.font_increase), 0));
    _ = dispatch(@backingInt(Action.reset), 0);
    try std.testing.expectEqual(@as(u8, 140), state.font_size);
    try std.testing.expect(resync() > 0);
    try std.testing.expect(std.mem.indexOf(u8, output[0..output_len], "--font-scale:140") != null);
    for (0..30) |_| _ = dispatch(@backingInt(Action.font_decrease), 0);
    try std.testing.expectEqual(@as(u8, 80), state.font_size);
    try std.testing.expectEqual(@as(u32, 0), dispatch(@backingInt(Action.font_decrease), 0));
    _ = init();
    try std.testing.expectEqual(@as(u8, 100), state.font_size);
}

test "workspace bounds creation removal and malformed input" {
    _ = init();
    @memset(exchange[0..193], 'x');
    _ = setInput(Field.title.kind(3), 193);
    try std.testing.expectEqualStrings("Build the component library", state.tasks[2].title.slice());
    exchange[0] = 0xff;
    _ = setInput(Field.title.kind(3), 1);
    _ = setInput(Field.title.kind(3), exchange.len + 1);
    try std.testing.expectEqualStrings("Build the component library", state.tasks[2].title.slice());
    for (0..30) |_| _ = dispatch(@backingInt(Action.add), 0);
    try std.testing.expectEqual(@as(usize, max_tasks), state.len);
    try std.testing.expect(resync() > 0);
    for (0..max_tasks) |_| _ = dispatch(@backingInt(Action.remove), @intCast(state.selected));
    try std.testing.expectEqual(@as(usize, 0), state.len);
    try std.testing.expect(resync() > 0);
    _ = dispatch(@backingInt(Action.reset), 0);
    try std.testing.expectEqual(@as(usize, 8), state.len);
}
test "workspace filters and escaped maximum values survive recovery" {
    _ = init();
    inputForTest(@backingInt(Input.search), "COMPONENT");
    try std.testing.expect(matches(&state, &state.tasks[2]));
    try std.testing.expect(!matches(&state, &state.tasks[0]));
    _ = dispatch(@backingInt(Action.clear), 0);
    @memset(exchange[0..256], '"');
    _ = setInput(Field.notes.kind(3), 256);
    try std.testing.expectEqual(@as(usize, 256), state.tasks[2].notes.len);
    try std.testing.expect(resync() > 0);
}

test "workspace maximum escaped task collection admits full recovery" {
    var candidate = seed();
    candidate.len = max_tasks;
    candidate.next_id = 10000;
    candidate.selected = 9999;
    var title: [192]u8 = @splat('"');
    var notes: [1024]u8 = @splat('"');
    for (&candidate.tasks, 0..) |*task, i| {
        task.* = .{ .id = @intCast(i + 9976), .code = Text(16).from("FW-10099"), .title = Text(192).from(&title), .notes = Text(1024).from(&notes), .owner = 2 };
    }
    candidate.activity_len = max_activity;
    candidate.next_activity = 10000;
    for (&candidate.activity, 0..) |*item, i| item.* = .{
        .id = @intCast(i + 9995),
        .task = 9999,
        .label = "Updated task details",
        .detail = Text(192).from(&title),
    };
    candidate.query = Text(192).from(&title);
    try std.testing.expect(render(.{ .candidate = candidate, .mode = .full }) > 0);
    try std.testing.expectEqual(@as(usize, max_tasks), state.len);
    inputForTest(@backingInt(Input.search), "no match");
    try std.testing.expectEqual(max_tasks, std.mem.count(u8, output[0..output_len], "D\t"));
    try std.testing.expect(dispatch(@backingInt(Action.clear), 0) > 0);
    try std.testing.expectEqual(max_tasks, std.mem.count(u8, output[0..output_len], "J\t"));
    try std.testing.expect(inspectRender() > 0);
    try std.testing.expect(resync() > 0);
}

test "workspace sessions round trip bounded owned state" {
    var original = seed();
    original.len = max_tasks;
    original.next_id = max_tasks + 1;
    original.selected = max_tasks;
    original.filter = 2;
    original.sort = .priority;
    original.font_size = 140;
    var title: [192]u8 = @splat('"');
    var notes: [1024]u8 = @splat('"');
    for (&original.tasks, 0..) |*task, i| task.* = .{
        .id = @intCast(i + 1),
        .title = Text(192).from(&title),
        .notes = Text(1024).from(&notes),
        .status = .active,
        .priority = .low,
        .owner = 2,
    };
    original.query = Text(192).from(&title);
    original.activity_len = max_activity;
    original.next_activity = max_activity + 1;
    for (&original.activity, 0..) |*item, i| item.* = .{
        .id = @intCast(i + 1),
        .task = 24,
        .label = "Updated task details",
        .detail = Text(192).from(&title),
    };
    const length = try encodeSession(&original, &session_buffer);
    try std.testing.expect(length <= session_buffer.len);
    const restored = try decodeSession(session_buffer[0..length]);
    @memset(&session_buffer, 0); // Decoded state must not borrow the exchange buffer.
    try std.testing.expectEqual(@as(usize, 24), restored.len);
    try std.testing.expectEqual(@as(u32, 25), restored.next_id);
    try std.testing.expectEqual(@as(u32, 24), restored.selected);
    try std.testing.expectEqualStrings(&notes, restored.tasks[23].notes.slice());
    try std.testing.expectEqualStrings("FW-124", restored.tasks[23].code.slice());
    try std.testing.expectEqualStrings(&title, restored.activity[4].detail.slice());
    try std.testing.expectEqualStrings("Updated task details", restored.activity[4].label);
    try std.testing.expectEqualStrings(&title, restored.query.slice());
    try std.testing.expectEqual(original.sort, restored.sort);
    try std.testing.expectEqual(original.filter, restored.filter);
    try std.testing.expectEqual(original.font_size, restored.font_size);
    try std.testing.expect(render(.{ .candidate = restored, .mode = .full }) > 0);
    try std.testing.expect(resync() > 0);
}

test "workspace rejects malformed sessions atomically before mounting" {
    _ = init();
    mounted = false;
    defer mounted = true;
    const length = saveSession();
    for ([_]u32{ 0, 3, 4, length - 1, length + 1, session_buffer.len + 1 }) |bad_length| {
        try std.testing.expectEqual(@as(u32, 0), restoreSession(bad_length));
        try std.testing.expectEqualStrings("Build the component library", state.tasks[2].title.slice());
    }
    for ([_]usize{ 0, 4, 9, 10, 11 }) |offset| {
        _ = saveSession();
        session_buffer[offset] = 255; // Version, count, filter, enum and text scale.
        try std.testing.expectEqual(@as(u32, 0), restoreSession(length));
    }
    var bad = seed();
    bad.tasks[1].id = bad.tasks[0].id;
    try std.testing.expectEqual(@as(u32, 0), restoreSession(try encodeSession(&bad, &session_buffer)));
    bad = seed();
    bad.selected = 99;
    try std.testing.expectEqual(@as(u32, 0), restoreSession(try encodeSession(&bad, &session_buffer)));
    bad = seed();
    bad.next_id = 3;
    try std.testing.expectEqual(@as(u32, 0), restoreSession(try encodeSession(&bad, &session_buffer)));
    bad = seed();
    bad.tasks[0].owner = 3;
    try std.testing.expectEqual(@as(u32, 0), restoreSession(try encodeSession(&bad, &session_buffer)));
    bad = seed();
    bad.tasks[0].title.bytes[0] = 255;
    try std.testing.expectEqual(@as(u32, 0), restoreSession(try encodeSession(&bad, &session_buffer)));
    bad = seed();
    bad.next_activity = bad.activity[0].id;
    try std.testing.expectEqual(@as(u32, 0), restoreSession(try encodeSession(&bad, &session_buffer)));
    try std.testing.expectEqualStrings("Build the component library", state.tasks[2].title.slice());
    var valid = seed();
    valid.tasks[2].title = Text(192).from("Saved task 🧭");
    try std.testing.expectEqual(@as(u32, 1), restoreSession(try encodeSession(&valid, &session_buffer)));
    @memset(&session_buffer, 0);
    try std.testing.expect(init() > 0);
    try std.testing.expectEqualStrings("Saved task 🧭", state.tasks[2].title.slice());
    try std.testing.expectEqual(@as(u32, 0), restoreSession(saveSession()));
}
