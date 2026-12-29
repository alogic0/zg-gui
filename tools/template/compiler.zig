//! Native template compiler. No tokenizer or source text is linked into WASM.
const std = @import("std");
const html = @import("html-tokenizer");
const syntax = @import("template-syntax");
const Breakpoints = @import("browser-breakpoints").Breakpoints;
const Allocator = std.mem.Allocator;
const composition = @import("composition.zig");
const filters = @import("svg_filters.zig");
const Attr = html.Tokenizer.Attr;
const Error = error{ OutOfMemory, InvalidTemplate };
pub const max_source_bytes = composition.max_source_bytes;
pub const Diagnostic = composition.Diagnostic;
pub const Component = composition.Component;
pub const FragmentContext = enum { flow, dl, ul, ol, thead, tbody, tfoot, tr, select, optgroup };
pub const Input = struct {
    source: []const u8,
    name: []const u8,
    diagnostic: *Diagnostic,
    components: []const Component = &.{},
    fragment_context: FragmentContext = .flow,
};

const Node = struct {
    tag: html.Tokenizer.Token.Tag,
    attrs: []const Attr,
    children: std.ArrayList(usize) = .empty,
    close_start: usize,
    end: usize,
    slot: u32,
    loop_limit: ?usize = null,
    loop_depth: u32 = 0,
    factor: usize = 1,
};
const Emission = struct { idx: usize, loop_depth: u32, factor: usize };
const Code = struct {
    allocator: Allocator,
    bytes: std.ArrayList(u8) = .empty,
    fn add(c: *Code, value: []const u8) Error!void {
        if (c.bytes.items.len + value.len > 4 * 1024 * 1024) return error.InvalidTemplate;
        try c.bytes.appendSlice(c.allocator, value);
    }
    fn print(c: *Code, comptime format: []const u8, args: anytype) Error!void {
        try c.add(try std.fmt.allocPrint(c.allocator, format, args));
    }
    fn string(c: *Code, value: []const u8) Error!void {
        try c.add("\"");
        for (value) |byte| switch (byte) {
            '"' => try c.add("\\\""),
            '\\' => try c.add("\\\\"),
            '\n' => try c.add("\\n"),
            '\r' => try c.add("\\r"),
            '\t' => try c.add("\\t"),
            0...8, 11, 12, 14...31, 127 => try c.print("\\x{x:0>2}", .{byte}),
            else => try c.add(&.{byte}),
        };
        try c.add("\"");
    }
};

pub fn compile(allocator: Allocator, input: Input) Error![]u8 {
    input.diagnostic.* = .{};
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const document = try composition.expand(arena.allocator(), .{
        .file = .{ .source = input.source, .name = input.name },
        .components = input.components,
        .diagnostic = input.diagnostic,
    });
    var expanded = input;
    expanded.source = document.source;
    var compiler = Compiler{ .a = arena.allocator(), .input = expanded, .document = document, .code = .{ .allocator = arena.allocator() } };
    try compiler.parse();
    for (compiler.roots.items) |idx| try compiler.validate(.{ .idx = idx, .loop_depth = 0 });
    try compiler.generate();
    return mergeStaticRuns(allocator, compiler.code.bytes.items);
}

/// Consecutive static markup runs become one `p.add` call. The generator
/// emits each literal as it is produced, so an opening tag, its static
/// attributes and its `>` arrive as separate lines when nothing dynamic sits
/// between them; the escaped literal bodies concatenate as they are.
fn mergeStaticRuns(allocator: Allocator, code: []const u8) Error![]u8 {
    const prefix = "p.add(\"";
    const suffix = "\");";
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var pending: ?[]const u8 = null;
    var lines = std.mem.splitScalar(u8, code, '\n');
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, line, prefix) and std.mem.endsWith(u8, line, suffix) and line.len >= prefix.len + suffix.len) {
            const body = line[prefix.len .. line.len - suffix.len];
            if (pending == null) {
                try out.appendSlice(allocator, prefix);
                pending = body;
            }
            try out.appendSlice(allocator, body);
            continue;
        }
        if (pending != null) {
            try out.appendSlice(allocator, suffix);
            try out.append(allocator, '\n');
            pending = null;
        }
        try out.appendSlice(allocator, line);
        if (lines.peek() != null) try out.append(allocator, '\n');
    }
    if (pending != null) {
        try out.appendSlice(allocator, suffix);
        try out.append(allocator, '\n');
    }
    return out.toOwnedSlice(allocator);
}

test "consecutive static runs merge into one add call" {
    const a = std.testing.allocator;
    const merged = try mergeStaticRuns(a, "p.add(\"<div\");\np.node(node);\np.add(\" class=\\\"a\\\"\");\np.add(\">\");\nelement_2(p, view, space);\np.add(\"</div>\");\n");
    defer a.free(merged);
    try std.testing.expectEqualStrings("p.add(\"<div\");\np.node(node);\np.add(\" class=\\\"a\\\">\");\nelement_2(p, view, space);\np.add(\"</div>\");\n", merged);
}

