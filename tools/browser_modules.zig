//! Every browser module shipped by the repository needs a reviewable reason.
const std = @import("std");
const boundary = @import("browser_boundary.zig");
const Module = struct {
    name: []const u8,
    why_browser: []const u8,
    // Scripts loaded by the default page, including its static imports.
    workspace: enum { shared, example, unused } = .unused,
};

const runtime = [_]Module{
    .{ .name = "auto-start.js", .why_browser = "Start declared applications when the DOM is ready." },
    .{ .name = "behavior.js", .workspace = .shared, .why_browser = "Instantiate shared Zig decisions and expose checked Wasm buffers." },
    .{ .name = "browser-host.js", .why_browser = "Execute Zig requests using window and document APIs." },
    .{ .name = "dom.js", .workspace = .shared, .why_browser = "Validate patch commands and apply them to live DOM nodes." },
    .{ .name = "file-host.js", .why_browser = "Access browser-owned file handles and controls." },
    .{ .name = "local-datetime.js", .workspace = .shared, .why_browser = "Format instants using the browser's local timezone." },
    .{ .name = "math-host.js", .why_browser = "Apply validated MathML to the document." },
    .{ .name = "navigation.js", .why_browser = "Integrate browser history, scroll positions and link events." },
    .{ .name = "node-registry.js", .workspace = .shared, .why_browser = "Retain live DOM references for Zig node IDs." },
    .{ .name = "prepaint.js", .why_browser = "Apply presentation before browser paint and Wasm startup." },
    .{ .name = "projection-worker.js", .why_browser = "Run Wasm inside a web worker and transfer results." },
    .{ .name = "response-host.js", .why_browser = "Read Fetch streams and trigger Blob downloads with temporary object URLs." },
    .{ .name = "runtime.js", .workspace = .shared, .why_browser = "Connect browser events, Wasm exports and host operations." },
    .{ .name = "startup.js", .why_browser = "Mount applications declared by the host document." },
    .{ .name = "worker-host.js", .why_browser = "Connect worker messages to the main-thread DOM." },
};

const examples = [_]Module{
    .{ .name = "charts.js", .why_browser = "Mount the chart example in the document." },
    .{ .name = "demo-theme.js", .workspace = .shared, .why_browser = "Read the theme preference before paint." },
    .{ .name = "demo.js", .why_browser = "Load the demo and bind browser controls." },
    .{ .name = "diagrams.js", .why_browser = "Mount the optional diagram example." },
    .{ .name = "workspace-inspector.js", .workspace = .example, .why_browser = "Observe and highlight DOM targets and forward inspector events." },
    .{ .name = "workspace-session.js", .workspace = .example, .why_browser = "Mount the workspace and attach browser session hooks." },
    .{ .name = "workspace.js", .workspace = .example, .why_browser = "Mount the workspace and handle browser drafts, focus, disclosure and drag events." },
};

const Size = struct {
    bytes: u64 = 0,
    gzip: u64 = 0,

    fn add(a: Size, b: Size) Size {
        return .{ .bytes = a.bytes + b.bytes, .gzip = a.gzip + b.gzip };
    }

    fn print(self: Size, out: *std.Io.Writer, label: []const u8) !void {
        try out.print("{d:>10} {d:>10}  {s}\n", .{ self.bytes, self.gzip, label });
    }
};

const Workspace = struct {
    const modules = runtime ++ examples;
    installed: [modules.len]bool = @splat(false),
    example: Size = .{},
    scripts: Size = .{},
    wasm: Size = .{},
    behavior: Size = .{},

    fn record(self: *Workspace, path: []const u8, size: Size) void {
        if (std.mem.eql(u8, path, "workspace.wasm")) self.wasm = size;
        if (std.mem.eql(u8, path, "behavior.wasm")) self.behavior = size;
        for (modules, 0..) |module, i| {
            if (module.workspace == .unused or !std.mem.eql(u8, path, module.name)) continue;
            self.installed[i] = true;
            self.scripts = self.scripts.add(size);
            if (module.workspace == .example) self.example = self.example.add(size);
            return;
        }
    }

    fn report(self: *const Workspace, out: *std.Io.Writer) !void {
        if (self.wasm.bytes == 0 or self.behavior.bytes == 0) return error.BuildExamplesFirst;
        for (modules, self.installed) |module, installed| {
            if (module.workspace != .unused and !installed) {
                std.debug.print("Missing workspace asset {s}. Rebuild the examples.\n", .{module.name});
                return error.MissingWorkspaceScript;
            }
        }
        try out.writeAll("\n     bytes       gzip  workspace totals\n");
        try self.example.print(out, "example JS (included in page JS)");
        try self.scripts.print(out, "page JS");
        const total_wasm = self.wasm.add(self.behavior);
        try total_wasm.print(out, "page Wasm");
        try self.scripts.add(total_wasm).print(out, "page JS + Wasm");
    }
};

