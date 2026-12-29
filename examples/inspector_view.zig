//! Independent inspector projection. Only the snapshot outlives a render.
const std = @import("std");
const gui = @import("zg_gui");
const template = @import("inspector_template");
const P = gui.Projection(template.snapshot_capacity);
const Text = []const u8;
pub const limit = 24;
pub const Step = enum { edit, move, filter };

pub const Entry = struct {
    position: u32,
    node: u32,
    op: ?Text = null,
    label: Text,
    description: Text,
    disabled: bool = false,
    pressed: bool = false,
};

pub const View = struct {
    open: bool = false,
    paused: bool = false,
    shortcuts: bool = false,
    steps: bool = false,
    step: ?Step = null,
    hint: Text = "",
    summary: Text = "",
    heading: Text = "",
    state: Text = "Live",
    pause: Text = "Pause",
    filter: Text = "3. Filter",
    move: Text = "Move up",
    can_next: bool = false,
    can_edit: bool = false,
    can_move: bool = false,
    entries: []const Entry = &.{},

    fn current(self: *const View, step: Step) ?Text {
        return if (self.step == step) "step" else null;
    }
};

// Multiple commands can address one node. Each retained button represents its
// position in the report, even when the next update changes its target.
const Button = struct {
    position: u32,
    entry: *const Entry,
    disabled: bool,
    pressed: ?bool,
};

pub const Renderer = struct {
    snapshot: P.Snapshot = .{},

    /// Borrow the view for this call. Publish only the returned prefix of
    /// output. A failed projection leaves the last successful snapshot intact.
    pub fn render(self: *Renderer, view: View, mode: gui.patch.RenderMode, output: []u8) !u32 {
        const patch = mode == .patch;
        if (patch and self.snapshot.len == 0) return error.MissingInitialRender;
        if (view.entries.len > limit) return error.TooManyEntries;
        var buttons: [limit]Button = undefined;
        for (view.entries, 0..) |*entry, i| {
            if (entry.position != i + 1) return error.InvalidPosition;
            const disabled = view.paused or entry.disabled;
            buttons[i] = .{
                .position = entry.position,
                .entry = entry,
                .disabled = disabled,
                .pressed = if (entry.pressed and !disabled) true else null,
            };
        }

        // A patch needs temporary HTML only for one newly introduced row.
        var scratch: [2048]u8 = undefined;
        var next = P.Snapshot{};
        var html = gui.html.Writer{ .buffer = if (patch) &scratch else output };
        var stream = gui.html.Writer{ .buffer = output };
        var patches = gui.patch.Writer{ .output = &stream };
        var p = P{
            .html = &html,
            .next = &next,
            .previous = if (patch) &self.snapshot else null,
            .patches = if (patch) &patches else null,
            .writing = !patch,
        };
        template.project(&p, .{
            .panel = &view,
            .next_disabled = !view.can_next,
            .move_disabled = !view.can_move,
            .edit_disabled = !view.can_edit,
            .edit_current = view.current(.edit),
            .move_current = view.current(.move),
            .filter_current = view.current(.filter),
            .entries = buttons[0..view.entries.len],
        });
        if (html.failed or stream.failed) return error.NoSpaceLeft;
        const length = std.math.cast(u32, if (patch) stream.len else html.len) orelse return error.Overflow;
        self.snapshot = next;
        return length;
    }
};

test "inspector projects live targets and guide state with escaped text" {
    var renderer = Renderer{};
    var buffer: [32 * 1024]u8 = undefined;
    const view = View{
        .open = true,
        .step = .edit,
        .steps = true,
        .entries = &.{.{ .position = 1, .node = 17, .label = "Name", .description = "input[data-field=\"title\"] <&>" }},
    };
    const html = buffer[0..try renderer.render(view, .full, &buffer)];
    try std.testing.expect(std.mem.indexOf(u8, html, "input[data-field=&quot;title&quot;] &lt;&amp;&gt;") != null);
    try std.testing.expectEqual(1, std.mem.count(u8, html, "aria-current=\"step\""));
    try std.testing.expectEqual(1, std.mem.count(u8, html, "data-target=\"17\""));
    try std.testing.expect(std.mem.indexOf(u8, html, "data-op=") == null);
    try std.testing.expectEqual(0, try renderer.render(view, .patch, &buffer));
}