const Compiler = struct {
    a: Allocator,
    input: Input,
    document: composition.Document,
    code: Code,
    nodes: std.ArrayList(Node) = .empty,
    roots: std.ArrayList(usize) = .empty,
    entries: usize = 0,

    fn reject(c: *Compiler, at: usize, message: []const u8) Error {
        c.input.diagnostic.* = c.document.location(at).diagnostic(message);
        return error.InvalidTemplate;
    }
    fn name(c: *const Compiler, idx: usize) []const u8 {
        return c.nodes.items[idx].tag.name.slice(c.input.source);
    }
    fn attr(c: *const Compiler, input: struct { idx: usize, name: []const u8 }) ?Attr {
        for (c.nodes.items[input.idx].attrs) |a| {
            if (std.mem.eql(u8, a.name.slice(c.input.source), input.name)) return a;
        }
        return null;
    }
    fn value(c: *Compiler, a: Attr) Error![]const u8 {
        const v = a.value orelse return c.reject(a.name.start, "directive requires a quoted value");
        if (v.quote == .none) return c.reject(v.span.start, "bindings must use quoted values");
        return v.span.slice(c.input.source);
    }

    fn parse(c: *Compiler) Error!void {
        var tokenizer = html.Tokenizer{ .language = .html };
        var stack: std.ArrayList(usize) = .empty;
        var attrs: std.ArrayList(Attr) = .empty;
        while (tokenizer.next(c.input.source)) |token| switch (token) {
            .parse_error => |e| return c.reject(e.span.start, @tagName(e.tag)),
            .doctype => |d| return c.reject(d.span.start, "templates are HTML fragments; put the doctype in the host page"),
            .tag => |tag| {
                // The attribute mode emits names instead of complete tags for
                // some token states. Keep structure and attribute scans separate.
                var attributes = html.Tokenizer{ .language = .html, .return_attrs = true, .idx = tag.span.start };
                while (attributes.next(c.input.source[0..tag.span.end])) |part| switch (part) {
                    .attr => |a| {
                        if (attrs.items.len == 64) return c.reject(a.name.start, "element exceeds 64 attributes");
                        try attrs.append(c.a, a);
                    },
                    .parse_error => |e| return c.reject(e.span.start, @tagName(e.tag)),
                    else => {},
                };
                const tag_name = tag.name.slice(c.input.source);
                switch (tag.kind) {
                    .end, .end_self => {
                        if (tag.kind == .end_self or attrs.items.len > 0) return c.reject(tag.span.start, "invalid closing tag");
                        if (stack.items.len == 0) return c.reject(tag.span.start, "closing tag has no opener");
                        const idx = stack.items[stack.items.len - 1];
                        if (!std.mem.eql(u8, tag_name, c.name(idx))) return c.reject(tag.span.start, "closing tag does not match its opener");
                        c.nodes.items[idx].close_start = tag.span.start;
                        c.nodes.items[idx].end = tag.span.end;
                        stack.items.len -= 1;
                    },
                    .start, .start_self => {
                        if (!oneOf(tag_name, "main header footer section article aside nav dialog blockquote div p span h1 h2 h3 h4 h5 h6 a strong em small time b i sup sub code pre br hr form fieldset legend label input textarea button output meter progress ul ol li dl dt dd img video iframe details summary table caption colgroup col thead tbody tfoot tr th td select optgroup option svg g defs marker symbol path circle ellipse rect line polyline polygon use title desc text tspan clipPath linearGradient radialGradient stop filter feGaussianBlur feOffset feColorMatrix feBlend feComposite feMorphology feComponentTransfer feFuncR feFuncG feFuncB feFuncA")) {
                            return c.reject(tag.name.start, "unsupported element; use the documented HTML fragment subset");
                        }
                        if (tag.kind == .start_self and !tag.isVoid(c.input.source, .html) and !isSvg(tag_name)) return c.reject(tag.span.start, "non-void HTML elements require an explicit closing tag");
                        const parent_name = if (stack.items.len > 0) c.name(stack.items[stack.items.len - 1]) else if (c.input.fragment_context == .flow) "" else @tagName(c.input.fragment_context);
                        for (stack.items) |parent| {
                            const ancestor = c.name(parent);
                            if (!isSvg(parent_name) and oneOf(ancestor, "p h1 h2 h3 h4 h5 h6 meter progress") and !isPhrasing(tag_name)) return c.reject(tag.name.start, "block content would implicitly close a phrasing-only ancestor");
                            if (oneOf(tag_name, "a button form meter progress") and std.mem.eql(u8, tag_name, ancestor)) return c.reject(tag.name.start, "nested interactive element would be repaired by the browser");
                            if (std.mem.eql(u8, ancestor, "button") and oneOf(tag_name, "a input textarea button select")) return c.reject(tag.name.start, "interactive content is not allowed inside a button");
                        }
                        const grouped = std.mem.eql(u8, parent_name, "div") and ((stack.items.len >= 2 and std.mem.eql(u8, c.name(stack.items[stack.items.len - 2]), "dl")) or (stack.items.len == 1 and c.input.fragment_context == .dl));
                        if (grouped and !oneOf(tag_name, "dt dd")) return c.reject(tag.name.start, "description list groups require terms and descriptions");
                        if (oneOf(tag_name, "dt dd")) {
                            if (!std.mem.eql(u8, parent_name, "dl") and !grouped) return c.reject(tag.name.start, "description term/value requires a dl or its direct div group");
                        }
                        if (structureError(.{ .parent = parent_name, .child = tag_name })) |message| return c.reject(tag.name.start, message);
                        if (oneOf(parent_name, "ul ol") and !std.mem.eql(u8, tag_name, "li")) return c.reject(tag.name.start, "list containers require direct li children");
                        if (std.mem.eql(u8, tag_name, "li") and !oneOf(parent_name, "ul ol")) return c.reject(tag.name.start, "li requires a ul or ol parent");
                        if (stack.items.len == 64 or c.nodes.items.len == 4096) return c.reject(tag.span.start, "template exceeds depth 64 or 4096 elements");
                        const idx = c.nodes.items.len;
                        try c.nodes.append(c.a, .{
                            .tag = tag,
                            .attrs = try c.a.dupe(Attr, attrs.items),
                            .close_start = tag.span.end,
                            .end = tag.span.end,
                            .slot = @intCast(idx + 1),
                        });
                        if (stack.items.len > 0) try c.nodes.items[stack.items[stack.items.len - 1]].children.append(c.a, idx) else try c.roots.append(c.a, idx);
                        if (!tag.isVoid(c.input.source, .html) and tag.kind != .start_self) try stack.append(c.a, idx);
                        if (std.mem.eql(u8, tag_name, "textarea")) tokenizer.gotoRcData("textarea");
                    },
                }
                attrs.clearRetainingCapacity();
            },
            .text => |span| {
                const parent = if (stack.items.len > 0) c.name(stack.items[stack.items.len - 1]) else @tagName(c.input.fragment_context);
                if (oneOf(parent, "ul ol thead tbody tfoot tr select optgroup") and std.mem.trim(u8, span.slice(c.input.source), " \t\r\n").len != 0)
                    return c.reject(span.start, "structural containers require elements, not bare text");
            },
            else => {},
        };
        if (stack.items.len > 0) return c.reject(c.nodes.items[stack.items[stack.items.len - 1]].tag.span.start, "unclosed element");
        if (c.roots.items.len == 0) return c.reject(0, "template must contain an element");
    }

    fn meterBounds(c: *Compiler, idx: usize) Error!struct { min: u32, max: u32 } {
        const min_attr = c.attr(.{ .idx = idx, .name = "min" }) orelse return c.reject(c.nodes.items[idx].tag.span.start, "meter requires explicit min and max bounds");
        const max_attr = c.attr(.{ .idx = idx, .name = "max" }) orelse return c.reject(c.nodes.items[idx].tag.span.start, "meter requires explicit min and max bounds");
        const min = std.fmt.parseInt(u32, try c.value(min_attr), 10) catch return c.reject(min_attr.name.start, "meter bounds must be static nonnegative integers");
        const max = std.fmt.parseInt(u32, try c.value(max_attr), 10) catch return c.reject(max_attr.name.start, "meter bounds must be static nonnegative integers");
        if (min >= max) return c.reject(max_attr.name.start, "meter maximum must exceed minimum");
        return .{ .min = min, .max = max };
    }

    fn progressMaximum(c: *Compiler, idx: usize) Error!u32 {
        const a = c.attr(.{ .idx = idx, .name = "max" }) orelse return c.reject(c.nodes.items[idx].tag.span.start, "progress requires an explicit maximum");
        const max = std.fmt.parseInt(u32, try c.value(a), 10) catch return c.reject(a.name.start, "progress maximum must be a static positive integer");
        if (max == 0) return c.reject(a.name.start, "progress maximum must be positive");
        return max;
    }

    fn binding(c: *Compiler, input: struct { attr: Attr, loop_depth: u32 }) Error!void {
        const v = try c.value(input.attr);
        if (v.len < 2 or v[0] != '$' or !validPath(v[1..])) return c.reject(input.attr.name.start, "expected $field.path; expressions belong in the Zig view");
        if ((std.mem.eql(u8, v, "$item") or std.mem.startsWith(u8, v, "$item.")) and input.loop_depth == 0) return c.reject(input.attr.name.start, "$item is only available inside a loop");
        if ((std.mem.eql(u8, v, "$outer") or std.mem.startsWith(u8, v, "$outer.")) and input.loop_depth < 2) return c.reject(input.attr.name.start, "$outer is only available inside a nested loop");
    }

    const ExitTransition = struct { name: []const u8, timeout: ?u32 };
    fn exitTransition(c: *Compiler, a: Attr) Error!ExitTransition {
        const raw = try c.value(a);
        const trimmed = std.mem.trim(u8, raw, " \t\r\n");
        if (trimmed.len == 0) return c.reject(a.name.start, ":exit-transition requires a transition name or configuration");
        if (trimmed[0] == '{') {
            if (trimmed[trimmed.len - 1] != '}') return c.reject(a.name.start, "unclosed :exit-transition configuration");
            var transition_name: ?[]const u8 = null;
            var timeout: ?u32 = null;
            var it = std.mem.tokenizeAny(u8, trimmed[1 .. trimmed.len - 1], ",");
            while (it.next()) |part| {
                const entry = std.mem.trim(u8, part, " \t\r\n");
                if (entry.len == 0) continue;
                const colon = std.mem.indexOfScalar(u8, entry, ':') orelse return c.reject(a.name.start, "malformed :exit-transition configuration");
                const key = std.mem.trim(u8, entry[0..colon], " \t\r\n'\"");
                const val = std.mem.trim(u8, entry[colon + 1 ..], " \t\r\n'\"");
                if (std.mem.eql(u8, key, "name")) {
                    if (!validTransitionName(val)) return c.reject(a.name.start, "invalid transition name in :exit-transition");
                    transition_name = val;
                } else if (std.mem.eql(u8, key, "timeout")) {
                    timeout = std.fmt.parseInt(u32, val, 10) catch return c.reject(a.name.start, "invalid timeout in :exit-transition");
                } else {
                    return c.reject(a.name.start, "unknown property in :exit-transition configuration");
                }
            }
            if (transition_name == null) return c.reject(a.name.start, ":exit-transition configuration requires a name");
            return .{ .name = transition_name.?, .timeout = timeout };
        } else {
            var it = std.mem.tokenizeScalar(u8, trimmed, ' ');
            const transition_name = it.next() orelse return c.reject(a.name.start, ":exit-transition requires a transition name");
            if (!validTransitionName(transition_name)) return c.reject(a.name.start, "invalid transition name in :exit-transition");
            const timeout = if (it.next()) |t| std.fmt.parseInt(u32, t, 10) catch return c.reject(a.name.start, "invalid timeout in :exit-transition") else null;
            if (it.next() != null) return c.reject(a.name.start, "unexpected extra argument in :exit-transition");
            return .{ .name = transition_name, .timeout = timeout };
        }
    }

    const WindowConfig = struct { item_height: u32, overscan: u32 = 3 };
    fn windowConfig(c: *Compiler, a: Attr) Error!WindowConfig {
        const raw = try c.value(a);
        const trimmed = std.mem.trim(u8, raw, " \t\r\n");
        if (trimmed.len == 0) return c.reject(a.name.start, ":window requires an item height or configuration");
        if (trimmed[0] == '{') {
            if (trimmed[trimmed.len - 1] != '}') return c.reject(a.name.start, "unclosed :window configuration");
            var item_height: ?u32 = null;
            var overscan: u32 = 3;
            var it = std.mem.tokenizeAny(u8, trimmed[1 .. trimmed.len - 1], ",");
            while (it.next()) |part| {
                const entry = std.mem.trim(u8, part, " \t\r\n");
                if (entry.len == 0) continue;
                const colon = std.mem.indexOfScalar(u8, entry, ':') orelse return c.reject(a.name.start, "malformed :window configuration");
                const key = std.mem.trim(u8, entry[0..colon], " \t\r\n'\"");
                const val = std.mem.trim(u8, entry[colon + 1 ..], " \t\r\n'\"");
                if (std.mem.eql(u8, key, "itemHeight") or std.mem.eql(u8, key, "item_height")) {
                    item_height = std.fmt.parseInt(u32, val, 10) catch return c.reject(a.name.start, "invalid itemHeight in :window");
                } else if (std.mem.eql(u8, key, "overscan")) {
                    overscan = std.fmt.parseInt(u32, val, 10) catch return c.reject(a.name.start, "invalid overscan in :window");
                } else {
                    return c.reject(a.name.start, "unknown property in :window configuration");
                }
            }
            if (item_height == null or item_height.? == 0) return c.reject(a.name.start, ":window requires a positive itemHeight");
            return .{ .item_height = item_height.?, .overscan = overscan };
        } else {
            const item_height = std.fmt.parseInt(u32, trimmed, 10) catch return c.reject(a.name.start, "invalid itemHeight in :window");
            if (item_height == 0) return c.reject(a.name.start, ":window requires a positive itemHeight");
            return .{ .item_height = item_height, .overscan = 3 };
        }
    }

    fn validate(c: *Compiler, input: struct { idx: usize, loop_depth: u32 = 0, in_condition: bool = false, factor: usize = 1 }) Error!void {
        const node = &c.nodes.items[input.idx];
        node.loop_depth = input.loop_depth;
        node.factor = input.factor;
        const tag_name = c.name(input.idx);
        const is_void = node.tag.isVoid(c.input.source, .html);
        if (std.mem.eql(u8, tag_name, "iframe")) {
            _ = c.attr(.{ .idx = input.idx, .name = "title" }) orelse return c.reject(node.tag.span.start, "iframe requires an accessible title");
            const sandbox = c.attr(.{ .idx = input.idx, .name = "sandbox" }) orelse return c.reject(node.tag.span.start, "iframe requires a static sandbox policy");
            if (std.mem.startsWith(u8, try c.value(sandbox), "$")) return c.reject(sandbox.name.start, "iframe sandbox policy must be static");
            if (node.children.items.len != 0 or std.mem.trim(u8, c.input.source[node.tag.span.end..node.close_start], " \t\r\n").len != 0) return c.reject(node.tag.span.start, "iframe document content is owned externally");
            inline for (.{ "srcdoc", ":text", ":slot" }) |attribute| {
                if (c.attr(.{ .idx = input.idx, .name = attribute }) != null) return c.reject(node.tag.span.start, "iframe document content is owned externally");
            }
        }

        var has_text = false;
        var has_value = false;
        var has_values = false;
        var has_if = false;
        var has_visible = false;
        var has_observe_size = false;
        var has_loop = false;
        for (node.attrs, 0..) |a, i| {
            const n = a.name.slice(c.input.source);
            for (node.attrs[0..i]) |before| {
                if (std.ascii.eqlIgnoreCase(n, before.name.slice(c.input.source))) return c.reject(a.name.start, "duplicate attribute");
            }
            if (std.mem.eql(u8, n, ":ref")) {
                const ref = try c.value(a);
                if (!validPath(ref)) return c.reject(a.name.start, ":ref requires a simple name");
                for (c.nodes.items[0..input.idx], 0..) |_, previous| {
                    if (c.attr(.{ .idx = previous, .name = ":ref" })) |other| {
                        if (std.mem.eql(u8, ref, try c.value(other))) return c.reject(a.name.start, "duplicate :ref");
                    }
                }
                continue;
            }
            if (std.mem.eql(u8, n, ":slot")) {
                if (input.loop_depth > 0 or input.in_condition)
                    return c.reject(a.name.start, ":slot is not supported inside loops or conditions");
                try c.binding(.{ .attr = a, .loop_depth = 0 });
                continue;
            }
            if (std.mem.eql(u8, n, ":limit")) {
                const limit = std.fmt.parseInt(usize, try c.value(a), 10) catch return c.reject(a.name.start, ":limit requires an integer from 1 to 1024");
                if (limit == 0 or limit > 1024) return c.reject(a.name.start, ":limit requires an integer from 1 to 1024");
                node.loop_limit = limit;
                continue;
            }
            if (std.mem.eql(u8, n, ":key")) {
                if (!validPath(try c.value(a))) return c.reject(a.name.start, ":key requires an item field path");
                continue;
            }
            if (oneOf(n, ":observe-size :container data-observe-size")) {
                if (has_observe_size) return c.reject(a.name.start, "duplicate size observation");
                has_observe_size = true;
                const spec = try c.value(a);
                if (n[0] == ':' or !std.mem.startsWith(u8, spec, "$")) {
                    _ = Breakpoints.parse(spec) catch return c.reject(a.name.start, "expected one or two distinct size breakpoints such as compact:400,expanded:800");
                }
                if (n[0] == ':') continue;
            }
            if (n.len > 0 and n[0] == ':') {
                // Reuse SuperHTML's directive recognition, but define GUI semantics here.
                if (syntax.directive(n)) |d| switch (d) {
                    .text => has_text = true,
                    .@"if" => has_if = true,
                    .loop => has_loop = true,
                    else => return c.reject(a.name.start, "this SuperHTML directive is not supported by GUI templates"),
                } else if (std.mem.eql(u8, n, ":value")) {
                    has_value = true;
                    if (!oneOf(tag_name, "input textarea select")) return c.reject(a.name.start, ":value requires input, textarea or select");
                } else if (std.mem.eql(u8, n, ":values")) {
                    has_values = true;
                    if (!oneOf(tag_name, "select input option")) return c.reject(a.name.start, ":values requires select, input or option");
                    if (std.mem.eql(u8, tag_name, "input")) {
                        const type_attr = c.attr(.{ .idx = input.idx, .name = "type" }) orelse return c.reject(a.name.start, ":values on input requires a checkbox");
                        if (!std.mem.eql(u8, try c.value(type_attr), "checkbox")) return c.reject(a.name.start, ":values on input requires a checkbox");
                        if (c.attr(.{ .idx = input.idx, .name = "value" }) == null and c.attr(.{ .idx = input.idx, .name = ":value" }) == null) return c.reject(a.name.start, "checkbox with :values requires an explicit value or :value");
                    }
                    if (std.mem.eql(u8, tag_name, "select")) {
                        if (c.attr(.{ .idx = input.idx, .name = "multiple" }) == null) return c.reject(a.name.start, ":values on select requires multiple");
                    }
                } else if (std.mem.eql(u8, n, ":visible")) {
                    has_visible = true;
                } else if (std.mem.eql(u8, n, ":checked")) {
                    const type_attr = c.attr(.{ .idx = input.idx, .name = "type" }) orelse return c.reject(a.name.start, ":checked requires a static checkbox or radio type");
                    if (!std.mem.eql(u8, tag_name, "input") or !oneOf(try c.value(type_attr), "checkbox radio")) return c.reject(a.name.start, ":checked requires a checkbox or radio");
                } else if (std.mem.eql(u8, n, ":input")) {
                    if (!oneOf(tag_name, "input textarea select")) return c.reject(a.name.start, ":input requires input, textarea or select");
                } else if (std.mem.eql(u8, n, ":invalid")) {
                    if (!oneOf(tag_name, "input textarea select")) return c.reject(a.name.start, ":invalid requires input, textarea or select");
                } else if (std.mem.eql(u8, n, ":error-id")) {
                    if (!oneOf(tag_name, "input textarea select")) return c.reject(a.name.start, ":error-id requires input, textarea or select");
                    const raw = try c.value(a);
                    const trimmed = std.mem.trim(u8, raw, " \t\r\n");
                    if (trimmed.len == 0 or !validId(trimmed)) return c.reject(a.name.start, "invalid element id in :error-id");
                    continue;
                } else if (std.mem.eql(u8, n, ":exit-transition")) {
                    _ = try c.exitTransition(a);
                    continue;
                } else if (std.mem.eql(u8, n, ":window")) {
                    _ = try c.windowConfig(a);
                    continue;
                } else if (std.mem.eql(u8, n, ":live")) {
                    const raw = try c.value(a);
                    const trimmed = std.mem.trim(u8, raw, " \t\r\n");
                    if (!oneOf(trimmed, "polite assertive off")) return c.reject(a.name.start, ":live requires 'polite', 'assertive' or 'off'");
                    continue;
                } else if (std.mem.eql(u8, n, ":hotkey")) {
                    const raw = try c.value(a);
                    const trimmed = std.mem.trim(u8, raw, " \t\r\n");
                    if (trimmed.len == 0) return c.reject(a.name.start, ":hotkey requires a key combination");
                    continue;
                } else if (std.mem.eql(u8, n, ":roving-tabindex")) {
                    const raw = try c.value(a);
                    const trimmed = std.mem.trim(u8, raw, " \t\r\n");
                    if (trimmed.len > 0 and !oneOf(trimmed, "horizontal vertical")) return c.reject(a.name.start, ":roving-tabindex requires 'horizontal' or 'vertical'");
                    continue;
                } else if (std.mem.eql(u8, n, ":trap-focus") or std.mem.eql(u8, n, ":dialog")) {
                    if (a.value) |v| {
                        if (v.quote == .none) return c.reject(v.span.start, "bindings must use quoted values");
                        const val = v.span.slice(c.input.source);
                        if (std.mem.startsWith(u8, val, "$")) {
                            try c.binding(.{ .attr = a, .loop_depth = input.loop_depth });
                            continue;
                        }
                    }
                    continue;
                } else if (std.mem.eql(u8, n, ":layout-id")) {
                    const raw = try c.value(a);
                    const trimmed = std.mem.trim(u8, raw, " \t\r\n");
                    if (trimmed.len == 0) return c.reject(a.name.start, ":layout-id requires an identifier");
                    continue;
                } else if (std.mem.eql(u8, n, ":hydrate")) {
                    const raw = try c.value(a);
                    const trimmed = std.mem.trim(u8, raw, " \t\r\n");
                    if (!std.mem.eql(u8, trimmed, "visible") and !std.mem.eql(u8, trimmed, "idle")) return c.reject(a.name.start, ":hydrate must be 'visible' or 'idle'");
                    continue;
                } else if (std.mem.eql(u8, n, ":optimistic")) {
                    const raw = try c.value(a);
                    const trimmed = std.mem.trim(u8, raw, " \t\r\n");
                    if (trimmed.len == 0) return c.reject(a.name.start, ":optimistic requires an action or spec");
                    continue;
                } else if (!oneOf(n, ":on-click :style-vars")) {
                    return c.reject(a.name.start, "unknown GUI directive");
                }
                try c.binding(.{ .attr = a, .loop_depth = input.loop_depth });
            } else {
                if (!(attributeName(n) or (isSvg(tag_name) and oneOf(n, "viewBox preserveAspectRatio clipPathUnits refX refY markerWidth markerHeight markerUnits filterUnits primitiveUnits stdDeviation tableValues"))) or std.mem.startsWith(u8, n, "on") or oneOf(n, "data-node-id data-event data-input-kind data-select-value data-select-values")) return c.reject(a.name.start, "reserved or unsupported attribute name");
                const raw_value = if (a.value != null) try c.value(a) else "";
                if (filters.isElement(tag_name) and a.value == null) return c.reject(a.name.start, "SVG filter attributes require a value");
                if (filters.isElement(tag_name) and !filters.attributeAllowed(tag_name, n)) return c.reject(a.name.start, "unsupported SVG filter attribute");
                if (!std.mem.startsWith(u8, raw_value, "$")) {
                    if (isSvg(tag_name) and std.mem.eql(u8, n, "filter") and !filters.localReference(raw_value)) return c.reject(a.name.start, "filter requires none or a local url(#identifier)");
                    if (filters.isElement(tag_name) and !filters.validValue(.{ .tag = tag_name, .name = n, .value = raw_value })) return c.reject(a.name.start, "invalid SVG filter parameter or mode");
                }
                if (a.value) |v| if (std.mem.startsWith(u8, v.span.slice(c.input.source), "$")) {
                    if (filters.isElement(tag_name) and !(oneOf(n, "id class role stdDeviation") or std.mem.startsWith(u8, n, "aria-") or std.mem.startsWith(u8, n, "data-"))) return c.reject(a.name.start, "filter parameters are static except scalar blur deviation");
                    if (!(dynamicAttribute(n) or (std.mem.eql(u8, tag_name, "feGaussianBlur") and std.mem.eql(u8, n, "stdDeviation")) or (isSvg(tag_name) and oneOf(n, "viewBox d fill stroke stroke-width x y x1 x2 y1 y2 cx cy r rx ry width height points transform marker-start marker-mid marker-end filter stroke-dasharray text-anchor dx dy")) or (oneOf(tag_name, "use a") and std.mem.eql(u8, n, "href")) or (oneOf(tag_name, "img iframe") and std.mem.eql(u8, n, "src")) or (oneOf(tag_name, "option meter progress") and std.mem.eql(u8, n, "value")) or (std.mem.eql(u8, tag_name, "progress") and std.mem.eql(u8, n, "max")) or (oneOf(tag_name, "input select textarea") and std.mem.eql(u8, n, "required")) or (std.mem.eql(u8, tag_name, "input") and oneOf(n, "min max step type")) or (oneOf(tag_name, "input select textarea") and oneOf(n, "name autocomplete")) or (oneOf(tag_name, "td th") and oneOf(n, "colspan rowspan")) or (std.mem.eql(u8, tag_name, "form") and std.mem.eql(u8, n, "action")))) return c.reject(a.name.start, "unsupported dynamic attribute; use a property directive for form state");
                    try c.binding(.{ .attr = a, .loop_depth = input.loop_depth });
                };
            }
        }
        if (std.mem.eql(u8, tag_name, "meter")) {
            const bounds = try c.meterBounds(input.idx);
            const a = c.attr(.{ .idx = input.idx, .name = "value" }) orelse return c.reject(node.tag.span.start, "meter requires an explicit value");
            const level_source = try c.value(a);
            if (!std.mem.startsWith(u8, level_source, "$")) {
                const level = std.fmt.parseInt(u32, level_source, 10) catch return c.reject(a.name.start, "meter value must be a bounded nonnegative integer");
                if (level < bounds.min or level > bounds.max) return c.reject(a.name.start, "meter value exceeds its declared range");
            }
        }
        if (std.mem.eql(u8, tag_name, "progress")) {
            const maximum = c.attr(.{ .idx = input.idx, .name = "max" }) orelse return c.reject(node.tag.span.start, "progress requires an explicit maximum");
            const dynamic = std.mem.startsWith(u8, try c.value(maximum), "$");
            const max: f64 = if (dynamic) std.math.inf(f64) else @floatFromInt(try c.progressMaximum(input.idx));
            if (c.attr(.{ .idx = input.idx, .name = "min" }) != null) return c.reject(node.tag.span.start, "progress has a fixed zero minimum");
            const a = c.attr(.{ .idx = input.idx, .name = "value" }) orelse return c.reject(node.tag.span.start, "determinate progress requires an explicit value");
            const source = try c.value(a);
            if (!std.mem.startsWith(u8, source, "$")) {
                const level = std.fmt.parseFloat(f64, source) catch return c.reject(a.name.start, "progress value must be finite and within range");
                if (!std.math.isFinite(level) or level < 0 or level > max) return c.reject(a.name.start, "progress value exceeds its declared range");
            }
        }
        if (c.attr(.{ .idx = input.idx, .name = ":slot" })) |a| {
            if (!oneOf(tag_name, "div section aside nav dl dd ul ol li p span option thead tbody tfoot tr select optgroup") or has_text or ((has_value or has_values) and !std.mem.eql(u8, tag_name, "select")) or has_if or has_loop or
                std.mem.trim(u8, c.input.source[node.tag.span.end..node.close_start], " \t\r\n").len != 0)
                return c.reject(a.name.start, ":slot requires an empty flow, list, table-section or select container with no other child owner");
        }
        if (oneOf(tag_name, "ul ol dl table colgroup thead tbody tfoot tr select optgroup") or filters.isElement(tag_name)) {
            if (has_text) return c.reject(node.tag.span.start, "this container requires structural children, not text");
            var previous: usize = node.tag.span.end;
            for (node.children.items) |child| {
                if (std.mem.trim(u8, c.input.source[previous..c.nodes.items[child].tag.span.start], " \t\r\n").len != 0) return c.reject(previous, "only whitespace is allowed between structural children");
                previous = c.nodes.items[child].end;
            }
            if (std.mem.trim(u8, c.input.source[previous..node.close_start], " \t\r\n").len != 0) return c.reject(previous, "only whitespace is allowed between structural children");
        }
        if (std.mem.eql(u8, tag_name, "select")) {
            const is_multiple = c.attr(.{ .idx = input.idx, .name = "multiple" }) != null;
            if (is_multiple and has_value) return c.reject(node.tag.span.start, "multiple select requires :values, not :value");
            if (!is_multiple and has_values) return c.reject(node.tag.span.start, "single select requires :value, not :values");
            if (is_multiple and !has_values) return c.reject(node.tag.span.start, "multiple select requires :values binding");
        }
        if (c.attr(.{ .idx = input.idx, .name = "data-object-image" })) |marker| {
            if (!std.mem.eql(u8, tag_name, "img") or !std.mem.eql(u8, try c.value(marker), "true")) return c.reject(marker.name.start, "object images require an explicit true marker on img");
        }
        if (has_text and (is_void or has_value or has_values or has_if or has_loop or std.mem.eql(u8, tag_name, "textarea"))) return c.reject(node.tag.span.start, ":text conflicts with this element or its content owner");
        if ((has_text or (has_value and std.mem.eql(u8, tag_name, "textarea"))) and std.mem.trim(u8, c.input.source[node.tag.span.end..node.close_start], " \t\r\n").len > 0) return c.reject(node.tag.span.start, "text/value bindings require empty content");
        if ((has_if and (is_void or has_visible or has_value or has_values)) or (has_loop and (is_void or ((has_value or has_values) and !std.mem.eql(u8, tag_name, "select"))))) return c.reject(node.tag.span.start, "conflicting structural or visibility directives");
        if (c.attr(.{ .idx = input.idx, .name = ":style-vars" }) != null and c.attr(.{ .idx = input.idx, .name = "data-style-vars" }) != null) return c.reject(node.tag.span.start, ":style-vars conflicts with data-style-vars");
        if (c.attr(.{ .idx = input.idx, .name = ":invalid" }) != null and c.attr(.{ .idx = input.idx, .name = "aria-invalid" }) != null) return c.reject(node.tag.span.start, ":invalid conflicts with aria-invalid");
        if (c.attr(.{ .idx = input.idx, .name = ":error-id" }) != null) {
            if (c.attr(.{ .idx = input.idx, .name = ":invalid" }) == null) return c.reject(node.tag.span.start, ":error-id requires :invalid");
            if (c.attr(.{ .idx = input.idx, .name = "aria-describedby" }) != null) return c.reject(node.tag.span.start, ":error-id conflicts with aria-describedby");
        }
        if (has_value and c.attr(.{ .idx = input.idx, .name = "value" }) != null) return c.reject(node.tag.span.start, ":value conflicts with value");
        if (has_values and std.mem.eql(u8, tag_name, "select") and c.attr(.{ .idx = input.idx, .name = "value" }) != null) return c.reject(node.tag.span.start, ":values conflicts with value");
        if (has_values and c.attr(.{ .idx = input.idx, .name = ":checked" }) != null) return c.reject(node.tag.span.start, ":values conflicts with :checked");
        if (has_value) if (c.attr(.{ .idx = input.idx, .name = "type" })) |a| {
            if (a.value != null and std.mem.eql(u8, a.value.?.span.slice(c.input.source), "file")) return c.reject(a.name.start, "file input values cannot be controlled by a template");
        };
        if (c.attr(.{ .idx = input.idx, .name = ":checked" }) != null and c.attr(.{ .idx = input.idx, .name = "checked" }) != null) return c.reject(node.tag.span.start, ":checked conflicts with checked");
        if ((has_visible or has_if) and c.attr(.{ .idx = input.idx, .name = "hidden" }) != null) return c.reject(node.tag.span.start, "visibility binding conflicts with hidden");
        if (c.attr(.{ .idx = input.idx, .name = ":input" }) != null) {
            if (c.attr(.{ .idx = input.idx, .name = "type" })) |a| {
                if (a.value != null and oneOf(a.value.?.span.slice(c.input.source), "checkbox radio")) {
                    if (c.attr(.{ .idx = input.idx, .name = "data-value-format" })) |format| {
                        if (!std.mem.eql(u8, try c.value(a), "radio") or !std.mem.eql(u8, try c.value(format), "value"))
                            return c.reject(format.name.start, "radio input permits only an explicit value format; checkbox format is generated automatically");
                    }
                }
            }
        }
        if (has_loop) {
            if (input.loop_depth >= 2) return c.reject(node.tag.span.start, "nested loops exceed supported depth");
            if (node.loop_limit == null or c.attr(.{ .idx = input.idx, .name = ":key" }) == null) return c.reject(node.tag.span.start, ":loop requires :key and :limit");
            if (node.children.items.len != 1) return c.reject(node.tag.span.start, "loop container requires exactly one child element");
            const child = c.nodes.items[node.children.items[0]];
            if (std.mem.trim(u8, c.input.source[node.tag.span.end..child.tag.span.start], " \t\r\n").len != 0 or std.mem.trim(u8, c.input.source[child.end..node.close_start], " \t\r\n").len != 0) return c.reject(node.tag.span.start, "loop container permits only whitespace around its child element");
        } else if (node.loop_limit != null or c.attr(.{ .idx = input.idx, .name = ":key" }) != null or c.attr(.{ .idx = input.idx, .name = ":window" }) != null) return c.reject(node.tag.span.start, ":key, :limit and :window require :loop");
        for (node.children.items) |child| try c.validate(.{ .idx = child, .loop_depth = if (has_loop) input.loop_depth + 1 else input.loop_depth, .in_condition = input.in_condition or has_if, .factor = input.factor * (node.loop_limit orelse 1) });
    }

    fn literal(c: *Compiler, value_: []const u8) Error!void {
        if (value_.len == 0) return;
        try c.code.add("p.add(");
        try c.code.string(value_);
        try c.code.add(");\n");
    }
    fn expression(c: *Compiler, a: Attr) Error!void {
        const v = (try c.value(a))[1..];
        const is_item = std.mem.eql(u8, v, "item") or std.mem.startsWith(u8, v, "item.");
        const is_outer = std.mem.eql(u8, v, "outer") or std.mem.startsWith(u8, v, "outer.");
        if (std.mem.eql(u8, v, "item")) {
            try c.code.add("item");
            return;
        }
        if (std.mem.eql(u8, v, "outer")) {
            try c.code.add("outer_item");
            return;
        }
        const target: []const u8 = if (is_item) "item" else if (is_outer) "outer_item" else "view";
        const path: []const u8 = if (is_item) v[5..] else if (is_outer) v[6..] else v;
        try c.code.print("binding.get({s}, ", .{target});
        try c.code.string(path);
        try c.code.add(", ");
        const location = c.document.location(a.name.start).diagnostic("");
        try c.code.string(try std.fmt.allocPrint(c.a, "{s}:{d}:{d}", .{ location.name, location.line, location.column }));
        try c.code.add(")");
    }
    fn id(c: *Compiler, input: struct { slot: u32, loop_depth: u32 }) Error!void {
        try c.code.add("(space.node(");
        if (input.loop_depth == 2) {
            try c.code.print("(binding.nestedKeyedId(.{{ .outer_key = outer_key, .inner_key = key, .slot = {d}, .stride = {d} }}) catch {{ p.html.failed = true; return; }})", .{ input.slot, c.nodes.items.len });
        } else if (input.loop_depth == 1) {
            try c.code.print("(binding.keyedId(.{{ .key = key, .slot = {d}, .stride = {d} }}) catch {{ p.html.failed = true; return; }})", .{ input.slot, c.nodes.items.len });
        } else {
            try c.code.print("{d}", .{input.slot});
        }
        try c.code.add(") catch { p.html.failed = true; return; })");
    }

    fn children(c: *Compiler, input: Emission) Error!void {
        const node = c.nodes.items[input.idx];
        if (c.attr(.{ .idx = input.idx, .name = ":slot" })) |a| {
            try c.code.add("binding.projectSlot(p, .{ .value = ");
            try c.expression(a);
            try c.code.print(", .node = space.node({d}) catch unreachable }});\n", .{node.slot});
        } else if (node.loop_limit) |limit| {
            const loop = c.attr(.{ .idx = input.idx, .name = ":loop" }).?;
            const key = c.attr(.{ .idx = input.idx, .name = ":key" }).?;
            const child = node.children.items[0];
            const is_nested = input.loop_depth == 1;
            c.entries += input.factor; // Order.
            try c.code.add("{\nconst items = ");
            try c.expression(loop);
            try c.code.print(";\nif (items.len > {d}) {{ p.html.failed = true; return; }}\nvar ids: [{d}]u32 = undefined;\n", .{ limit, limit });
            if (is_nested) {
                try c.code.add("for (items, 0..) |inner_item, i| {\nconst inner_key: u32 = (binding.asKey(binding.get(inner_item, ");
                try c.code.string(try c.value(key));
                try c.code.print(", \"loop key\")) catch {{ p.html.failed = true; return; }});\nids[i] = (space.node((binding.nestedKeyedId(.{{ .outer_key = key, .inner_key = inner_key, .slot = {d}, .stride = {d} }}) catch {{ p.html.failed = true; return; }})) catch {{ p.html.failed = true; return; }});\n", .{ c.nodes.items[child].slot, c.nodes.items.len });
                try c.code.add("for (ids[0..i]) |previous| if (previous == ids[i]) { p.html.failed = true; return; };\n}\n");
                try c.code.add("p.keyedList(.{ .owner = node, .nodes = ids[0..items.len] });\nfor (items, 0..) |inner_item, i| {\nconst inner_key: u32 = (binding.asKey(binding.get(inner_item, ");
                try c.code.string(try c.value(key));
                try c.code.add(", \"loop key\")) catch {{ p.html.failed = true; return; }});\nconst child = p.beginChild(.{ .owner = node, .node = ids[i] });\n");
                c.entries += limit * input.factor; // Parent identities.
                try c.code.print("element_{d}(p, view, space, inner_item, inner_key, item, key);\n", .{c.nodes.items[child].slot});
                try c.code.add("p.endChild(child);\n}\np.order(.{ .owner = node, .nodes = ids[0..items.len] });\n}\n");
            } else {
                try c.code.add("for (items, 0..) |item, i| {\nconst key: u32 = (binding.asKey(binding.get(item, ");
                try c.code.string(try c.value(key));
                try c.code.print(", \"loop key\")) catch {{ p.html.failed = true; return; }});\nids[i] = (space.node((binding.keyedId(.{{ .key = key, .slot = {d}, .stride = {d} }}) catch {{ p.html.failed = true; return; }})) catch {{ p.html.failed = true; return; }});\n", .{ c.nodes.items[child].slot, c.nodes.items.len });
                try c.code.add("for (ids[0..i]) |previous| if (previous == ids[i]) { p.html.failed = true; return; };\n}\n");
                try c.code.print("p.keyedList(.{{ .owner = space.node({d}) catch unreachable, .nodes = ids[0..items.len] }});\nfor (items, 0..) |item, i| {{\nconst key: u32 = (binding.asKey(binding.get(item, ", .{node.slot});
                try c.code.string(try c.value(key));
                try c.code.print(", \"loop key\")) catch {{{{ p.html.failed = true; return; }}}});\nconst child = p.beginChild(.{{ .owner = space.node({d}) catch unreachable, .node = ids[i] }});\n", .{node.slot});
                c.entries += limit * input.factor; // Parent identities.
                try c.code.print("element_{d}(p, view, space, item, key);\n", .{c.nodes.items[child].slot});
                try c.code.print("p.endChild(child);\n}}\np.order(.{{ .owner = space.node({d}) catch unreachable, .nodes = ids[0..items.len] }});\n}}\n", .{node.slot});
            }
        } else {
            var previous: usize = node.tag.span.end;
            for (node.children.items) |child| {
                try c.literal(c.input.source[previous..c.nodes.items[child].tag.span.start]);
                if (input.loop_depth == 2) {
                    try c.code.print("element_{d}(p, view, space, item, key, outer_item, outer_key);\n", .{c.nodes.items[child].slot});
                } else if (input.loop_depth == 1) {
                    try c.code.print("element_{d}(p, view, space, item, key);\n", .{c.nodes.items[child].slot});
                } else {
                    try c.code.print("element_{d}(p, view, space);\n", .{c.nodes.items[child].slot});
                }
                previous = c.nodes.items[child].end;
            }
            try c.literal(c.input.source[previous..node.close_start]);
        }
    }

    fn element(c: *Compiler, input: Emission) Error!void {
        const node = c.nodes.items[input.idx];
        const tag_name = c.name(input.idx);
        if (input.loop_depth == 2) {
            try c.code.print("fn element_{d}(p: anytype, view: anytype, space: binding.Namespace, item: anytype, key: u32, outer_item: anytype, outer_key: u32) void {{\n_ = &view;\n_ = &item;\n_ = &outer_item;\nconst node: u32 = ", .{node.slot});
        } else if (input.loop_depth == 1) {
            try c.code.print("fn element_{d}(p: anytype, view: anytype, space: binding.Namespace, item: anytype, key: u32) void {{\n_ = &view;\n_ = &item;\nconst node: u32 = ", .{node.slot});
        } else {
            try c.code.print("fn element_{d}(p: anytype, view: anytype, space: binding.Namespace) void {{\n_ = &view;\nconst node: u32 = ", .{node.slot});
        }
        try c.id(.{ .slot = node.slot, .loop_depth = input.loop_depth });
        try c.code.add(";\n");
        try c.literal(try std.fmt.allocPrint(c.a, "<{s}", .{tag_name}));
        try c.code.add("p.node(node);\n");
        const text_attr = c.attr(.{ .idx = input.idx, .name = ":text" });
        const value_attr = c.attr(.{ .idx = input.idx, .name = ":value" });
        const values_attr = c.attr(.{ .idx = input.idx, .name = ":values" });
        const if_attr = c.attr(.{ .idx = input.idx, .name = ":if" });
        const dynamic_max = if (std.mem.eql(u8, tag_name, "progress")) blk: {
            const maximum = c.attr(.{ .idx = input.idx, .name = "max" }).?;
            break :blk if (std.mem.startsWith(u8, try c.value(maximum), "$")) maximum else null;
        } else null;
        if (dynamic_max) |maximum| {
            c.entries += 2 * input.factor;
            try c.code.add("binding.progressRange(p, .{ .node = node, .max = ");
            try c.expression(maximum);
            try c.code.add(", .value = ");
            const level = c.attr(.{ .idx = input.idx, .name = "value" }).?;
            if (std.mem.startsWith(u8, try c.value(level), "$")) {
                try c.expression(level);
            } else {
                try c.code.print("@as(f64, {d})", .{std.fmt.parseFloat(f64, try c.value(level)) catch unreachable});
            }
            try c.code.add(" });\n");
        }
        for (node.attrs) |a| {
            const n = a.name.slice(c.input.source);
            if (dynamic_max != null and oneOf(n, "max value")) continue;
            if (std.mem.eql(u8, n, ":exit-transition")) {
                const t = try c.exitTransition(a);
                try c.literal(try std.fmt.allocPrint(c.a, " data-exit-transition=\"{s}\"", .{t.name}));
                if (t.timeout) |ms| {
                    try c.literal(try std.fmt.allocPrint(c.a, " data-exit-timeout=\"{d}\"", .{ms}));
                }
                continue;
            }
            if (std.mem.eql(u8, n, ":window")) {
                const w = try c.windowConfig(a);
                try c.literal(try std.fmt.allocPrint(c.a, " data-window-item-height=\"{d}\" data-window-overscan=\"{d}\"", .{ w.item_height, w.overscan }));
                continue;
            }
            if (std.mem.eql(u8, n, ":live")) {
                const raw = try c.value(a);
                const trimmed = std.mem.trim(u8, raw, " \t\r\n");
                try c.literal(try std.fmt.allocPrint(c.a, " aria-live=\"{s}\" aria-atomic=\"true\"", .{trimmed}));
                continue;
            }
            if (std.mem.eql(u8, n, ":hotkey")) {
                const raw = try c.value(a);
                const trimmed = std.mem.trim(u8, raw, " \t\r\n");
                try c.literal(try std.fmt.allocPrint(c.a, " data-hotkey=\"{s}\"", .{trimmed}));
                continue;
            }
            if (std.mem.eql(u8, n, ":roving-tabindex")) {
                const raw = try c.value(a);
                const trimmed = std.mem.trim(u8, raw, " \t\r\n");
                const orientation = if (trimmed.len > 0) trimmed else "horizontal";
                try c.literal(try std.fmt.allocPrint(c.a, " data-roving-tabindex=\"{s}\"", .{orientation}));
                continue;
            }
            if (std.mem.eql(u8, n, ":trap-focus") or std.mem.eql(u8, n, ":dialog")) {
                if (a.value) |v| {
                    const val = v.span.slice(c.input.source);
                    if (std.mem.startsWith(u8, val, "$")) {
                        c.entries += 2 * input.factor;
                        try c.code.add("binding.trapFocus(p, .{ .node = node, .value = ");
                        try c.expression(a);
                        try c.code.add(" });\n");
                        continue;
                    }
                }
                try c.literal(" data-trap-focus=\"true\" aria-modal=\"true\"");
                continue;
            }
            if (std.mem.eql(u8, n, ":observe-size") or std.mem.eql(u8, n, ":container")) {
                const raw = try c.value(a);
                const trimmed = std.mem.trim(u8, raw, " \t\r\n");
                try c.literal(try std.fmt.allocPrint(c.a, " data-observe-size=\"{s}\"", .{trimmed}));
                continue;
            }
            if (std.mem.eql(u8, n, ":layout-id")) {
                const raw = try c.value(a);
                const trimmed = std.mem.trim(u8, raw, " \t\r\n");
                try c.literal(try std.fmt.allocPrint(c.a, " data-layout-id=\"{s}\"", .{trimmed}));
                continue;
            }
            if (std.mem.eql(u8, n, ":hydrate")) {
                const raw = try c.value(a);
                const trimmed = std.mem.trim(u8, raw, " \t\r\n");
                try c.literal(try std.fmt.allocPrint(c.a, " data-hydrate=\"{s}\"", .{trimmed}));
                continue;
            }
            if (std.mem.eql(u8, n, ":optimistic")) {
                const raw = try c.value(a);
                const trimmed = std.mem.trim(u8, raw, " \t\r\n");
                try c.literal(try std.fmt.allocPrint(c.a, " data-optimistic=\"{s}\"", .{trimmed}));
                continue;
            }
            if (oneOf(n, ":ref :key :limit :loop :text :if :slot :value :values :error-id")) continue;
            if (std.mem.eql(u8, n, ":checked") or std.mem.eql(u8, n, ":visible")) {
                c.entries += input.factor;
                try c.code.print("p.{s}(.{{ .node = node, .value = ", .{n[1..]});
                try c.expression(a);
                try c.code.add(" });\n");
            } else if (std.mem.eql(u8, n, ":invalid")) {
                const error_id_attr = c.attr(.{ .idx = input.idx, .name = ":error-id" });
                if (error_id_attr) |eid| {
                    c.entries += 2 * input.factor;
                    const err_id = try c.value(eid);
                    try c.code.print("binding.invalidWithId(p, \"{s}\", .{{ .node = node, .value = ", .{err_id});
                    try c.expression(a);
                    try c.code.add(" });\n");
                } else {
                    c.entries += input.factor;
                    try c.code.add("binding.invalid(p, .{ .node = node, .value = ");
                    try c.expression(a);
                    try c.code.add(" });\n");
                }
            } else if (std.mem.eql(u8, n, ":style-vars")) {
                c.entries += input.factor;
                try c.code.add("binding.styleVariables(p, .{ .node = node, .value = ");
                try c.expression(a);
                try c.code.add(" });\n");
            } else if (std.mem.eql(u8, n, ":on-click") or std.mem.eql(u8, n, ":input")) {
                c.entries += input.factor;
                try c.code.print("binding.event(p, \"{s}\", .{{ .node = node, .value = ", .{if (std.mem.eql(u8, n, ":input")) "data-input-kind" else "data-event"});
                try c.expression(a);
                try c.code.add(" });\n");
            } else if (a.value != null and std.mem.startsWith(u8, a.value.?.span.slice(c.input.source), "$")) {
                c.entries += input.factor;
                if (std.mem.eql(u8, tag_name, "a") and std.mem.eql(u8, n, "href")) {
                    const external = if (c.attr(.{ .idx = input.idx, .name = "data-external-link" })) |marker| oneOf(try c.value(marker), "true http") else false;
                    try c.code.add(if (external) "binding.externalLinkHref(p, .{ .node = node, .value = " else "binding.linkHref(p, .{ .node = node, .value = ");
                    try c.expression(a);
                    if (external) {
                        const marker = c.attr(.{ .idx = input.idx, .name = "data-external-link" }).?;
                        if (std.mem.eql(u8, try c.value(marker), "http")) try c.code.add(", .allow_http = true");
                    }
                    try c.code.add(" });\n");
                } else if (std.mem.eql(u8, tag_name, "input") and std.mem.eql(u8, n, "type")) {
                    try c.code.add("binding.inputType(p, .{ .node = node, .value = ");
                    try c.expression(a);
                    try c.code.add(" });\n");
                } else if (std.mem.eql(u8, tag_name, "img") and std.mem.eql(u8, n, "src") and c.attr(.{ .idx = input.idx, .name = "data-object-image" }) != null) {
                    try c.code.add("binding.objectImageSource(p, .{ .node = node, .value = ");
                    try c.expression(a);
                    try c.code.add(" });\n");
                } else if (std.mem.eql(u8, tag_name, "iframe") and std.mem.eql(u8, n, "src")) {
                    try c.code.add("binding.frameSource(p, .{ .node = node, .value = ");
                    try c.expression(a);
                    try c.code.add(" });\n");
                } else if (std.mem.eql(u8, tag_name, "progress") and std.mem.eql(u8, n, "value")) {
                    const max = try c.progressMaximum(input.idx);
                    try c.code.print("binding.progressValue(p, .{{ .node = node, .max = {d}, .value = ", .{max});
                    try c.expression(a);
                    try c.code.add(" });\n");
                } else if (std.mem.eql(u8, tag_name, "meter") and std.mem.eql(u8, n, "value")) {
                    const bounds = try c.meterBounds(input.idx);
                    try c.code.print("binding.meterValue(p, .{{ .node = node, .min = {d}, .max = {d}, .value = ", .{ bounds.min, bounds.max });
                    try c.expression(a);
                    try c.code.add(" });\n");
                } else {
                    try c.code.add("binding.attribute(p, ");
                    try c.code.string(n);
                    try c.code.add(", .{ .node = node, .value = ");
                    try c.expression(a);
                    try c.code.add(" });\n");
                }
            } else try c.literal(try std.fmt.allocPrint(c.a, " {s}", .{a.span().slice(c.input.source)}));
        }
        // Native input types sanitize value writes. Apply all attributes before
        // the controlled value, regardless of their order in the template.
        if (value_attr != null and std.mem.eql(u8, tag_name, "input")) {
            c.entries += input.factor;
            try c.code.add("p.formValue(.{ .node = node, .text_value = ");
            try c.expression(value_attr.?);
            try c.code.add(" });\n");
        }
        if (values_attr != null and std.mem.eql(u8, tag_name, "input")) {
            c.entries += input.factor;
            try c.code.add("binding.checkedInValues(p, .{ .node = node, .value = ");
            if (c.attr(.{ .idx = input.idx, .name = ":value" })) |va| {
                try c.expression(va);
            } else if (c.attr(.{ .idx = input.idx, .name = "value" })) |val| {
                try c.code.string(try c.value(val));
            }
            try c.code.add(", .values = ");
            try c.expression(values_attr.?);
            try c.code.add(" });\n");
        }
        if (values_attr != null and std.mem.eql(u8, tag_name, "option")) {
            c.entries += input.factor;
            try c.code.add("binding.selectedInValues(p, .{ .node = node, .value = ");
            if (c.attr(.{ .idx = input.idx, .name = ":value" })) |va| {
                try c.expression(va);
            } else if (c.attr(.{ .idx = input.idx, .name = "value" })) |val| {
                try c.code.string(try c.value(val));
            }
            try c.code.add(", .values = ");
            try c.expression(values_attr.?);
            try c.code.add(" });\n");
        }
        if (values_attr != null and std.mem.eql(u8, tag_name, "select")) {
            c.entries += 2 * input.factor;
            try c.code.add("binding.selectedValues(p, .{ .node = node, .values = ");
            try c.expression(values_attr.?);
            try c.code.add(" });\n");
        }
        if (c.attr(.{ .idx = input.idx, .name = ":input" }) != null) {
            if (c.attr(.{ .idx = input.idx, .name = "type" })) |t| {
                if (oneOf(try c.value(t), "checkbox radio") and c.attr(.{ .idx = input.idx, .name = "data-value-format" }) == null) try c.literal(" data-value-format=\"checked\"");
            }
        }
        if (value_attr != null and std.mem.eql(u8, tag_name, "select")) {
            c.entries += input.factor;
            try c.code.add("binding.attribute(p, \"data-select-value\", .{ .node = node, .value = ");
            try c.expression(value_attr.?);
            try c.code.add(" });\n");
        }
        if (if_attr) |a| {
            c.entries += 2 * input.factor; // Visibility and structural membership.
            try c.code.add("const shown: bool = ");
            try c.expression(a);
            try c.code.add(";\np.visible(.{ .node = node, .value = shown });\n");
        }
        try c.literal(">");
        if (if_attr != null) {
            try c.code.add("const condition = p.beginList(.{ .node = node, .membership = if (shown) \"shown\" else \"empty\" });\nif (shown) {\n");
            try c.children(input);
            try c.code.add("}\np.endList(condition);\n");
        } else if (text_attr) |a| {
            c.entries += input.factor;
            try c.code.add("binding.text(p, .{ .node = node, .value = ");
            try c.expression(a);
            try c.code.add(" });\n");
        } else if (value_attr != null and std.mem.eql(u8, tag_name, "textarea")) {
            c.entries += input.factor;
            try c.code.add("p.textareaValue(.{ .node = node, .value = ");
            try c.expression(value_attr.?);
            try c.code.add(" });\n");
        } else try c.children(input);
        if (value_attr != null and std.mem.eql(u8, tag_name, "select")) {
            c.entries += input.factor;
            try c.code.add("p.selectedValue(.{ .node = node, .value = ");
            try c.expression(value_attr.?);
            try c.code.add(" });\n");
        }
        if (!node.tag.isVoid(c.input.source, .html)) try c.literal(try std.fmt.allocPrint(c.a, "</{s}>", .{tag_name}));
        try c.code.add("}\n");
    }
    fn generate(c: *Compiler) Error!void {
        try c.code.add("// Generated by zg-template. Edit the HTML template, not this file.\nconst binding = @import(\"zg_gui\").template;\npub const nodes = Scoped(.{}).nodes;\npub const project = Scoped(.{}).project;\npub const renderHtml = Scoped(.{}).renderHtml;\npub const renderHtmlWithNodes = Scoped(.{}).renderHtmlWithNodes;\npub const projectAt = Runtime.projectAt;\npub const snapshot_capacity = Runtime.snapshot_capacity;\npub const Refs = struct {\n");
        for (c.nodes.items, 0..) |node, idx| if (c.attr(.{ .idx = idx, .name = ":ref" })) |a| {
            if (node.loop_depth == 0) {
                try c.code.add("@");
                try c.code.string(try c.value(a));
                try c.code.add(": u32,\n");
            }
        };
        try c.code.add("};\npub fn nodesAt(space: binding.Namespace) error{NamespaceOverflow}!Refs {\n");
        try c.code.print("_ = try space.node({d});\nreturn .{{\n", .{@max(c.nodes.items.len, 1)});
        for (c.nodes.items, 0..) |node, idx| if (c.attr(.{ .idx = idx, .name = ":ref" })) |a| {
            if (node.loop_depth == 0) {
                try c.code.add(".@");
                try c.code.string(try c.value(a));
                try c.code.print(" = try space.node({d}),\n", .{node.slot});
            }
        };
        try c.code.add("};\n}\npub fn Scoped(comptime space: binding.Namespace) type {\ncomptime space.validate();\nreturn struct {\npub const nodes = struct {\n");
        for (c.nodes.items, 0..) |node, idx| if (c.attr(.{ .idx = idx, .name = ":ref" })) |a| {
            if (node.loop_depth == 0) {
                try c.code.add("pub const @");
                try c.code.string(try c.value(a));
                try c.code.print(": u32 = space.node({d}) catch @compileError(\"template ref exceeds namespace\");\n", .{node.slot});
            } else if (node.loop_depth == 1) {
                try c.code.add("pub fn @");
                try c.code.string(try c.value(a));
                try c.code.print("(key: u32) error{{InvalidKey, NamespaceOverflow}}!u32 {{\nreturn space.node(try binding.keyedId(.{{ .key = key, .slot = {d}, .stride = {d} }}));\n}}\n", .{ node.slot, c.nodes.items.len });
            } else if (node.loop_depth == 2) {
                try c.code.add("pub fn @");
                try c.code.string(try c.value(a));
                try c.code.print("(outer_key: u32, inner_key: u32) error{{InvalidKey, NamespaceOverflow}}!u32 {{\nreturn space.node(try binding.nestedKeyedId(.{{ .outer_key = outer_key, .inner_key = inner_key, .slot = {d}, .stride = {d} }}));\n}}\n", .{ node.slot, c.nodes.items.len });
            }
        };
        try c.code.add("};\npub const slots = struct {\n");
        for (c.nodes.items, 0..) |node, idx| if (c.attr(.{ .idx = idx, .name = ":ref" })) |a| {
            try c.code.add("pub const @");
            try c.code.string(try c.value(a));
            try c.code.print(": u32 = {d};\n", .{node.slot});
        };
        try c.code.add("};\npub fn keyed(key: u32, slot: u32) error{InvalidKey, NamespaceOverflow}!u32 {\n");
        try c.code.print("return space.node(try binding.keyedId(.{{ .key = key, .slot = slot, .stride = {d} }}));\n", .{c.nodes.items.len});
        try c.code.add("}\npub fn nestedKeyed(outer_key: u32, inner_key: u32, slot: u32) error{InvalidKey, NamespaceOverflow}!u32 {\n");
        try c.code.print("return space.node(try binding.nestedKeyedId(.{{ .outer_key = outer_key, .inner_key = inner_key, .slot = slot, .stride = {d} }}));\n", .{c.nodes.items.len});
        try c.code.add("}\npub const snapshot_capacity = Runtime.snapshot_capacity;\npub fn project(p: anytype, view: anytype) void { Runtime.projectAt(p, view, space); }\npub fn renderHtml(writer: anytype, view: anytype) void { var r = @import(\"zg_gui\").StaticRenderer{ .html = writer }; Runtime.projectAt(&r, view, space); }\npub fn renderHtmlWithNodes(writer: anytype, view: anytype) void { var r = @import(\"zg_gui\").StaticRenderer{ .html = writer, .emit_node_ids = true }; Runtime.projectAt(&r, view, space); }\n};\n}\nconst Runtime = struct {\npub fn projectAt(p: anytype, view: anytype, space: binding.Namespace) void {\n_ = &view;\n");
        try c.code.print("_ = space.node({d}) catch {{ p.html.failed = true; return; }};\n", .{@max(c.nodes.items.len, 1)});
        for (c.document.instances) |instance| {
            if (composition.isItem(instance.view) or composition.isOuter(instance.view)) continue;
            const location = instance.location.diagnostic("");
            const label = try std.fmt.allocPrint(c.a, "{s}:{d}:{d}", .{ location.name, location.line, location.column });
            try c.code.add("binding.componentInput(binding.get(view, ");
            try c.code.string(instance.view);
            try c.code.add(", ");
            try c.code.string(label);
            try c.code.add("), ");
            try c.code.string(label);
            try c.code.add(");\n");
        }
        var previous: usize = 0;
        for (c.roots.items) |root| {
            try c.literal(c.input.source[previous..c.nodes.items[root].tag.span.start]);
            try c.code.print("element_{d}(p, view, space);\n", .{c.nodes.items[root].slot});
            previous = c.nodes.items[root].end;
        }
        try c.literal(c.input.source[previous..]);
        try c.code.add("}\n");
        for (c.nodes.items, 0..) |node, idx| try c.element(.{ .idx = idx, .loop_depth = node.loop_depth, .factor = node.factor });
        try c.code.print("pub const snapshot_capacity: usize = {d};\n}};\n", .{@max(c.entries, 1)});
    }
};

