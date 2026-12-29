//! Token checks for shipped browser modules. Manual ownership review still applies.
const std = @import("std");
const Text = []const u8;

pub const Violation = struct {
    offset: usize,
    rule: enum {
        mutable_binding,
        stale_binding,
        keyboard_policy,
        presentation,
        unterminated,
    },

    pub fn message(self: Violation) Text {
        return switch (self.rule) {
            .mutable_binding => "Move state to Zig or document a browser-owned mutable binding.",
            .stale_binding => "Remove the unused binding exception from tools/browser_modules.zig.",
            .keyboard_policy => "Forward the browser key to Zig for interpretation.",
            .presentation => "Supply UI copy from a typed Zig view or static markup.",
            .unterminated => "Unterminated browser adapter string, regular expression or comment.",
        };
    }
};

fn oneOf(value: Text, options: []const Text) bool {
    for (options) |option| if (std.mem.eql(u8, value, option)) return true;
    return false;
}

fn word(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_' or c == '$';
}

fn phrase(value: Text) bool {
    // Flag ordinary captions outside display assignments (for example,
    // a map of operation labels), without matching selectors like "tr td".
    var words = std.mem.tokenizeAny(u8, value, &std.ascii.whitespace);
    const first = words.next() orelse return false;
    const second = words.next() orelse return false;
    return std.ascii.isUpper(first[0]) and std.ascii.isAlphabetic(second[0]);
}

// Skip regex literals in expression positions. Quotes, slashes in character
// classes and declaration-like words inside patterns are data.
fn regexEnd(source: Text, start: usize) ?usize {
    var class = false;
    var i = start + 1;
    while (i < source.len) : (i += 1) switch (source[i]) {
        '\n', '\r' => return null,
        '\\' => i += 1,
        '[' => class = true,
        ']' => class = false,
        '/' => if (!class) return i + 1,
        else => {},
    };
    return null;
}

// Each exception permits one declaration in this file, even if a different
// function reuses the same identifier. Report stale exceptions at EOF.
pub fn inspect(comptime bindings: []const Text, source: Text) ?Violation {
    var used: [bindings.len]bool = @splat(false);
    var i: usize = 0;
    var prev: Text = "";
    var before: Text = "";
    var binding = false;
    var declaration_depth: ?usize = null;
    var depth: usize = 0;
    var label = false;
    var diagnostic_depth: ?usize = null;
    var earlier: Text = "";
    while (i < source.len) {
        const start = i;
        const c = source[i];
        i += 1;
        if (std.ascii.isWhitespace(c)) continue;
        if (std.mem.startsWith(u8, source[start..], "//")) {
            i = std.mem.indexOfScalarPos(u8, source, i, '\n') orelse source.len;
            continue;
        }
        if (std.mem.startsWith(u8, source[start..], "/*")) {
            const end = std.mem.indexOfPos(u8, source, i + 1, "*/") orelse return .{ .offset = start, .rule = .unterminated };
            i = end + 2;
            continue;
        }
        if (c == '/' and (prev.len == 0 or oneOf(prev, &.{ "(", "=", "!", "[", ":", ",", "?", "return" }))) {
            i = regexEnd(source, start) orelse return .{ .offset = start, .rule = .unterminated };
        } else if (binding) {
            while (i < source.len and word(source[i])) i += 1;
            for (bindings, &used) |name, *seen| {
                if (seen.* or !std.mem.eql(u8, name, source[start..i])) continue;
                seen.* = true;
                break;
            } else return .{ .offset = start, .rule = .mutable_binding };
            binding = false;
        } else if (word(c)) {
            while (i < source.len and word(source[i])) i += 1;
            if (!std.mem.eql(u8, prev, ".") and oneOf(source[start..i], &.{ "let", "var" })) {
                binding = true;
                declaration_depth = depth;
            }
        } else switch (c) {
            '\'', '"', '`' => {
                while (i < source.len and source[i] != c) : (i += 1) {
                    if (source[i] == '\\' and i + 1 < source.len) i += 1;
                }
                if (i == source.len) return .{ .offset = start, .rule = .unterminated };
                const value = source[start + 1 .. i];
                i += 1;
                const browser_call = std.mem.eql(u8, prev, "(") and (std.mem.endsWith(u8, before, "Error") or
                    oneOf(before, &.{ "querySelector", "querySelectorAll", "closest", "matches", "getAttribute" }));
                if (!browser_call and oneOf(value, &.{ "Escape", "Enter", "NumpadEnter", "Tab", "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", "Home", "End", "PageUp", "PageDown" }))
                    return .{ .offset = start, .rule = .keyboard_policy };
                if (!browser_call and ((diagnostic_depth == null and phrase(value)) or (label and value.len != 0)))
                    return .{ .offset = start, .rule = .presentation };
                if (std.mem.eql(u8, before, "setAttribute") and oneOf(value, &.{ "aria-label", "title", "placeholder" })) label = true;
            },
            '=' => if ((i == source.len or source[i] != '=') and std.mem.eql(u8, before, ".") and oneOf(prev, &.{ "textContent", "innerText", "innerHTML", "placeholder", "title", "ariaLabel" })) {
                label = true;
            },
            '(', '[', '{' => {
                depth += 1;
                if (c == '(' and diagnostic_depth == null and
                    ((std.mem.eql(u8, before, "new") and std.mem.endsWith(u8, prev, "Error")) or
                        (std.mem.eql(u8, earlier, "console") and std.mem.eql(u8, before, ".") and oneOf(prev, &.{ "warn", "error" }))))
                    diagnostic_depth = depth;
            },
            ')', ']', '}' => {
                if (diagnostic_depth == depth) diagnostic_depth = null;
                depth -|= 1;
                if (declaration_depth) |level| {
                    if (level > depth) declaration_depth = null;
                }
            },
            ',' => binding = declaration_depth == depth,
            ';' => {
                label = false;
                declaration_depth = null;
            },
            else => {},
        }
        earlier = before;
        before = prev;
        prev = source[start..i];
    }
    for (used) |seen| if (!seen) return .{ .offset = source.len, .rule = .stale_binding };
    return null;
}

