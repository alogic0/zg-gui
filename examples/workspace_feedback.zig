//! Auxiliary leaves in the workspace root. The task projection emits their
//! initial markup. This snapshot tracks changes after the host has mounted.
const std = @import("std");
const gui = @import("zg_gui");
const nodes = @import("workspace_template").nodes;
const Step = @import("inspector_view.zig").Step;
const P = gui.Projection(8);

pub const View = struct {
    open: bool,
    how: bool,
    step: ?Step,
    status: []const u8,
    save: []const u8,
};

pub const Feedback = struct {
    snapshot: P.Snapshot = .{},

    /// A new document or rejected patch needs every leaf on the next pass.
    pub fn invalidate(self: *Feedback) void {
        self.snapshot.len = 0;
    }

    /// Borrow both labels for this call. Publish only the returned prefix.
    /// Writer failure leaves the last successful snapshot intact.
    pub fn project(self: *Feedback, view: View, output: []u8) !u32 {
        if (!std.unicode.utf8ValidateSlice(view.status) or !std.unicode.utf8ValidateSlice(view.save)) return error.InvalidUtf8;
        var next = P.Snapshot{};
        var stream = gui.html.Writer{ .buffer = output };
        var patches = gui.patch.Writer{ .output = &stream };
        // These owners only emit leaf patches, so there is no HTML scratch.
        var p = P{ .html = &stream, .patches = &patches, .previous = &self.snapshot, .next = &next, .writing = false };
        p.attr(.{ .node = nodes.inspector_toggle, .name = "aria-expanded", .value = if (view.open) "true" else "false" });
        p.attr(.{ .node = nodes.guide_toggle, .name = "aria-expanded", .value = if (view.how) "true" else "false" });
        p.visible(.{ .node = nodes.guide, .value = view.how });
        inline for (.{ Step.edit, Step.move, Step.filter }, .{ nodes.guide_edit, nodes.guide_move, nodes.guide_filter }) |step, node| {
            p.attr(.{ .node = node, .name = "aria-current", .value = if (view.step == step) "step" else null });
        }
        p.text(.{ .node = nodes.guide_status, .value = view.status });
        p.text(.{ .node = nodes.save_status, .value = view.save });
        if (stream.failed) return error.NoSpaceLeft;
        const length = std.math.cast(u32, stream.len) orelse return error.Overflow;
        self.snapshot = next;
        return length;
    }
};

const example = View{ .open = true, .how = true, .step = .edit, .status = "Type \"name\"\nthen save", .save = "Saved" };

test "workspace feedback patches only changed leaves and republishes after invalidation" {
    var feedback = Feedback{};
    var buffer: [1024]u8 = undefined;
    var view = example;
    const all = std.fmt.comptimePrint(
        "A\t{d}\taria-expanded\ttrue\nA\t{d}\taria-expanded\ttrue\nR\t{d}\thidden\n" ++
            "A\t{d}\taria-current\tstep\nR\t{d}\taria-current\nR\t{d}\taria-current\n" ++
            "T\t{d}\t\"Type \\\"name\\\"\\nthen save\"\nT\t{d}\t\"Saved\"\n",
        .{ nodes.inspector_toggle, nodes.guide_toggle, nodes.guide, nodes.guide_edit, nodes.guide_move, nodes.guide_filter, nodes.guide_status, nodes.save_status },
    );
    try std.testing.expectEqualStrings(all, buffer[0..try feedback.project(view, &buffer)]);
    try std.testing.expectEqual(0, try feedback.project(view, &buffer));
    feedback.invalidate();
    try std.testing.expectEqualStrings(all, buffer[0..try feedback.project(view, &buffer)]);

    view.step = .filter;
    try std.testing.expectEqualStrings(std.fmt.comptimePrint(
        "R\t{d}\taria-current\nA\t{d}\taria-current\tstep\n",
        .{ nodes.guide_edit, nodes.guide_filter },
    ), buffer[0..try feedback.project(view, &buffer)]);
    view.how = false;
    view.step = null;
    try std.testing.expectEqualStrings(std.fmt.comptimePrint(
        "A\t{d}\taria-expanded\tfalse\nA\t{d}\thidden\t\nR\t{d}\taria-current\n",
        .{ nodes.guide_toggle, nodes.guide, nodes.guide_filter },
    ), buffer[0..try feedback.project(view, &buffer)]);
}

test "workspace feedback rejects invalid and partial output before committing" {
    var feedback = Feedback{};
    var buffer: [1024]u8 = undefined;
    _ = try feedback.project(example, &buffer);
    var view = example;
    view.status = "\xff";
    try std.testing.expectError(error.InvalidUtf8, feedback.project(view, &buffer));
    view.status = example.status;
    view.save = "\xff";
    try std.testing.expectError(error.InvalidUtf8, feedback.project(view, &buffer));
    view.save = "Try again";
    try std.testing.expectError(error.NoSpaceLeft, feedback.project(view, buffer[0..5]));
    try std.testing.expectEqual(0, try feedback.project(example, &buffer));
    try std.testing.expectEqualStrings(std.fmt.comptimePrint("T\t{d}\t\"Try again\"\n", .{nodes.save_status}), buffer[0..try feedback.project(view, &buffer)]);
}