fn oneOf(value: []const u8, choices: []const u8) bool {
    var it = std.mem.tokenizeScalar(u8, choices, ' ');
    while (it.next()) |choice| if (std.mem.eql(u8, value, choice)) return true;
    return false;
}
fn identifier(value: []const u8) bool {
    if (value.len == 0 or !(std.ascii.isAlphabetic(value[0]) or value[0] == '_')) return false;
    for (value) |c| if (!(std.ascii.isAlphanumeric(c) or c == '_')) return false;
    return true;
}
fn validPath(value: []const u8) bool {
    var it = std.mem.splitScalar(u8, value, '.');
    while (it.next()) |part| if (!identifier(part)) return false;
    return true;
}
fn attributeName(value: []const u8) bool {
    if (value.len == 0 or !std.ascii.isLower(value[0])) return false;
    for (value) |c| if (!(std.ascii.isLower(c) or std.ascii.isDigit(c) or c == '-')) return false;
    return true;
}
fn dynamicAttribute(name: []const u8) bool {
    return oneOf(name, "class lang dir disabled readonly autofocus inert role title placeholder alt id for datetime draggable tabindex aria-label style selected") or
        (std.mem.startsWith(u8, name, "aria-") and dashedName(name[5..])) or
        (std.mem.startsWith(u8, name, "data-") and dashedName(name[5..]) and !oneOf(name, "data-node-id data-event data-input-kind data-value-format data-text-format data-style-vars data-select-value data-select-values"));
}
fn dashedName(value: []const u8) bool {
    var it = std.mem.splitScalar(u8, value, '-');
    while (it.next()) |part| {
        if (part.len == 0) return false;
        for (part) |c| if (!std.ascii.isLower(c)) return false;
    }
    return true;
}
fn validTransitionName(name: []const u8) bool {
    if (name.len == 0) return false;
    for (name) |c| if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_')) return false;
    return true;
}
fn validId(value: []const u8) bool {
    if (value.len == 0) return false;
    for (value) |c| if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_')) return false;
    return true;
}
fn isPhrasing(name: []const u8) bool {
    return oneOf(name, "span a strong em small time b i sup sub code br label input textarea button output meter progress img video select svg");
}

