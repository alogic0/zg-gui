//! Explicit Zig-owned leaves shared by initial projections and typed patches.
//! No HTML parsing or tree diffing: callers name every leaf and list membership key.
const std = @import("std");
const Html = @import("html.zig").Writer;
const patch = @import("patch.zig");

const snapshots = @import("snapshot.zig");

pub fn Projection(comptime capacity: usize) type {
    return struct {
        const Self = @This();
        pub const Snapshot = snapshots.Snapshot(capacity);
        pub const List = struct { node: u32, start: usize, writing: bool, replace: bool };
        pub const Child = struct { owner: u32, start: usize, writing: bool, append: bool };
        html: *Html,
        patches: ?*patch.Writer = null,
        previous: ?*const Snapshot = null,
        next: *Snapshot,
        writing: bool = true,

        fn changed(self: *Self, input: snapshots.Change) bool {
            return self.next.changed(.{ .previous = self.previous, .change = input }) catch {
                self.html.failed = true;
                return false;
            };
        }
        pub fn add(self: *Self, value: []const u8) void {
            if (self.writing) self.html.add(value);
        }
        pub fn print(self: *Self, comptime format: []const u8, args: anytype) void {
            if (self.writing) self.html.print(format, args);
        }
        pub fn escaped(self: *Self, value: []const u8) void {
            if (self.writing) self.html.escaped(value);
        }
        pub fn node(self: *Self, id: u32) void {
            self.print(" data-node-id=\"{d}\"", .{id});
        }
        pub fn attr(self: *Self, input: struct { node: u32, name: []const u8, value: ?[]const u8 }) void {
            const dirty = self.changed(.{ .node = input.node, .property = input.name, .value = input.value });
            if (self.writing) {
                if (input.value) |value| {
                    if (value.len == 0 and isBooleanAttribute(input.name)) {
                        self.html.booleanAttribute(input.name, true);
                    } else {
                        self.print(" {s}=\"", .{input.name});
                        self.escaped(value);
                        self.add("\"");
                    }
                }
            } else if (dirty) if (self.patches) |writer| {
                if (input.value) |value| writer.attribute(.{ .node = input.node, .name = input.name, .value = value }) else writer.removeAttribute(.{ .node = input.node, .name = input.name });
            };
        }
        pub fn visible(self: *Self, input: struct { node: u32, value: bool }) void {
            const id = input.node;
            const value = input.value;
            self.attr(.{ .node = id, .name = "hidden", .value = if (value) null else "" });
        }
        pub fn text(self: *Self, input: struct { node: u32, value: []const u8 }) void {
            const id = input.node;
            const value = input.value;
            const dirty = self.changed(.{ .node = id, .property = "#text", .value = value });
            if (self.writing) self.escaped(value) else if (dirty) if (self.patches) |writer| writer.text(.{ .node = id, .value = value });
        }
        pub fn textElement(self: *Self, comptime tag: []const u8, input: struct { node: u32, value: []const u8 }) void {
            const id = input.node;
            const value = input.value;
            self.add("<" ++ tag);
            self.node(id);
            self.add(">");
            self.text(.{ .node = id, .value = value });
            self.add("</" ++ tag ++ ">");
        }
        pub fn formValue(self: *Self, input: struct { node: u32, text_value: []const u8 }) void {
            const id = input.node;
            const text_value = input.text_value;
            const dirty = self.changed(.{ .node = id, .property = "#value", .value = text_value });
            if (self.writing) {
                self.add(" value=\"");
                self.escaped(text_value);
                self.add("\"");
            } else if (dirty) if (self.patches) |writer| writer.formValue(.{ .node = id, .value = text_value });
        }
        /// A domain revision names a new focus request, so later render passes
        /// never steal focus back from the user's current control.
        pub fn focus(self: *Self, input: struct { owner: u32, target: ?u32, revision: u32, mode: patch.FocusMode = .nearest }) void {
            var value: [16]u8 = undefined;
            const dirty = self.changed(.{ .node = input.owner, .property = "#focus", .value = std.fmt.bufPrint(&value, "{d}", .{input.revision}) catch unreachable });
            if (dirty and !self.writing and input.revision > 0) if (input.target) |target| if (self.patches) |writer| writer.focus(.{ .node = target, .mode = input.mode });
        }
        pub fn checked(self: *Self, input: struct { node: u32, value: bool }) void {
            const id = input.node;
            const value = input.value;
            const dirty = self.changed(.{ .node = id, .property = "#checked", .value = if (value) "true" else "false" });
            if (self.writing) {
                if (value) self.add(" checked");
            } else if (dirty) if (self.patches) |writer| writer.checked(.{ .node = id, .value = value });
        }
        pub fn selectedValue(self: *Self, input: struct { node: u32, value: []const u8 }) void {
            const id = input.node;
            const value = input.value;
            const dirty = self.changed(.{ .node = id, .property = "#value", .value = value });
            if (!self.writing and dirty) if (self.patches) |writer| writer.formValue(.{ .node = id, .value = value });
        }
        pub fn selectedValues(self: *Self, input: struct { node: u32, values: []const u8 }) void {
            const id = input.node;
            _ = self.changed(.{ .node = id, .property = "#values", .value = input.values });
        }
        pub fn textareaValue(self: *Self, input: struct { node: u32, value: []const u8 }) void {
            const id = input.node;
            const value = input.value;
            const dirty = self.changed(.{ .node = id, .property = "#value", .value = value });
            if (self.writing) {
                // HTML parsing consumes the first newline after <textarea>.
                if (value.len > 0 and (value[0] == '\n' or value[0] == '\r')) self.add("\n");
                self.escaped(value);
            } else if (dirty) if (self.patches) |writer| writer.formValue(.{ .node = id, .value = value });
        }
        /// Call inside the stable child-list element, with a domain membership key.
        /// Descendant patches are suppressed when this list introduces their nodes.
        pub fn beginList(self: *Self, input: struct { node: u32, membership: []const u8 }) List {
            const id = input.node;
            const membership = input.membership;
            const dirty = self.changed(.{ .node = id, .property = "#children", .value = membership });
            const list = List{ .node = id, .start = self.html.len, .writing = self.writing, .replace = !self.writing and self.patches != null and dirty };
            if (list.replace) self.writing = true;
            return list;
        }
        pub fn endList(self: *Self, list: List) void {
            self.writing = list.writing;
            if (list.replace) {
                self.patches.?.html(.{ .node = list.node, .value = self.html.slice()[list.start..] });
                self.html.len = list.start;
            }
        }
        /// Reconcile explicitly named children without replacing retained rows.
        /// Project each child with beginChild/endChild, then declare its order.
        pub fn keyedList(self: *Self, input: struct { owner: u32, nodes: []const u32 }) void {
            if (self.writing) return;
            const writer = self.patches orelse return;
            const previous = self.previous orelse return;
            const property = std.hash.Wyhash.hash(0, "#parent");
            const parent = std.hash.Wyhash.hash(1, std.mem.asBytes(&input.owner));
            for (previous.entries[0..previous.len]) |entry| {
                if (entry.property == property and entry.value == parent and
                    std.mem.indexOfScalar(u32, input.nodes, entry.node) == null)
                    writer.remove(entry.node);
            }
        }
        pub fn beginChild(self: *Self, input: struct { owner: u32, node: u32 }) Child {
            const added = self.changed(.{ .node = input.node, .property = "#parent", .value = std.mem.asBytes(&input.owner) });
            const child = Child{ .owner = input.owner, .start = self.html.len, .writing = self.writing, .append = !self.writing and self.patches != null and added };
            if (child.append) self.writing = true;
            return child;
        }
        pub fn endChild(self: *Self, child: Child) void {
            self.writing = child.writing;
            if (child.append) {
                self.patches.?.appendHtml(.{ .node = child.owner, .value = self.html.slice()[child.start..] });
                self.html.len = child.start;
            }
        }
        /// All nodes must already be children of owner. Reorder their existing
        /// DOM objects without replacing the list or any row controls.
        pub fn order(self: *Self, input: struct { owner: u32, nodes: []const u32 }) void {
            const dirty = self.changed(.{ .node = input.owner, .property = "#order", .value = std.mem.sliceAsBytes(input.nodes) });
            if (!dirty or self.writing or input.nodes.len < 2) return;
            if (self.patches) |writer| for (input.nodes[1..], 0..) |node_id, i| {
                writer.move(.{ .node = node_id, .sibling = input.nodes[i], .placement = .after });
            };
        }
    };
}