test "inspector retains repeated targets through selection and pause" {
    var renderer = Renderer{};
    var buffer: [32 * 1024]u8 = undefined;
    var entries = [_]Entry{
        .{ .position = 1, .node = 17, .op = "V", .label = "Set value", .description = "input" },
        .{ .position = 2, .node = 17, .op = "A", .label = "Set attribute", .description = "input" },
    };
    var view = View{ .open = true, .entries = &entries };
    const html = buffer[0..try renderer.render(view, .full, &buffer)];
    try std.testing.expectEqual(2, std.mem.count(u8, html, "data-target=\"17\""));
    entries[1].pressed = true;
    const highlight = buffer[0..try renderer.render(view, .patch, &buffer)];
    try std.testing.expectEqual(1, std.mem.count(u8, highlight, "\n"));
    try std.testing.expect(std.mem.endsWith(u8, highlight, "\taria-pressed\ttrue\n"));
    view.paused = true;
    const pause = buffer[0..try renderer.render(view, .patch, &buffer)];
    try std.testing.expectEqual(2, std.mem.count(u8, pause, "\tdisabled\t\n"));
    try std.testing.expectEqual(1, std.mem.count(u8, pause, "\taria-pressed\n"));
    view.paused = false;
    entries[1].pressed = false;
    entries[0].op = null;
    const resumed = buffer[0..try renderer.render(view, .patch, &buffer)];
    try std.testing.expectEqual(2, std.mem.count(u8, resumed, "\tdisabled\n"));
    try std.testing.expectEqual(1, std.mem.count(u8, resumed, "\tdata-op\n"));
    var commands = std.mem.tokenizeScalar(u8, resumed, '\n');
    while (commands.next()) |line| try std.testing.expect(line[0] == 'A' or line[0] == 'R');
}

test "inspector admits a full preview and rejects invalid or partial renders atomically" {
    var renderer = Renderer{};
    var buffer: [32 * 1024]u8 = undefined;
    try std.testing.expectError(error.MissingInitialRender, renderer.render(.{}, .patch, &buffer));
    _ = try renderer.render(.{}, .full, &buffer);
    var entries: [limit + 1]Entry = undefined;
    for (&entries, 0..) |*entry, i| entry.* = .{
        .position = @intCast(i + 1),
        .node = std.math.maxInt(u32),
        .op = "A",
        .label = &@as([24]u8, @splat('"')),
        .description = &@as([64]u8, @splat('"')),
    };
    var view = View{ .open = true, .entries = &entries };
    try std.testing.expectError(error.TooManyEntries, renderer.render(view, .patch, &buffer));
    view.entries = entries[1..];
    try std.testing.expectError(error.InvalidPosition, renderer.render(view, .patch, &buffer));
    view.entries = entries[0..limit];
    try std.testing.expectError(error.NoSpaceLeft, renderer.render(view, .full, buffer[0..40]));
    try std.testing.expectError(error.NoSpaceLeft, renderer.render(view, .patch, buffer[0..40]));
    entries[0].description = &@as([2048]u8, @splat('x'));
    try std.testing.expectError(error.NoSpaceLeft, renderer.render(view, .patch, &buffer));
    entries[0].description = entries[1].description;
    const update = buffer[0..try renderer.render(view, .patch, &buffer)];
    try std.testing.expectEqual(limit, std.mem.count(u8, update, "J\t"));
    try std.testing.expectEqual(0, try renderer.render(view, .patch, &buffer));
    const full = buffer[0..try renderer.render(view, .full, &buffer)];
    try std.testing.expectEqual(limit, std.mem.count(u8, full, "data-target=\"4294967295\""));
}