test "compiler preserves literal whitespace and entities and emits leaf bindings" {
    var d = Diagnostic{};
    const source = "<p>Hello <span :ref=\"name\" :text=\"$name\"></span> &amp; goodbye.</p>";
    const code = try compile(std.testing.allocator, .{ .source = source, .name = "view.gui.html", .diagnostic = &d });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "Hello ") != null);
    try std.testing.expect(std.mem.indexOf(u8, code, " &amp; goodbye.") != null);
    try std.testing.expect(std.mem.indexOf(u8, code, "binding.text") != null);
    try std.testing.expect(std.mem.indexOf(u8, code, "snapshot_capacity: usize = 1") != null);
}

test "malformed structures unsupported directives and injected expressions fail at source locations" {
    for ([_][]const u8{
        "<p><div></div></p>",                       "<div><span></div>",                                                        "<div>",                                                                                                                                                                              "<div/>",
        "<p :text=\"$name + dangerous()\"></p>",    "<p :html=\"$markup\"></p>",                                                "<p :text=\"$item.name\"></p>",                                                                                                                                                       "<input :text=\"$name\">",
        "<p :text=\"$name\">content</p>",           "<div :visible=\"$show\" hidden></div>",                                    "<button data-event=\"2\">click</button>",                                                                                                                                            "<p CLASS=\"one\"></p>",
        "<div :loop=\"$rows\"><span></span></div>", "<div :loop=\"$rows\" :key=\"id\" :limit=\"2\"><span></span><b></b></div>", "<div :loop=\"$rows\" :key=\"id\" :limit=\"2\"><div :loop=\"$item.rows\" :key=\"id\" :limit=\"2\"><div :loop=\"$item.sub\" :key=\"id\" :limit=\"2\"><span></span></div></div></div>", "<p :ref=\"same\"></p><p :ref=\"same\"></p>",
        "<div :text=\"$outer.name\"></div>",
    }) |source| {
        var d = Diagnostic{};
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "bad.gui.html", .diagnostic = &d }));
        try std.testing.expect(d.message.len > 0);
        try std.testing.expect(d.offset < source.len);
    }
}