test "allow browser observations, selectors and protocol validation" {
    const source =
        \\// let guiding = true; if (key === 'Escape') cancel();
        \\let source, destination;
        \\/* heading.textContent = 'Edit a name'; */
        \\const input = row.querySelector('td textarea');
        \\const selector = 'tr td';
        \\const title = document.createElement('h2');
        \\if (!response.ok) throw new Error('Couldn\'t fetch Wasm');
        \\if (!Number.isInteger(id)) throw new TypeError("Bad target id");
        \\if (failed) throw new Error(event.message || "Worker transport failed");
        \\console.warn('Web worker unavailable');
        \\const token = /["'/]|let hidden|\/\*/;
        \\const ratio = done / total;
        \\if (input.textContent === '') input.textContent = root.getAttribute('data-zg-error');
        \\input.textContent = report.label;
        \\input.setAttribute('aria-label', report.label);
        \\const eventTag = event.key;
        \\if (op === 'move') destination.scrollIntoView();
    ;
    try std.testing.expect(inspect(&.{ "source", "destination" }, source) == null);
    try std.testing.expect(inspect(&.{"patching"}, "let patching = false;") == null);
    try std.testing.expect(inspect(&.{"present"}, "let present;") == null);
}

test "browser binding reviews cover exactly one declaration each" {
    const two = "function a() { let bytes; } function b() { let bytes; }";
    try std.testing.expect(inspect(&.{ "bytes", "bytes" }, two) == null);
    try std.testing.expectEqual(.mutable_binding, inspect(&.{"bytes"}, two).?.rule);
    try std.testing.expectEqual(.stale_binding, inspect(&.{"bytes"}, "const bytes = await read();").?.rule);
    try std.testing.expectEqual(.mutable_binding, inspect(&.{"bytes"}, "let bytes = combine(a,b), policy;").?.rule);
    try std.testing.expectEqual(.mutable_binding, inspect(&.{}, "let { opened } = view;").?.rule);
    try std.testing.expectEqual(.mutable_binding, inspect(&.{}, "const tag = /[\"']/; let step;").?.rule);
    try std.testing.expectEqual(.unterminated, inspect(&.{}, "const tag = /[bad/;").?.rule);
}

test "diagnostics and metadata lookups cannot exempt following UI copy" {
    for ([_]Text{
        "console.warn('Internal diagnostic'); const heading = 'Open tasks';",
        "if (failed) throw new Error('Missing file'); label.textContent = 'Failed';",
        "label.textContent = root.getAttribute('data-message') || 'Next';",
        "view.setAttribute('title', ready ? report.message : 'Pending');",
        "node.title = format('Total');",
    }) |source| try std.testing.expectEqual(.presentation, inspect(&.{}, source).?.rule);
}

test "reject decisions inside an existing browser module" {
    for ([_]Text{ "let /* local */ paused=false;", "var guideStep;", "let source=null,\n selected = 4;" }) |source|
        try std.testing.expectEqual(.mutable_binding, inspect(&.{"source"}, source).?.rule);
    try std.testing.expectEqual(.mutable_binding, inspect(&.{}, "let source;").?.rule);
    for ([_]Text{ "if (key === 'Enter') save();", "switch (event.key) { case \"Escape\": close(); }" }) |source|
        try std.testing.expectEqual(.keyboard_policy, inspect(&.{}, source).?.rule);
    for ([_]Text{ "label.textContent = \n 'Pause';", "const name = \"Move down\";", "view.setAttribute('aria-label', 'Next');", "summary.innerText = `Total ${count}`;" }) |source|
        try std.testing.expectEqual(.presentation, inspect(&.{}, source).?.rule);
    try std.testing.expectEqual(.unterminated, inspect(&.{}, "/* missing end").?.rule);
}