pub fn boolean(value: bool) []const u8 {
    return if (value) "true" else "false";
}

pub fn isBooleanAttribute(name: []const u8) bool {
    return std.mem.eql(u8, name, "disabled") or
        std.mem.eql(u8, name, "readonly") or
        std.mem.eql(u8, name, "inert") or
        std.mem.eql(u8, name, "autofocus") or
        std.mem.eql(u8, name, "required") or
        std.mem.eql(u8, name, "selected") or
        std.mem.eql(u8, name, "checked");
}

pub const StaticRenderer = StaticProjection(Html);

fn StaticProjection(comptime Output: type) type {
    return struct {
        const Self = @This();
        html: *Output,
        emit_node_ids: bool = false,

        pub const List = struct {};
        pub const Child = struct {};

        pub fn add(self: *Self, value: []const u8) void {
            self.html.add(value);
        }
        pub fn print(self: *Self, comptime format: []const u8, args: anytype) void {
            self.html.print(format, args);
        }
        pub fn escaped(self: *Self, value: []const u8) void {
            self.html.escaped(value);
        }
        pub fn node(self: *Self, id: u32) void {
            if (self.emit_node_ids) {
                self.print(" data-node-id=\"{d}\"", .{id});
            }
        }
        pub fn attr(self: *Self, input: struct { node: u32, name: []const u8, value: ?[]const u8 }) void {
            _ = input.node;
            if (input.value) |value| {
                if (value.len == 0 and isBooleanAttribute(input.name)) {
                    self.html.booleanAttribute(input.name, true);
                } else {
                    self.html.attribute(input.name, value);
                }
            }
        }
        pub fn visible(self: *Self, input: struct { node: u32, value: bool }) void {
            _ = input.node;
            if (!input.value) {
                self.html.add(" hidden");
            }
        }
        pub fn text(self: *Self, input: struct { node: u32, value: []const u8 }) void {
            _ = input.node;
            self.html.escaped(input.value);
        }
        pub fn textElement(self: *Self, comptime tag: []const u8, input: struct { node: u32, value: []const u8 }) void {
            self.add("<" ++ tag);
            self.node(input.node);
            self.add(">");
            self.text(input);
            self.add("</" ++ tag ++ ">");
        }
        pub fn formValue(self: *Self, input: struct { node: u32, text_value: []const u8 }) void {
            _ = input.node;
            self.html.attribute("value", input.text_value);
        }
        pub fn focus(self: *Self, input: anytype) void {
            _ = self;
            _ = input;
        }
        pub fn checked(self: *Self, input: struct { node: u32, value: bool }) void {
            _ = input.node;
            self.html.booleanAttribute("checked", input.value);
        }
        pub fn selectedValue(self: *Self, input: anytype) void {
            _ = self;
            _ = input;
        }
        pub fn selectedValues(self: *Self, input: anytype) void {
            _ = self;
            _ = input;
        }
        pub fn textareaValue(self: *Self, input: struct { node: u32, value: []const u8 }) void {
            _ = input.node;
            const value = input.value;
            if (value.len > 0 and (value[0] == '\n' or value[0] == '\r')) self.add("\n");
            self.escaped(value);
        }
        pub fn beginList(self: *Self, input: anytype) List {
            _ = self;
            _ = input;
            return .{};
        }
        pub fn endList(self: *Self, list: List) void {
            _ = self;
            _ = list;
        }
        pub fn keyedList(self: *Self, input: anytype) void {
            _ = self;
            _ = input;
        }
        pub fn beginChild(self: *Self, input: anytype) Child {
            _ = self;
            _ = input;
            return .{};
        }
        pub fn endChild(self: *Self, child: Child) void {
            _ = self;
            _ = child;
        }
        pub fn order(self: *Self, input: anytype) void {
            _ = self;
            _ = input;
        }
    };
}