test "compiler emits nested keyed loops with outer context and derived capacity" {
    var d = Diagnostic{};
    const source =
        \\<ul :loop="$departments" :key="id" :limit="3">
        \\  <li>
        \\    <span :text="$item.name"></span>
        \\    <ol :loop="$item.members" :key="id" :limit="4">
        \\      <li><span :text="$item.role"></span> (<span :text="$outer.name"></span>)</li>
        \\    </ol>
        \\  </li>
        \\</ul>
    ;
    const code = try compile(std.testing.allocator, .{ .source = source, .name = "nested.gui.html", .diagnostic = &d });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "nestedKeyedId") != null);
    try std.testing.expect(std.mem.indexOf(u8, code, "outer_item") != null);
    try std.testing.expect(std.mem.indexOf(u8, code, "snapshot_capacity: usize = 46") != null);
}

fn allocationProbe(a: Allocator) !void {
    var d = Diagnostic{};
    const code = try compile(a, .{ .source = "<ul :loop=\"$rows\" :key=\"id\" :limit=\"4\"><li><span :text=\"$item.label\"></span></li></ul>", .name = "test", .diagnostic = &d });
    defer a.free(code);
}
test "compiler releases all allocations on failure" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, allocationProbe, .{});
}

fn isSvg(name: []const u8) bool {
    return oneOf(name, "svg g defs marker symbol path circle ellipse rect line polyline polygon use title desc text tspan clipPath linearGradient radialGradient stop filter feGaussianBlur feOffset feColorMatrix feBlend feComposite feMorphology feComponentTransfer feFuncR feFuncG feFuncB feFuncA");
}
fn structureError(input: struct { parent: []const u8, child: []const u8 }) ?[]const u8 {
    const p = input.parent;
    const n = input.child;
    if (std.mem.eql(u8, p, "dl") and !oneOf(n, "div dt dd")) return "description lists require terms, descriptions or div groups";
    if (filters.structureError(.{ .parent = p, .child = n })) |message| return message;
    if (isSvg(p)) {
        if (!isSvg(n)) return "invalid SVG child structure";
        if (std.mem.eql(u8, n, "marker") and !std.mem.eql(u8, p, "defs")) return "SVG markers require defs";
        if (filters.isElement(p)) {
            // Filter-specific parent/child admission was checked above.
        } else if (oneOf(p, "linearGradient radialGradient")) {
            if (!std.mem.eql(u8, n, "stop")) return "SVG gradients require stop children";
        } else if (oneOf(p, "text tspan")) {
            if (!std.mem.eql(u8, n, "tspan")) return "SVG text accepts only tspan children";
        } else if (oneOf(p, "title desc")) return "SVG metadata accepts text only" else if (std.mem.eql(u8, n, "stop") or std.mem.eql(u8, n, "tspan") or !oneOf(p, "svg g defs symbol clipPath marker")) return "invalid SVG child structure";
    } else if (isSvg(n) and !std.mem.eql(u8, n, "svg")) return "SVG elements require an SVG container";
    const valid = if (std.mem.eql(u8, p, "table")) oneOf(n, "caption colgroup thead tbody tfoot") else if (oneOf(p, "thead tbody tfoot")) std.mem.eql(u8, n, "tr") else if (std.mem.eql(u8, p, "tr")) oneOf(n, "th td") else if (std.mem.eql(u8, p, "colgroup")) std.mem.eql(u8, n, "col") else if (std.mem.eql(u8, p, "select")) oneOf(n, "option optgroup") else if (std.mem.eql(u8, p, "optgroup")) std.mem.eql(u8, n, "option") else !std.mem.eql(u8, p, "option");
    if (!valid) return "invalid table or select child structure; use explicit section elements";
    if (oneOf(n, "caption colgroup thead tbody tfoot") and !std.mem.eql(u8, p, "table")) return "table section requires a table parent";
    if (std.mem.eql(u8, n, "tr") and !oneOf(p, "thead tbody tfoot")) return "tr requires an explicit table section";
    if (oneOf(n, "th td") and !std.mem.eql(u8, p, "tr")) return "table cell requires a tr parent";
    if (std.mem.eql(u8, n, "col") and !std.mem.eql(u8, p, "colgroup")) return "col requires a colgroup parent";
    if (std.mem.eql(u8, n, "option") and !oneOf(p, "select optgroup")) return "option requires a select or optgroup parent";
    if (std.mem.eql(u8, n, "optgroup") and !std.mem.eql(u8, p, "select")) return "optgroup requires a select parent";
    return null;
}

test "table select and SVG structures are validated before browser repair" {
    for ([_][]const u8{
        "<table><tr><td>x</td></tr></table>",
        "<table>text<tbody></tbody></table>",
        "<tbody><div></div></tbody>",
        "<div><td>x</td></div>",
        "<select><div>x</div></select>",
        "<select :text=\"$label\"></select>",
        "<select multiple></select>",
        "<select><option><span>x</span></option></select>",
        "<svg><foreignObject></foreignObject></svg>",
        "<svg><path><circle /></path></svg>",
        "<div><path /></div>",
        "<div data-select-value=\"x\"></div>",
    }) |source| {
        var d = Diagnostic{};
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "bad-controls.gui.html", .diagnostic = &d }));
    }
    var d = Diagnostic{};
    const code = try compile(std.testing.allocator, .{ .source = "<section><h2><svg><path d=\"M0 0h1\" /></svg></h2><svg viewBox=\"0 0 24 24\"><path d=\"M0 0h1\" /></svg><table><tbody><tr><td>x</td></tr></tbody></table><select :value=\"$selected\" :input=\"$input\"><option value=\"a\">A</option></select></section>", .name = "controls.gui.html", .diagnostic = &d });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "p.selectedValue") != null);
}

