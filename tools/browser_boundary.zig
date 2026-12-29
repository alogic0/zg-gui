//! Review rules for the workspace adapters, not a general JavaScript parser.
const std = @import("std");
const Text = []const u8;

pub const Violation = struct {
    offset: usize,
    rule: enum {
        mutable_binding,
        keyboard_policy,
        presentation,
        unterminated,
    },

    pub fn message(self: Violation) Text {
        return switch (self.rule) {
            .mutable_binding => "Move state to Zig or document a browser-owned mutable binding.",
            .keyboard_policy => "Forward the browser key to Zig for interpretation.",
            .presentation => "Supply UI copy from a typed Zig view or static markup.",
            .unterminated => "Unterminated browser adapter string or comment.",
        };
    }
};

fn oneOf(value: Text, options: []const Text) bool {
    for (options) |option| if (std.mem.eql(u8, value, option)) return true;
    return false;
}

// These bindings hold native drag handles, a host-bound presentation writer
// or the guard against reentrant patching.
// New mutable bindings require an ownership review.
fn browserBinding(module: Text, name: Text) bool {
    if (std.mem.eql(u8, module, "workspace.js")) return oneOf(name, &.{ "source", "destination" });
    if (std.mem.eql(u8, module, "workspace-session.js")) return oneOf(name, &.{ "patching", "present" });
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

// Ignore comments and tokenize quoted strings atomically so formatting,
// selectors and protocol diagnostics do not masquerade as decisions.
pub fn inspect(module: Text, source: Text) ?Violation {
    var i: usize = 0;
    var prev: Text = "";
    var before: Text = "";
    var binding = false;
    var declaration_depth: ?usize = null;
    var depth: usize = 0;
    var label = false;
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
        if (binding) {
            while (i < source.len and word(source[i])) i += 1;
            if (!browserBinding(module, source[start..i])) return .{ .offset = start, .rule = .mutable_binding };
            binding = false;
        } else if (word(c)) {
            while (i < source.len and word(source[i])) i += 1;
            if (oneOf(source[start..i], &.{ "let", "var" })) {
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
                    oneOf(before, &.{ "querySelector", "querySelectorAll", "closest", "matches" }));
                if (!browser_call and oneOf(value, &.{ "Escape", "Enter", "NumpadEnter", "Tab", "ArrowUp", "ArrowDown" }))
                    return .{ .offset = start, .rule = .keyboard_policy };
                if (!browser_call and (phrase(value) or (label and value.len != 0)))
                    return .{ .offset = start, .rule = .presentation };
                if (std.mem.eql(u8, before, "setAttribute") and oneOf(value, &.{ "aria-label", "title", "placeholder" })) label = true;
            },
            '=' => if (std.mem.eql(u8, before, ".") and oneOf(prev, &.{ "textContent", "innerText", "innerHTML", "placeholder", "title", "ariaLabel" })) {
                label = true;
            },
            '(', '[', '{' => depth += 1,
            ')', ']', '}' => depth -|= 1,
            ',' => binding = declaration_depth == depth,
            ';' => {
                label = false;
                declaration_depth = null;
            },
            else => {},
        }
        before = prev;
        prev = source[start..i];
    }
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
        \\input.textContent = report.label;
        \\input.setAttribute('aria-label', report.label);
        \\const eventTag = event.key;
        \\if (op === 'move') destination.scrollIntoView();
    ;
    try std.testing.expect(inspect("workspace.js", source) == null);
    try std.testing.expect(inspect("workspace-session.js", "let patching = false;") == null);
    try std.testing.expect(inspect("workspace-session.js", "let present;") == null);
}

test "reject decisions inside an existing browser module" {
    for ([_]Text{ "let /* local */ paused=false;", "var guideStep;", "let source=null,\n selected = 4;" }) |source|
        try std.testing.expectEqual(.mutable_binding, inspect("workspace.js", source).?.rule);
    try std.testing.expectEqual(.mutable_binding, inspect("workspace-inspector.js", "let source;").?.rule);
    for ([_]Text{ "if (key === 'Enter') save();", "switch (event.key) { case \"Escape\": close(); }" }) |source|
        try std.testing.expectEqual(.keyboard_policy, inspect("workspace.js", source).?.rule);
    for ([_]Text{ "label.textContent = \n 'Pause';", "const name = \"Move down\";", "view.setAttribute('aria-label', 'Next');", "summary.innerText = `Total ${count}`;" }) |source|
        try std.testing.expectEqual(.presentation, inspect("workspace.js", source).?.rule);
    try std.testing.expectEqual(.unterminated, inspect("workspace.js", "/* missing end").?.rule);
}