/// Append static HTML directly to a caller-owned stream. The caller handles
/// flushing and discards any partial output if rendering or flushing fails.
pub fn renderHtmlTo(out: *std.Io.Writer, template_module: anytype, model: anytype) !void {
    const Stream = @import("html.zig").StreamingWriter;
    var writer = Stream{ .out = out };
    var renderer = StaticProjection(Stream){ .html = &writer };
    template_module.project(&renderer, model);
    if (writer.write_failed) return error.WriteFailed;
    if (writer.failed) return error.InvalidProjection;
}

pub fn renderHtml(writer: *Html, template_module: anytype, model: anytype) void {
    var renderer = StaticRenderer{ .html = writer };
    template_module.project(&renderer, model);
}

pub fn renderHtmlWithNodes(writer: *Html, template_module: anytype, model: anytype) void {
    var renderer = StaticRenderer{ .html = writer, .emit_node_ids = true };
    template_module.project(&renderer, model);
}

test "textarea HTML protects leading newlines without changing value patches" {
    const P = Projection(1);
    var bytes: [128]u8 = undefined;
    for ([_]struct { value: []const u8, html: []const u8 }{
        .{ .value = "", .html = "" },
        .{ .value = "plain", .html = "plain" },
        .{ .value = "\n", .html = "\n\n" },
        .{ .value = "\n\n<&>", .html = "\n\n\n&lt;&amp;&gt;" },
        .{ .value = "\r\ntext", .html = "\n\r\ntext" },
    }) |case| {
        var html = Html{ .buffer = &bytes };
        var previous = P.Snapshot{};
        var p = P{ .html = &html, .next = &previous };
        p.textareaValue(.{ .node = 1, .value = case.value });
        try std.testing.expect(!html.failed);
        try std.testing.expectEqualStrings(case.html, html.slice());

        html.len = 0;
        var next = P.Snapshot{};
        var writer = patch.Writer{ .output = &html };
        p = .{ .html = &html, .next = &next, .previous = &previous, .patches = &writer, .writing = false };
        p.textareaValue(.{ .node = 1, .value = case.value });
        try std.testing.expectEqualStrings("", html.slice());
        next.len = 0;
        p.textareaValue(.{ .node = 1, .value = "\nchanged" });
        try std.testing.expect(!html.failed);
        try std.testing.expectEqualStrings("V\t1\t\"\\nchanged\"\n", html.slice());
    }
}