const component_fixture = Component{ .name = "field", .file = .{ .name = "field.gui.html", .source = "<label><span :text=\"$label\"></span><input :ref=\"input\" :value=\"$value\"></label>" } };
const component_invocation = "<template :component=\"field\" :view=\"$first\" :ref=\"first\"></template>";

test "components scope views and references and derive combined capacity" {
    var d = Diagnostic{};
    const code = try compile(std.testing.allocator, .{ .source = component_invocation ++ "<template :component=\"field\" :view=\"$second\" :ref=\"second\"></template>", .name = "parent.gui.html", .components = &.{component_fixture}, .diagnostic = &d });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "first.input") != null);
    try std.testing.expect(std.mem.indexOf(u8, code, "second.value") != null);
    try std.testing.expect(std.mem.indexOf(u8, code, "snapshot_capacity: usize = 4") != null);
    try std.testing.expect(std.mem.indexOf(u8, code, "<template") == null);
    try std.testing.expect(std.mem.indexOf(u8, code, "field.gui.html:1:14") != null);
}

test "component composition rejects invalid boundaries names loops and recursion" {
    const recursive = Component{ .name = "recursive", .file = .{ .name = "recursive.gui.html", .source = "<template :component=\"recursive\" :view=\"$child\" :ref=\"child\"></template>" } };
    for ([_][]const u8{
        "<template :component=\"missing\" :view=\"$first\" :ref=\"first\"></template>",
        "<template :component=\"field\" :view=\"$first\"></template>",
        "<template :component=\"field\" :view=\"$first + bad()\" :ref=\"first\"></template>",
        "<template :component=\"field\" :view=\"$first\" :ref=\"first\">text</template>",
        "<template :component=\"field\" :view=\"$first\" :ref=\"first\"></template extra>",
        "<template :component=\"field\" :view=\"$item\" :ref=\"first\"></template>",
        "<template :component=\"field\" :view=\"$outer\" :ref=\"first\"></template>",
        component_invocation ++ component_invocation,
        "<button>" ++ component_invocation ++ "</button>",
        "<template :component=\"recursive\" :view=\"$first\" :ref=\"first\"></template>",
    }) |source| {
        var d = Diagnostic{};
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "parent.gui.html", .components = &.{ component_fixture, recursive }, .diagnostic = &d }));
        try std.testing.expect(d.message.len != 0 and d.name.len != 0);
    }
    var d = Diagnostic{};
    try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = component_invocation, .name = "parent.gui.html", .components = &.{ component_fixture, component_fixture }, .diagnostic = &d }));
    const broken = Component{ .name = "field", .file = .{ .name = "broken.gui.html", .source = "<div>\n<span :text=\"$bad + expression\"></span></div>" } };
    try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = component_invocation, .name = "parent.gui.html", .components = &.{broken}, .diagnostic = &d }));
    try std.testing.expectEqualStrings("broken.gui.html", d.name);
    try std.testing.expectEqual(@as(usize, 2), d.line);
    try std.testing.expectEqual(@as(usize, 7), d.column);
}

test "components inside keyed loops derive scaled capacity and keyed references" {
    var d = Diagnostic{};
    const loop_source = "<ul :loop=\"$rows\" :key=\"id\" :limit=\"5\"><li><template :component=\"field\" :view=\"$item\" :ref=\"row\"></template></li></ul>";
    const code = try compile(std.testing.allocator, .{ .source = loop_source, .name = "loop.gui.html", .components = &.{component_fixture}, .diagnostic = &d });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "pub fn @\"row.input\"(key: u32)") != null);
    try std.testing.expect(std.mem.indexOf(u8, code, "binding.get(item, \"label\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, code, "binding.get(item, \"value\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, code, "binding.get(view, \"item\"") == null);
    try std.testing.expect(std.mem.indexOf(u8, code, "snapshot_capacity: usize = 16") != null);
}

test "exit transition directives emit data-exit-transition attributes and validate configuration" {
    var d = Diagnostic{};
    const code = try compile(std.testing.allocator, .{ .source = "<li :exit-transition=\"fade-collapse 300\"><span :text=\"$label\"></span></li>", .name = "item.gui.html", .fragment_context = .ul, .diagnostic = &d });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "data-exit-transition=\\\"fade-collapse\\\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, code, "data-exit-timeout=\\\"300\\\"") != null);

    const obj_code = try compile(std.testing.allocator, .{ .source = "<li :exit-transition=\"{ name: 'fade-out', timeout: 450 }\"><span :text=\"$label\"></span></li>", .name = "obj.gui.html", .fragment_context = .ul, .diagnostic = &d });
    defer std.testing.allocator.free(obj_code);
    try std.testing.expect(std.mem.indexOf(u8, obj_code, "data-exit-transition=\\\"fade-out\\\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, obj_code, "data-exit-timeout=\\\"450\\\"") != null);

    for ([_][]const u8{
        "<li :exit-transition=\"\"><span :text=\"$label\"></span></li>",
        "<li :exit-transition=\"{ bad }\"><span :text=\"$label\"></span></li>",
        "<li :exit-transition=\"{ timeout: 300 }\"><span :text=\"$label\"></span></li>",
        "<li :exit-transition=\"fade bad_timeout 100\"><span :text=\"$label\"></span></li>",
    }) |source| {
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "bad.gui.html", .fragment_context = .ul, .diagnostic = &d }));
    }
}

test "window directives emit data-window attributes and validate configuration" {
    var d = Diagnostic{};
    const code = try compile(std.testing.allocator, .{ .source = "<ul :loop=\"$items\" :key=\"id\" :limit=\"10\" :window=\"40\"><li><span :text=\"$item.name\"></span></li></ul>", .name = "window.gui.html", .diagnostic = &d });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "data-window-item-height=\\\"40\\\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, code, "data-window-overscan=\\\"3\\\"") != null);

    const obj_code = try compile(std.testing.allocator, .{ .source = "<ul :loop=\"$items\" :key=\"id\" :limit=\"10\" :window=\"{ itemHeight: 48, overscan: 5 }\"><li><span :text=\"$item.name\"></span></li></ul>", .name = "window_obj.gui.html", .diagnostic = &d });
    defer std.testing.allocator.free(obj_code);
    try std.testing.expect(std.mem.indexOf(u8, obj_code, "data-window-item-height=\\\"48\\\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, obj_code, "data-window-overscan=\\\"5\\\"") != null);

    for ([_][]const u8{
        "<ul :window=\"40\"><li>Bad</li></ul>",
        "<ul :loop=\"$items\" :key=\"id\" :limit=\"10\" :window=\"\"><li>Bad</li></ul>",
        "<ul :loop=\"$items\" :key=\"id\" :limit=\"10\" :window=\"0\"><li>Bad</li></ul>",
        "<ul :loop=\"$items\" :key=\"id\" :limit=\"10\" :window=\"{ bad }\"><li>Bad</li></ul>",
        "<ul :loop=\"$items\" :key=\"id\" :limit=\"10\" :window=\"{ overscan: 5 }\"><li>Bad</li></ul>",
    }) |source| {
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "bad.gui.html", .diagnostic = &d }));
    }
}

test "validation directives emit aria-invalid and error-id bindings and validate configuration" {
    var d = Diagnostic{};
    const code = try compile(std.testing.allocator, .{
        .source = "<form><input id=\"email\" :input=\"$email\" :invalid=\"$errors.email\" :error-id=\"email-error\"><span id=\"email-error\" :text=\"$errors.email\" :visible=\"$errors.email\"></span></form>",
        .name = "form.gui.html",
        .diagnostic = &d,
    });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "binding.invalidWithId(p, \"email-error\", .{ .node = node, .value = binding.get(view, \"errors.email\"") != null);

    const solo_code = try compile(std.testing.allocator, .{
        .source = "<form><input id=\"email\" :input=\"$email\" :invalid=\"$errors.email\"></form>",
        .name = "solo.gui.html",
        .diagnostic = &d,
    });
    defer std.testing.allocator.free(solo_code);
    try std.testing.expect(std.mem.indexOf(u8, solo_code, "binding.invalid(p, .{ .node = node, .value = binding.get(view, \"errors.email\"") != null);

    for ([_][]const u8{
        "<div :invalid=\"$error\">Bad</div>",
        "<div :error-id=\"bad\">Bad</div>",
        "<input :error-id=\"bad\">",
        "<input :invalid=\"$error\" :error-id=\"\">",
        "<input :invalid=\"$error\" :error-id=\"bad id with spaces\">",
        "<input :invalid=\"$error\" aria-invalid=\"true\">",
        "<input :invalid=\"$error\" :error-id=\"err\" aria-describedby=\"err\">",
    }) |source| {
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "bad.gui.html", .diagnostic = &d }));
    }
}

test "live directives emit aria-live and aria-atomic attributes and validate levels" {
    var d = Diagnostic{};
    const code = try compile(std.testing.allocator, .{
        .source = "<div :live=\"polite\"><span :text=\"$msg\"></span></div>",
        .name = "live.gui.html",
        .diagnostic = &d,
    });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "aria-live=\\\"polite\\\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, code, "aria-atomic=\\\"true\\\"") != null);

    const assertive_code = try compile(std.testing.allocator, .{
        .source = "<div :live=\"assertive\"><span :text=\"$alert\"></span></div>",
        .name = "assertive.gui.html",
        .diagnostic = &d,
    });
    defer std.testing.allocator.free(assertive_code);
    try std.testing.expect(std.mem.indexOf(u8, assertive_code, "aria-live=\\\"assertive\\\"") != null);

    for ([_][]const u8{
        "<div :live=\"\">Bad</div>",
        "<div :live=\"loud\">Bad</div>",
        "<div :live=\"123\">Bad</div>",
    }) |source| {
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "bad_live.gui.html", .diagnostic = &d }));
    }
}

test "hotkey and roving-tabindex directives emit data attributes and validate options" {
    var d = Diagnostic{};
    const code = try compile(std.testing.allocator, .{
        .source = "<button type=\"button\" :hotkey=\"ctrl+k\">Search</button>",
        .name = "hotkey.gui.html",
        .diagnostic = &d,
    });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "data-hotkey=\\\"ctrl+k\\\"") != null);

    const roving_code = try compile(std.testing.allocator, .{
        .source = "<nav role=\"tablist\" :roving-tabindex=\"vertical\"><button role=\"tab\">Tab 1</button></nav>",
        .name = "roving.gui.html",
        .diagnostic = &d,
    });
    defer std.testing.allocator.free(roving_code);
    try std.testing.expect(std.mem.indexOf(u8, roving_code, "data-roving-tabindex=\\\"vertical\\\"") != null);

    for ([_][]const u8{
        "<button :hotkey=\"\">Bad</button>",
        "<nav :roving-tabindex=\"diagonal\"><button>Bad</button></nav>",
    }) |source| {
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "bad.gui.html", .diagnostic = &d }));
    }
}

test "dialog and trap-focus directives emit data-trap-focus and aria-modal attributes and bindings" {
    var d = Diagnostic{};
    const static_code = try compile(std.testing.allocator, .{
        .source = "<div role=\"dialog\" :trap-focus=\"true\"><button type=\"button\">Close</button></div>",
        .name = "static_trap.gui.html",
        .diagnostic = &d,
    });
    defer std.testing.allocator.free(static_code);
    try std.testing.expect(std.mem.indexOf(u8, static_code, "data-trap-focus=\\\"true\\\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, static_code, "aria-modal=\\\"true\\\"") != null);

    const dynamic_code = try compile(std.testing.allocator, .{
        .source = "<div role=\"dialog\" :trap-focus=\"$open\"><button type=\"button\">Close</button></div>",
        .name = "dynamic_trap.gui.html",
        .diagnostic = &d,
    });
    defer std.testing.allocator.free(dynamic_code);
    try std.testing.expect(std.mem.indexOf(u8, dynamic_code, "binding.trapFocus(p, .{ .node = node, .value = binding.get(view, \"open\"") != null);
}

test "observe-size and container directives emit data-observe-size attribute and validate parameters" {
    var d = Diagnostic{};
    const code = try compile(std.testing.allocator, .{
        .source = "<div :observe-size=\"compact:400,expanded:800\"><p>Responsive Card</p></div>",
        .name = "observe.gui.html",
        .diagnostic = &d,
    });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "data-observe-size=\\\"compact:400,expanded:800\\\"") != null);

    const alias = try compile(std.testing.allocator, .{
        .source = "<div :container=\" wide:900,small:400.5 \"></div>",
        .name = "container.gui.html",
        .diagnostic = &d,
    });
    defer std.testing.allocator.free(alias);
    try std.testing.expect(std.mem.indexOf(u8, alias, "data-observe-size=\\\"wide:900,small:400.5\\\"") != null);

    for ([_][]const u8{
        "<div :observe-size=\"\"></div>",
        "<div :observe-size=\"compact:400px\"></div>",
        "<div :container=\"small:100,large:100.0\"></div>",
        "<div :container='bad\"name:400'></div>",
        "<div data-observe-size=\"small:NaN\"></div>",
        "<div :container=\"small:400\" :observe-size=\"small:500\"></div>",
        "<div data-observe-size=\"small:400\" :container=\"small:500\"></div>",
    }) |source| {
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "bad_size.gui.html", .diagnostic = &d }));
    }
}

test "layout-id, hydrate, and optimistic directives emit attributes and validate options" {
    var d = Diagnostic{};
    const code = try compile(std.testing.allocator, .{
        .source = "<div :layout-id=\"card-1\" :hydrate=\"visible\"><button :optimistic=\"toggle-bookmark\">Save</button></div>",
        .name = "milestone9.gui.html",
        .diagnostic = &d,
    });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "data-layout-id=\\\"card-1\\\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, code, "data-hydrate=\\\"visible\\\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, code, "data-optimistic=\\\"toggle-bookmark\\\"") != null);

    try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{
        .source = "<div :layout-id=\"\">Bad</div>",
        .name = "bad_layout.gui.html",
        .diagnostic = &d,
    }));
    try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{
        .source = "<div :hydrate=\"invalid\">Bad</div>",
        .name = "bad_hydrate.gui.html",
        .diagnostic = &d,
    }));
    try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{
        .source = "<button :optimistic=\"\">Bad</button>",
        .name = "bad_optimistic.gui.html",
        .diagnostic = &d,
    }));
}

fn componentAllocationProbe(a: Allocator) !void {
    var d = Diagnostic{};
    const code = try compile(a, .{ .source = component_invocation, .name = "parent.gui.html", .components = &.{component_fixture}, .diagnostic = &d });
    defer a.free(code);
}
test "component expansion releases every allocation on failure" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, componentAllocationProbe, .{});
}