// Report each installed response independently. Examples use different
// subsets, so a sum over the entire directory would overstate page sizes.
pub fn main(init: std.process.Init) !void {
    var dir = try std.Io.Dir.cwd().openDir(init.io, "zig-out/web", .{ .iterate = true });
    defer dir.close(init.io);
    var walker = try dir.walk(init.gpa);
    defer walker.deinit();
    var output: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &output);
    try stdout.interface.writeAll("     bytes       gzip  asset\n");
    var workspace: Workspace = .{};
    while (try walker.next(init.io)) |entry| {
        if (entry.kind != .file) continue;
        const wasm = std.mem.endsWith(u8, entry.basename, ".wasm");
        if (!wasm and !isScript(entry.basename)) continue;
        const bytes = try dir.readFileAlloc(init.io, entry.path, init.gpa, .limited(128 << 20));
        defer init.gpa.free(bytes);
        var scratch: [4096]u8 = undefined;
        var compressed = std.Io.Writer.Discarding.init(&scratch);
        var window: [std.compress.flate.max_window_len]u8 = undefined;
        var gzip = try std.compress.flate.Compress.init(&compressed.writer, &window, .gzip, .level_6);
        try gzip.writer.writeAll(bytes);
        try gzip.finish();
        const size: Size = .{ .bytes = bytes.len, .gzip = compressed.fullCount() };
        workspace.record(entry.path, size);
        try size.print(&stdout.interface, entry.path);
    }
    try workspace.report(&stdout.interface);
    try stdout.interface.flush();
}

test "workspace totals include shared assets once and omit unrelated examples" {
    var workspace: Workspace = .{};
    const sample: Size = .{ .bytes = 10, .gzip = 7 };
    for ([_][]const u8{ "workspace.js", "runtime.js", "charts.js", "demo.wasm", "nested/workspace.js", "workspace.wasm", "behavior.wasm" }) |path|
        workspace.record(path, sample);
    try std.testing.expectEqual(sample, workspace.example);
    try std.testing.expectEqual(sample, workspace.wasm);
    try std.testing.expectEqual(sample, workspace.behavior);
    try std.testing.expectEqual(sample.add(sample), workspace.scripts);
}

fn isScript(name: []const u8) bool {
    for ([_][]const u8{ ".js", ".mjs", ".cjs" }) |suffix| {
        if (std.ascii.endsWithIgnoreCase(name, suffix)) return true;
    }
    return false;
}

fn check(dir: std.Io.Dir, comptime allowed: []const Module, label: []const u8) !void {
    var found: [allowed.len]bool = @splat(false);
    var walker = try dir.walk(std.testing.allocator);
    defer walker.deinit();
    while (try walker.next(std.testing.io)) |entry| {
        if (entry.kind == .directory) continue;
        if (entry.kind != .file) return error.UnexpectedBrowserAsset;
        if (!isScript(entry.basename)) continue;
        for (allowed, 0..) |module, index| {
            if (!std.mem.eql(u8, entry.path, module.name)) continue;
            if (std.mem.trim(u8, module.why_browser, " \n\t\r").len == 0) return error.MissingBrowserRationale;
            if (module.workspace == .example) {
                const source = try dir.readFileAlloc(std.testing.io, entry.path, std.testing.allocator, .limited(128 << 20));
                defer std.testing.allocator.free(source);
                if (boundary.inspect(module.name, source)) |issue| {
                    const line = 1 + std.mem.count(u8, source[0..issue.offset], "\n");
                    if (label.len > 0) std.debug.print("{s}/{s}:{d}: {s}\n", .{ label, entry.path, line, issue.message() });
                    return error.WorkspaceBrowserBoundary;
                }
            }
            found[index] = true;
            break;
        } else {
            if (label.len > 0) std.debug.print("Unreviewed module {s}/{s}. Record its browser requirement in tools/browser_modules.zig.\n", .{ label, entry.path });
            return error.UnreviewedBrowserModule;
        }
    }
    for (allowed, found) |module, present| {
        if (present) continue;
        if (label.len > 0) std.debug.print("Missing or duplicate module {s}/{s}. Check tools/browser_modules.zig.\n", .{ label, module.name });
        return error.StaleBrowserModule;
    }
}

test "reviewed runtime and example browser modules" {
    inline for (.{ "web", "examples/web" }, .{ &runtime, &examples }) |path, modules| {
        var dir = try std.Io.Dir.cwd().openDir(std.testing.io, path, .{ .iterate = true, .follow_symlinks = false });
        defer dir.close(std.testing.io);
        try check(dir, modules, path);
    }
}

test "a reviewed adapter must still pass the workspace checks after an edit" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const allowed = &[_]Module{.{ .name = "workspace.js", .workspace = .example, .why_browser = "Forward DOM events." }};
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "workspace.js", .data = "forward(event.key);" });
    try check(tmp.dir, allowed, "");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "workspace.js", .data = "if (event.key === 'Enter') save();" });
    try std.testing.expectError(error.WorkspaceBrowserBoundary, check(tmp.dir, allowed, ""));
}

test "fail on missing modules, blank justifications and nested unreviewed scripts" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const allowed = &[_]Module{.{ .name = "host.js", .why_browser = "Mount the document." }};
    try std.testing.expectError(error.StaleBrowserModule, check(tmp.dir, allowed, ""));
    try tmp.dir.writeFile(io, .{ .sub_path = "host.js", .data = "" });
    try tmp.dir.writeFile(io, .{ .sub_path = "index.html", .data = "" });
    try check(tmp.dir, allowed, "");
    try std.testing.expectError(error.MissingBrowserRationale, check(tmp.dir, &.{.{ .name = "host.js", .why_browser = " " }}, ""));
    try tmp.dir.createDir(io, "nested", .default_dir);
    try tmp.dir.writeFile(io, .{ .sub_path = "nested/extra.MJS", .data = "" });
    try std.testing.expectError(error.UnreviewedBrowserModule, check(tmp.dir, allowed, ""));
}