test "textarea newline compensation rejects exhausted output and permits retry" {
    const P = Projection(1);
    var bytes: [8]u8 = undefined;
    var html = Html{ .buffer = &bytes };
    var previous = P.Snapshot{};
    var p = P{ .html = &html, .next = &previous };
    p.textareaValue(.{ .node = 1, .value = "old" });
    const saved = previous.entries[0].value;

    var next = P.Snapshot{};
    html = .{ .buffer = bytes[0..2] }; // The value fits, but its extra newline does not.
    p = .{ .html = &html, .previous = &previous, .next = &next };
    p.textareaValue(.{ .node = 1, .value = "\nx" });
    try std.testing.expect(html.failed);
    try std.testing.expectEqual(saved, previous.entries[0].value);

    html = .{ .buffer = &bytes };
    next.len = 0;
    p.textareaValue(.{ .node = 1, .value = "\nx" });
    try std.testing.expect(!html.failed);
    try std.testing.expectEqualStrings("\n\nx", html.slice());
    try std.testing.expectEqual(saved, previous.entries[0].value);
}

test "snapshot capacity rejects the candidate without modifying the previous snapshot" {
    const P = Projection(1);
    var bytes: [128]u8 = undefined;
    var html = Html{ .buffer = &bytes };
    var previous = P.Snapshot{};
    var p = P{ .html = &html, .next = &previous };
    p.text(.{ .node = 1, .value = "saved" });
    const saved = previous.entries[0];
    var next = P.Snapshot{};
    html.len = 0;
    p.previous = &previous;
    p.next = &next;
    p.text(.{ .node = 1, .value = "candidate" });
    p.text(.{ .node = 2, .value = "over capacity" });
    try std.testing.expect(html.failed);
    try std.testing.expectEqual(saved.value, previous.entries[0].value);
    try std.testing.expectEqual(@as(usize, 1), previous.len);
}

test "structural owners introduce descendants once and leaf changes never replace ancestors" {
    const P = Projection(8);
    var scratch_buffer: [1024]u8 = undefined;
    var output_buffer: [1024]u8 = undefined;
    var html = Html{ .buffer = &scratch_buffer };
    var output = Html{ .buffer = &output_buffer };
    var writer = patch.Writer{ .output = &output };
    var empty = P.Snapshot{};
    var mounted = P.Snapshot{};
    var p = P{ .html = &html, .patches = &writer, .previous = &empty, .next = &mounted, .writing = false };
    const list = p.beginList(.{ .node = 1, .membership = "item-42" });
    p.textElement("span", .{ .node = 2, .value = "one" });
    p.endList(list);
    try std.testing.expectEqualStrings("H\t1\t\"<span data-node-id=\\\"2\\\">one</span>\"\n", output.slice());
    output.len = 0;
    var updated = P.Snapshot{};
    p.previous = &mounted;
    p.next = &updated;
    const retained = p.beginList(.{ .node = 1, .membership = "item-42" });
    p.textElement("span", .{ .node = 2, .value = "two" });
    p.endList(retained);
    try std.testing.expectEqualStrings("T\t2\t\"two\"\n", output.slice());
    output.len = 0;
    var repeated = P.Snapshot{};
    p.previous = &updated;
    p.next = &repeated;
    const same = p.beginList(.{ .node = 1, .membership = "item-42" });
    p.textElement("span", .{ .node = 2, .value = "two" });
    p.endList(same);
    try std.testing.expectEqual(@as(usize, 0), output.len);
}