test "components enforce expansion and nesting bounds" {
    var d = Diagnostic{};
    const large = try std.testing.allocator.alloc(u8, max_source_bytes);
    defer std.testing.allocator.free(large);
    @memset(large, 'a');
    @memcpy(large[0..3], "<p>");
    @memcpy(large[large.len - 4 ..], "</p>");
    const oversized = Component{ .name = "field", .file = .{ .name = "large.gui.html", .source = large } };
    try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = "<div>" ++ component_invocation ++ "</div>", .name = "parent", .components = &.{oversized}, .diagnostic = &d }));
    try std.testing.expectEqualStrings("expanded template exceeds 256 KiB", d.message);
    const whitespace = "<template :component=\"field\" :view=\"$first\" :ref=\"first\"> \n </template>";
    const code = try compile(std.testing.allocator, .{ .source = whitespace, .name = "parent", .components = &.{component_fixture}, .diagnostic = &d });
    defer std.testing.allocator.free(code);
    // A component cannot balance an opener belonging to its caller.
    const broken = Component{ .name = "field", .file = .{ .name = "broken", .source = "</div><div>" } };
    try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = "<div>" ++ component_invocation ++ "</div>", .name = "parent", .components = &.{broken}, .diagnostic = &d }));
}

test "description lists validate term and value ownership" {
    for ([_][]const u8{ "<dt>Term</dt>", "<div><dd>Value</dd></div>", "<dl><p>wrong</p></dl>", "<dl><div><span>wrong</span></div></dl>", "<dl>text<dt>Term</dt></dl>", "<dl><div><div><dd>Value</dd></div></div></dl>" }) |source| {
        var d = Diagnostic{};
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "description.gui.html", .diagnostic = &d }));
    }
    var d = Diagnostic{};
    const code = try compile(std.testing.allocator, .{ .source = "<dl><dt>Term</dt><dd :text=\"$value\"></dd></dl><dl><div><dt>Term</dt><dd :text=\"$value\"></dd></div></dl>", .name = "description.gui.html", .diagnostic = &d });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "snapshot_capacity: usize = 2") != null);
}

test "typed projection slots reject competing owners and ambiguous placement" {
    var d = Diagnostic{};
    const code = try compile(std.testing.allocator, .{ .source = "<section :ref=\"body\" :slot=\"$children\"></section>", .name = "slots.gui.html", .diagnostic = &d });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "binding.projectSlot") != null);
    try std.testing.expect(std.mem.indexOf(u8, code, "pub fn nodesAt") != null);
    for ([_][]const u8{
        "<div :slot=\"literal\"></div>",
        "<div :slot=\"$children\">content</div>",
        "<div :slot=\"$children\"><p></p></div>",
        "<div :slot=\"$children\" :text=\"$text\"></div>",
        "<div :slot=\"$children\" :if=\"$shown\"></div>",
        "<div :if=\"$shown\"><div :slot=\"$children\"></div></div>",
        "<ul :loop=\"$rows\" :key=\"id\" :limit=\"2\"><div :slot=\"$children\"></div></ul>",
        "<button :slot=\"$children\"></button>",
        "<input :slot=\"$children\">",
    }) |source| {
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "bad-slot.gui.html", .diagnostic = &d }));
    }
}

test "list slots and explicit list fragments preserve structural validation" {
    var diagnostic = Diagnostic{};
    for ([_]FragmentContext{ .ul, .ol }) |context| {
        const code = try compile(std.testing.allocator, .{ .source = "<li :ref=\"row\"><span :text=\"$label\"></span></li>\n<li>two</li>", .name = "row", .diagnostic = &diagnostic, .fragment_context = context });
        std.testing.allocator.free(code);
        for ([_][]const u8{ "<div>wrong root</div>", "text<li>row</li>", "<li><li>nested</li></li>", "<li><div><li>orphan</li></div></li>" }) |source| {
            try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "row", .diagnostic = &diagnostic, .fragment_context = context }));
        }
    }
    for ([_][]const u8{ "<ul :slot=\"$rows\"></ul>", "<ol :visible=\"$visible\" :slot=\"$rows\"></ol>" }) |source| {
        const code = try compile(std.testing.allocator, .{ .source = source, .name = "list", .diagnostic = &diagnostic });
        std.testing.allocator.free(code);
    }
    for ([_][]const u8{ "<li>orphan</li>", "<ul :slot=\"$rows\"><li>conflict</li></ul>", "<ul :slot=\"$rows\" :text=\"$label\"></ul>", "<ul>bare</ul>", "<ul :text=\"$label\"></ul>" }) |source| {
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "list", .diagnostic = &diagnostic }));
    }
}

test "table section fragments and slots reject implicit repair" {
    var d = Diagnostic{};
    for ([_]FragmentContext{ .thead, .tbody, .tfoot }) |context| {
        const code = try compile(std.testing.allocator, .{ .source = "<tr><th :text=\"$label\"></th><td>value</td></tr>", .name = "row", .diagnostic = &d, .fragment_context = context });
        std.testing.allocator.free(code);
        for ([_][]const u8{ "<td>orphan</td>", "<div>wrong</div>", "bare<tr><td>x</td></tr>", "<tr>bare</tr>", "<tr><div>x</div></tr>", "<tbody></tbody>" }) |source| {
            try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "row", .diagnostic = &d, .fragment_context = context }));
        }
        var bytes: [160]u8 = undefined;
        const source = try std.fmt.bufPrint(&bytes, "<table><{s} :ref=\"rows\" :slot=\"$rows\"></{s}></table>", .{ @tagName(context), @tagName(context) });
        const table = try compile(std.testing.allocator, .{ .source = source, .name = "table", .diagnostic = &d });
        std.testing.allocator.free(table);
    }
    for ([_][]const u8{ "<tr><td>orphan</td></tr>", "<tbody :slot=\"$rows\"></tbody>", "<table><tbody :slot=\"$rows\"><tr><td>x</td></tr></tbody></table>", "<table><tbody :slot=\"$rows\" :text=\"$label\"></tbody></table>", "<table :slot=\"$rows\"></table>" }) |source| {
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "table", .diagnostic = &d }));
    }
}

test "select slots retain value ownership and reject competing children" {
    var d = Diagnostic{};
    for ([_][]const u8{ "<select :slot=\"$options\"></select>", "<select :value=\"$selected\" :input=\"$input\" :slot=\"$options\"></select>" }) |source| {
        const code = try compile(std.testing.allocator, .{ .source = source, .name = "select.gui.html", .diagnostic = &d });
        defer std.testing.allocator.free(code);
        try std.testing.expect(std.mem.indexOf(u8, code, "binding.projectSlot") != null);
    }
    for ([_][]const u8{ "<select :slot=\"$options\"><option>A</option></select>", "<select :slot=\"$options\">text</select>", "<select :slot=\"$options\" :text=\"$label\"></select>", "<select :slot=\"$options\" :if=\"$visible\"></select>", "<select multiple :slot=\"$options\"></select>", "<select :loop=\"$items\" :key=\"id\" :limit=\"2\" :slot=\"$options\"></select>" }) |source| {
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "invalid-select.gui.html", .diagnostic = &d }));
    }
}

test "semantic time supports phrasing and table cells without implicit repair" {
    var d = Diagnostic{};
    for ([_][]const u8{
        "<p><time datetime=\"2030-10-01\" :text=\"$label\"></time></p>",
        "<table><tbody><tr><td><time datetime=\"$instant\" data-text-format=\"instant-local\" :text=\"$label\"></time></td></tr></tbody></table>",
    }) |source| {
        const code = try compile(std.testing.allocator, .{ .source = source, .name = "time", .diagnostic = &d });
        std.testing.allocator.free(code);
    }
    for ([_][]const u8{
        "<table><time>wrong</time></table>",
        "<ul><time>wrong</time></ul>",
        "<select><time>wrong</time></select>",
        "<p><div><time>wrong</time></div></p>",
        "<time data-text-format=\"$format\"></time>",
    }) |source| {
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "time", .diagnostic = &d }));
    }
}

test "radio input value mode is explicit and checked remains the default" {
    var d = Diagnostic{};
    const code = try compile(std.testing.allocator, .{ .source = "<input type=\"radio\" value=\"one\" data-value-format=\"value\" :input=\"$input\">", .name = "radio", .diagnostic = &d });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "checked") == null);
    for ([_][]const u8{ "checkbox", "radio" }) |kind| {
        const source = try std.fmt.allocPrint(std.testing.allocator, "<input type=\"{s}\" :input=\"$input\">", .{kind});
        defer std.testing.allocator.free(source);
        const checked = try compile(std.testing.allocator, .{ .source = source, .name = "checked", .diagnostic = &d });
        defer std.testing.allocator.free(checked);
        try std.testing.expect(std.mem.indexOf(u8, checked, "checked") != null);
    }
    for ([_][]const u8{
        "<input type=\"checkbox\" data-value-format=\"value\" :input=\"$input\">",
        "<input type=\"radio\" data-value-format=\"checked\" :input=\"$input\">",
        "<input type=\"radio\" data-value-format=\"unknown\" :input=\"$input\">",
        "<input type=\"radio\" data-value-format=\"$mode\" :input=\"$input\">",
    }) |source| try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "invalid-radio", .diagnostic = &d }));
}

test "style variable directive reserves one leaf and rejects competing raw attributes" {
    var d = Diagnostic{};
    const code = try compile(std.testing.allocator, .{ .source = "<div :style-vars=\"$layout\"></div>", .name = "layout", .diagnostic = &d });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "binding.styleVariables") != null);
    try std.testing.expect(std.mem.indexOf(u8, code, "snapshot_capacity: usize = 1") != null);
    for ([_][]const u8{ "<div data-style-vars=\"$raw\"></div>", "<div :style-vars=\"$layout\" data-style-vars=\"--gap:1\"></div>" }) |source| {
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "layout", .diagnostic = &d }));
    }
}

test "dynamic image sources do not admit resource sources on other elements" {
    var d = Diagnostic{};
    const code = try compile(std.testing.allocator, .{ .source = "<img src=\"$source\" alt=\"Preview\">", .name = "image", .diagnostic = &d });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "snapshot_capacity: usize = 1") != null);
    for ([_][]const u8{ "<script src=\"$source\"></script>", "<div src=\"$source\"></div>" }) |source| {
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "image", .diagnostic = &d }));
    }
}

test "description value slots preserve list validation and single child ownership" {
    var diagnostic = Diagnostic{};
    const code = try compile(std.testing.allocator, .{ .source = "<dl><dt>Value</dt><dd :ref=\"value\" :slot=\"$children\"></dd></dl>", .name = "value.gui.html", .diagnostic = &diagnostic });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "binding.projectSlot") != null);
    for ([_][]const u8{
        "<dd :slot=\"$children\"></dd>",
        "<div><dd :slot=\"$children\"></dd></div>",
        "<dl><dt>Value</dt><dd :slot=\"$children\">content</dd></dl>",
        "<dl><dt>Value</dt><dd :slot=\"$children\" :text=\"$text\"></dd></dl>",
        "<dl><dt>Value</dt><dd :slot=\"$children\" :if=\"$shown\"></dd></dl>",
    }) |source| try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "invalid.gui.html", .diagnostic = &diagnostic }));
}

test "explicit select fragments preserve option and group parent requirements" {
    var diagnostic = Diagnostic{};
    for ([_]FragmentContext{ .select, .optgroup }) |context| {
        const code = try compile(std.testing.allocator, .{ .source = "<option value=\"$value\" disabled=\"$disabled\" :text=\"$label\"></option>", .name = "option.gui.html", .fragment_context = context, .diagnostic = &diagnostic });
        defer std.testing.allocator.free(code);
        try std.testing.expect(std.mem.indexOf(u8, code, "binding.attribute(p, \"value\"") != null);
        for ([_][]const u8{ "text", "<div></div>", "<select></select>" }) |source| {
            try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "invalid.gui.html", .fragment_context = context, .diagnostic = &diagnostic }));
        }
    }
    const group = try compile(std.testing.allocator, .{ .source = "<optgroup label=\"Choices\" :slot=\"$options\"></optgroup>", .name = "group.gui.html", .fragment_context = .select, .diagnostic = &diagnostic });
    defer std.testing.allocator.free(group);
    for ([_][]const u8{ "<optgroup label=\"Nested\"></optgroup>", "<optgroup :slot=\"$options\"><option>Competing</option></optgroup>" }) |source| {
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "invalid.gui.html", .fragment_context = .optgroup, .diagnostic = &diagnostic }));
    }
}

test "meters require explicit integer bounds and reject invalid values" {
    var diagnostic = Diagnostic{};
    const code = try compile(std.testing.allocator, .{ .source = "<meter min=\"0\" max=\"100\" value=\"$level\"></meter>", .name = "meter.gui.html", .diagnostic = &diagnostic });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "binding.meterValue") != null);
    for ([_][]const u8{
        "<meter value=\"1\"></meter>",
        "<meter min=\"0\" max=\"0\" value=\"0\"></meter>",
        "<meter min=\"-1\" max=\"2\" value=\"0\"></meter>",
        "<meter min=\"0\" max=\"100\" value=\"101\"></meter>",
        "<meter min=\"0\" max=\"100\" value=\"1.5\"></meter>",
        "<meter min=\"0\" max=\"$maximum\" value=\"1\"></meter>",
        "<meter min=\"0\" max=\"100\"></meter>",
        "<meter min=\"0\" max=\"100\" value=\"0\"><meter min=\"0\" max=\"1\" value=\"0\"></meter></meter>",
    }) |source| try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "invalid.gui.html", .diagnostic = &diagnostic }));
}

test "navigation slots preserve single child ownership" {
    var diagnostic = Diagnostic{};
    const code = try compile(std.testing.allocator, .{ .source = "<nav aria-label=\"Sections\" :ref=\"navigation\" :visible=\"$visible\" :slot=\"$children\"></nav>", .name = "navigation.gui.html", .diagnostic = &diagnostic });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "projectSlot") != null);
    for ([_][]const u8{
        "<nav :slot=\"$children\">text</nav>",
        "<nav :slot=\"$children\"><button>Child</button></nav>",
        "<nav :slot=\"$children\" :text=\"$label\"></nav>",
        "<nav :slot=\"$children\" :value=\"$value\"></nav>",
        "<nav :slot=\"$children\" :if=\"$visible\"></nav>",
        "<nav :slot=\"$children\" :loop=\"$items\" :key=\"id\" :limit=\"2\"></nav>",
    }) |source| try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "invalid.gui.html", .diagnostic = &diagnostic }));
}

test "description fragments require an explicit semantic parent" {
    var d: Diagnostic = .{};
    const group = "<div><dt>Label</dt><dd :text=\"$value\"></dd></div>";
    const code = try compile(std.testing.allocator, .{ .source = group, .name = "group", .fragment_context = .dl, .diagnostic = &d });
    defer std.testing.allocator.free(code);
    try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = group, .name = "group", .diagnostic = &d }));
    try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = "<p>Invalid</p>", .name = "group", .fragment_context = .dl, .diagnostic = &d }));
}

test "progress binds fractions and rejects invalid static contracts" {
    var diagnostic = Diagnostic{};
    const code = try compile(std.testing.allocator, .{ .source = "<progress max=\"100\" value=\"$level\"></progress>", .name = "progress.gui.html", .diagnostic = &diagnostic });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "binding.progressValue") != null);
    for ([_][]const u8{
        "<progress value=\"0\"></progress>",
        "<progress max=\"0\" value=\"0\"></progress>",
        "<progress max=\"$maximum\" value=\"-1\"></progress>",
        "<progress max=\"100\"></progress>",
        "<progress max=\"100\" min=\"1\" value=\"2\"></progress>",
        "<progress max=\"100\" value=\"101\"></progress>",
        "<progress max=\"100\" value=\"-1\"></progress>",
        "<progress max=\"100\" value=\"NaN\"></progress>",
        "<progress max=\"100\" value=\"0\"><div></div></progress>",
        "<progress max=\"100\" value=\"0\"><progress max=\"1\" value=\"0\"></progress></progress>",
    }) |source| {
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "invalid.gui.html", .diagnostic = &diagnostic }));
    }
}

test "list-item slots retain list context and reject competing children" {
    var diagnostic = Diagnostic{};
    const a = std.testing.allocator;
    for ([_][]const u8{ "<ul><li :slot=\"$body\"></li></ul>", "<ol><li :visible=\"$visible\" :slot=\"$body\"></li></ol>" }) |source| {
        const code = try compile(a, .{ .source = source, .name = "list.gui.html", .diagnostic = &diagnostic });
        defer a.free(code);
        try std.testing.expect(std.mem.indexOf(u8, code, "binding.projectSlot") != null);
    }
    for ([_][]const u8{ "<ul><li :slot=\"$body\">text</li></ul>", "<ul><li :slot=\"$body\"><button>Run</button></li></ul>", "<ul><li :slot=\"$body\" :text=\"$text\"></li></ul>", "<ul><li :slot=\"$body\" :if=\"$visible\"></li></ul>" }) |source| {
        try std.testing.expectError(error.InvalidTemplate, compile(a, .{ .source = source, .name = "invalid.gui.html", .diagnostic = &diagnostic }));
    }
}

test "phrasing slots reject competing authored content" {
    var diagnostic = Diagnostic{};
    for ([_][]const u8{ "<p :slot=\"$body\"></p>", "<span :slot=\"$body\"></span>" }) |source| {
        const code = try compile(std.testing.allocator, .{ .source = source, .name = "phrasing", .diagnostic = &diagnostic });
        defer std.testing.allocator.free(code);
        try std.testing.expect(std.mem.indexOf(u8, code, "binding.projectSlot") != null);
    }
    for ([_][]const u8{ "<p :slot=\"$body\">text</p>", "<span :slot=\"$body\" :text=\"$text\"></span>", "<p :slot=\"$body\" :if=\"$show\"></p>" }) |source| {
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "invalid", .diagnostic = &diagnostic }));
    }
}

test "embedded documents require explicit policy and reject owned child content" {
    var diagnostic = Diagnostic{};
    const code = try compile(std.testing.allocator, .{ .source = "<iframe title=\"Preview\" sandbox=\"allow-scripts\" src=\"$source\" :visible=\"$visible\"></iframe>", .name = "frame", .diagnostic = &diagnostic });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "snapshot_capacity: usize = 2") != null);
    for ([_][]const u8{
        "<iframe src=\"$source\"></iframe>",
        "<iframe title=\"Preview\" src=\"$source\"></iframe>",
        "<iframe title=\"Preview\" sandbox=\"$policy\"></iframe>",
        "<iframe title=\"Preview\" sandbox=\"\" :text=\"$body\"></iframe>",
        "<iframe title=\"Preview\" sandbox=\"\" :slot=\"$body\"></iframe>",
        "<iframe title=\"Preview\" sandbox=\"\" srcdoc=\"markup\"></iframe>",
        "<iframe title=\"Preview\" sandbox=\"\">content</iframe>",
    }) |source| try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "invalid-frame", .diagnostic = &diagnostic }));
}

test "native constraints bind only to form controls" {
    const a = std.testing.allocator;
    var diagnostic = Diagnostic{};
    const code = try compile(a, .{ .source = "<input type=\"number\" required=\"$required\" min=\"$min\" max=\"$max\" step=\"$step\">", .name = "constraints", .diagnostic = &diagnostic });
    defer a.free(code);
    for ([_][]const u8{ "<div required=\"$required\"></div>", "<select min=\"$min\"></select>" }) |source| {
        try std.testing.expectError(error.InvalidTemplate, compile(a, .{ .source = source, .name = "invalid-constraints", .diagnostic = &diagnostic }));
    }
}

test "cell fragments and row slots require semantic children and a single owner" {
    var d: Diagnostic = .{};
    for ([_][]const u8{ "<th :text=\"$label\"></th><td><input :value=\"$value\"></td>", "<td>Value</td>" }) |source| {
        const code = try compile(std.testing.allocator, .{ .source = source, .name = "cells", .fragment_context = .tr, .diagnostic = &d });
        std.testing.allocator.free(code);
    }
    for ([_][]const u8{ "<div>Invalid</div>", "<tr><td>Nested</td></tr>", "bare<td>Cell</td>" }) |source| try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "cells", .fragment_context = .tr, .diagnostic = &d }));
    const code = try compile(std.testing.allocator, .{ .source = "<tr :ref=\"row\" :slot=\"$cells\"></tr>", .name = "row", .fragment_context = .tbody, .diagnostic = &d });
    defer std.testing.allocator.free(code);
    for ([_][]const u8{ "<tr :slot=\"$cells\"><td>Conflicting</td></tr>", "<tr :slot=\"$cells\" :text=\"$label\"></tr>", "<tr :slot=\"$cells\" :if=\"$shown\"></tr>" }) |source| try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "row", .fragment_context = .tbody, .diagnostic = &d }));
    try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = "<td>Orphan</td>", .name = "flow", .diagnostic = &d }));
}

test "dynamic progress maxima bind a coherent numeric pair" {
    var diagnostic = Diagnostic{};
    for ([_][]const u8{ "<progress max=\"$maximum\" value=\"$level\"></progress>", "<progress value=\"0.5\" max=\"$maximum\"></progress>" }) |source| {
        const code = try compile(std.testing.allocator, .{ .source = source, .name = "progress.gui.html", .diagnostic = &diagnostic });
        defer std.testing.allocator.free(code);
        try std.testing.expect(std.mem.indexOf(u8, code, "binding.progressRange") != null);
    }
}

test "dynamic input types compile through the finite kind binding" {
    var diagnostic = Diagnostic{};
    const code = try compile(std.testing.allocator, .{ .source = "<input type=\"$kind\" :value=\"$value\">", .name = "input", .diagnostic = &diagnostic });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "binding.inputType") != null);
    for ([_][]const u8{ "<button type=\"$kind\"></button>", "<input type=\"$kind\" :checked=\"$checked\">" }) |source| {
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "bad-input", .diagnostic = &diagnostic }));
    }
}

test "object image permission must be explicit and static" {
    var d = Diagnostic{};
    for ([_][]const u8{ "<img data-object-image=\"$permission\" src=\"$source\">", "<img data-object-image=\"false\" src=\"$source\">", "<iframe data-object-image=\"true\" src=\"$source\"></iframe>" }) |source| {
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "bad-image", .diagnostic = &d }));
    }
}

test "form metadata bindings remain scoped to form controls" {
    var diagnostic = Diagnostic{};
    for ([_][]const u8{ "<input name=\"$name\" autocomplete=\"$completion\">", "<select name=\"$name\"></select>", "<textarea autocomplete=\"$completion\"></textarea>", "<div dir=\"$direction\"></div>" }) |source| {
        const code = try compile(std.testing.allocator, .{ .source = source, .name = "metadata", .diagnostic = &diagnostic });
        defer std.testing.allocator.free(code);
        try std.testing.expect(std.mem.indexOf(u8, code, "binding.attribute") != null);
    }
    for ([_][]const u8{ "<div name=\"$name\"></div>", "<span autocomplete=\"$completion\"></span>" }) |source| {
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "bad-metadata", .diagnostic = &diagnostic }));
    }
}

test "native dialog admission preserves typed bindings and rejects unsafe markup" {
    const allocator = std.testing.allocator;
    var diagnostic = Diagnostic{};
    const code = try compile(allocator, .{
        .source = "<dialog :ref=\"dialog\" aria-labelledby=\"title\" data-open=\"$open\"><h2 id=\"title\" :text=\"$title\"></h2><button type=\"button\" :on-click=\"$cancel\">Cancel</button></dialog>",
        .name = "dialog.gui.html",
        .diagnostic = &diagnostic,
    });
    defer allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "dialog") != null);
    try std.testing.expect(std.mem.indexOf(u8, code, "data-open") != null);
    try std.testing.expect(std.mem.indexOf(u8, code, "binding.get(view") != null);
    for ([_][]const u8{
        "<dialog onclick=\"run()\"></dialog>",
        "<table><dialog></dialog></table>",
    }) |source| try std.testing.expectError(error.InvalidTemplate, compile(allocator, .{ .source = source, .name = "invalid.gui.html", .diagnostic = &diagnostic }));
}

test "editorial media and SVG gradients retain semantics and structural validation" {
    var diagnostic = Diagnostic{};
    const allocator = std.testing.allocator;
    const code = try compile(allocator, .{
        .source = "<blockquote><p :text=\"$quote\"></p></blockquote><p>Example<sup>1</sup> H<sub>2</sub>O</p><video controls src=\"/sample.mp4\">Video unavailable</video><svg viewBox=\"0 0 24 24\"><defs><linearGradient id=\"paint\"><stop offset=\"0%\" stop-color=\"red\"/><stop offset=\"100%\" stop-color=\"blue\"/></linearGradient></defs><rect width=\"24\" height=\"24\" fill=\"url(#paint)\"/></svg>",
        .name = "editorial.gui.html",
        .diagnostic = &diagnostic,
    });
    defer allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "linearGradient") != null);
    try std.testing.expect(std.mem.indexOf(u8, code, "stop-color") != null);
    for ([_][]const u8{
        "<p><blockquote>Invalid</blockquote></p>",
        "<video onclick=\"play()\"></video>",
        "<svg><stop offset=\"0\"/></svg>",
        "<svg><linearGradient><circle/></linearGradient></svg>",
    }) |source| try std.testing.expectError(error.InvalidTemplate, compile(allocator, .{ .source = source, .name = "invalid.gui.html", .diagnostic = &diagnostic }));
}

test "SVG chart labels metadata and clipping retain namespace-safe structures" {
    var diagnostic = Diagnostic{};
    const code = try compile(std.testing.allocator, .{ .source = "<svg viewBox=\"0 0 100 50\"><desc :text=\"$description\"></desc><defs><clipPath id=\"plot\" clipPathUnits=\"userSpaceOnUse\"><rect width=\"100\" height=\"50\"/></clipPath></defs><g clip-path=\"url(#plot)\"><text x=\"10\" y=\"20\" font-size=\"12\" text-anchor=\"start\">Value: <tspan :text=\"$label\"></tspan></text></g></svg>", .name = "chart.gui.html", .diagnostic = &diagnostic });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "clipPathUnits") != null);
    try std.testing.expect(std.mem.indexOf(u8, code, "clipPath") != null);
    for ([_][]const u8{ "<div><text>wrong</text></div>", "<svg><tspan>wrong</tspan></svg>", "<svg><text><rect/></text></svg>", "<svg><desc><tspan>wrong</tspan></desc></svg>", "<svg><clipPath><div>wrong</div></clipPath></svg>" }) |source| {
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "bad-chart.gui.html", .diagnostic = &diagnostic }));
    }
}

test "SVG marker definitions preserve geometry spelling and require defs" {
    var d = Diagnostic{};
    const code = try compile(std.testing.allocator, .{ .source = "<svg><defs><marker id=\"arrow\" refX=\"9\" refY=\"5\" markerWidth=\"6\" markerHeight=\"6\" markerUnits=\"strokeWidth\" orient=\"auto\"><path d=\"M0 0L10 5L0 10z\"/></marker></defs><line marker-end=\"$arrow\"/></svg>", .name = "markers.gui.html", .diagnostic = &d });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "markerWidth") != null);
    try std.testing.expect(std.mem.indexOf(u8, code, "marker-end") != null);
    for ([_][]const u8{ "<marker></marker>", "<svg><marker></marker></svg>", "<svg><defs><marker><div></div></marker></defs></svg>", "<svg><defs><marker><marker></marker></marker></defs></svg>" }) |source| {
        try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "bad.gui.html", .diagnostic = &d }));
    }
}

test "SVG filters admit finite primitives and reject invalid structure and parameters" {
    var d = Diagnostic{};
    const valid = "<svg><defs><filter id=\"glow\" x=\"-40%\" width=\"180%\" filterUnits=\"objectBoundingBox\"><feGaussianBlur stdDeviation=\"$blur\" result=\"soft\"/><feOffset in=\"soft\" dx=\"1\" dy=\"2\"/><feColorMatrix type=\"saturate\" values=\"0\"/><feBlend in=\"SourceGraphic\" mode=\"screen\"/><feComposite operator=\"over\"/><feMorphology operator=\"dilate\" radius=\"1 2\"/><feComponentTransfer><feFuncR type=\"linear\" slope=\"1\"/><feFuncG type=\"gamma\" exponent=\"2\"/><feFuncB type=\"identity\"/><feFuncA type=\"table\" tableValues=\"0 1\"/></feComponentTransfer></filter></defs><circle filter=\"$effect\"/></svg>";
    const code = try compile(std.testing.allocator, .{ .source = valid, .name = "effects.gui.html", .diagnostic = &d });
    defer std.testing.allocator.free(code);
    try std.testing.expect(std.mem.indexOf(u8, code, "stdDeviation") != null);
    for ([_][]const u8{
        "<svg><filter/></svg>",
        "<svg><defs><feGaussianBlur/></defs></svg>",
        "<svg><defs><filter><circle/></filter></defs></svg>",
        "<svg><defs><filter><feFuncR/></filter></defs></svg>",
        "<svg><defs><filter><feComponentTransfer><feOffset/></feComponentTransfer></filter></defs></svg>",
        "<svg><defs><filter><feGaussianBlur><feOffset/></feGaussianBlur></filter></defs></svg>",
        "<svg><defs><filter><feBlend mode=\"unknown\"/></filter></defs></svg>",
        "<svg><defs><filter><feComposite operator=\"dilate\"/></filter></defs></svg>",
        "<svg><defs><filter><feGaussianBlur stdDeviation=\"-1\"/></filter></defs></svg>",
        "<svg><defs><filter><feGaussianBlur stdDeviation=\"nan\"/></filter></defs></svg>",
        "<svg><defs><filter><feGaussianBlur stdDeviation=\"0x1p2\"/></filter></defs></svg>",
        "<svg><defs><filter><feGaussianBlur :text=\"$text\"/></filter></defs></svg>",
        "<svg><defs><filter>text<feGaussianBlur/></filter></defs></svg>",
        "<svg><defs><filter><feOffset href=\"elsewhere\"/></filter></defs></svg>",
        "<svg><defs><filter><feOffset dx=\"$offset\"/></filter></defs></svg>",
        "<svg><circle stdDeviation=\"$blur\"/></svg>",
        "<svg><circle filter=\"url(https://outside.test/f)\"/></svg>",
    }) |source| try std.testing.expectError(error.InvalidTemplate, compile(std.testing.allocator, .{ .source = source, .name = "bad-effect.gui.html", .diagnostic = &d }));
}