test "keyed child membership preserves retained rows and suppresses absent descendant patches" {
    const P = Projection(16);
    const Row = struct {
        fn project(p: *P, nodes: []const u32, text: []const u8) void {
            p.keyedList(.{ .owner = 1, .nodes = nodes });
            for (nodes) |node| {
                const child = p.beginChild(.{ .owner = 1, .node = node });
                p.add("<li");
                p.node(node);
                p.add(">");
                p.text(.{ .node = node, .value = text });
                p.add("</li>");
                p.endChild(child);
            }
            p.order(.{ .owner = 1, .nodes = nodes });
        }
    };
    var scratch_bytes: [2048]u8 = undefined;
    var output_bytes: [2048]u8 = undefined;
    var scratch = Html{ .buffer = &scratch_bytes };
    var output = Html{ .buffer = &output_bytes };
    var writer = patch.Writer{ .output = &output };
    var initial = P.Snapshot{};
    var p = P{ .html = &scratch, .next = &initial };
    Row.project(&p, &.{ 2, 3 }, "before");
    scratch.len = 0;
    var changed = P.Snapshot{};
    p = .{ .html = &scratch, .patches = &writer, .previous = &initial, .next = &changed, .writing = false };
    Row.project(&p, &.{ 3, 4 }, "after");
    try std.testing.expect(std.mem.indexOf(u8, output.slice(), "D\t2\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, output.slice(), "T\t3\t") != null);
    try std.testing.expect(std.mem.indexOf(u8, output.slice(), "J\t1\t") != null);
    try std.testing.expect(std.mem.indexOf(u8, output.slice(), "T\t4\t") == null);
    try std.testing.expect(std.mem.indexOf(u8, output.slice(), "D\t3\n") == null);
    try std.testing.expect(std.mem.indexOf(u8, output.slice(), "H\t") == null);
    try std.testing.expect(!scratch.failed and !output.failed);
    output.len = 0;
    var repeated = P.Snapshot{};
    p.previous = &changed;
    p.next = &repeated;
    Row.project(&p, &.{ 3, 4 }, "after");
    try std.testing.expectEqual(@as(usize, 0), output.len);
    // A newly introduced parent owns its children; append/remove/leaf commands
    // must not separately target descendants before that parent is installed.
    var mounted = P.Snapshot{};
    p.previous = &repeated;
    p.next = &mounted;
    const parent = p.beginList(.{ .node = 1, .membership = "new-parent" });
    Row.project(&p, &.{5}, "new");
    p.endList(parent);
    try std.testing.expect(std.mem.startsWith(u8, output.slice(), "H\t1\t"));
    try std.testing.expect(std.mem.indexOf(u8, output.slice(), "J\t") == null);
    try std.testing.expect(std.mem.indexOf(u8, output.slice(), "D\t") == null);
    try std.testing.expect(std.mem.indexOf(u8, output.slice(), "T\t") == null);
}

test "revision-owned focus exposes existing protocol modes without repeated requests" {
    const P = Projection(1);
    var before = P.Snapshot{};
    var after = P.Snapshot{};
    var bytes: [128]u8 = undefined;
    var patch_bytes: [128]u8 = undefined;
    var html = Html{ .buffer = &bytes };
    var output = Html{ .buffer = &patch_bytes };
    var writer = patch.Writer{ .output = &output };
    var p = P{ .html = &html, .next = &before };
    p.focus(.{ .owner = 1, .target = 2, .revision = 1 });
    try std.testing.expectEqual(@as(usize, 0), output.len);
    p = .{ .html = &html, .patches = &writer, .previous = &before, .next = &after, .writing = false };
    p.focus(.{ .owner = 1, .target = 2, .revision = 2 });
    try std.testing.expectEqualStrings("F\t2\tnearest\n", output.slice());
    try std.testing.expectEqual(@as(usize, 1), after.len);
    before = after;
    after = .{};
    output.len = 0;
    p.focus(.{ .owner = 1, .target = 3, .revision = 2, .mode = .preserve_scroll });
    try std.testing.expectEqual(@as(usize, 0), output.len);
    before = after;
    after = .{};
    p.focus(.{ .owner = 1, .target = 2, .revision = 3, .mode = .preserve_scroll });
    try std.testing.expectEqualStrings("F\t2\n", output.slice());
    before = after;
    after = .{};
    output.len = 0;
    p.focus(.{ .owner = 1, .target = 2, .revision = 4, .mode = .end });
    try std.testing.expectEqualStrings("F\t2\tend\n", output.slice());
    try std.testing.expect(!html.failed and !output.failed);
}
