const std = @import("std");

pub const Features = struct {
    browser: bool = false,
    math: bool = false,
    prepaint: bool = false,
    files: bool = false,
    navigation: bool = false,
    interactions: bool = false,
    responses: bool = false,
    worker: bool = false,
};

pub const SiteFile = struct {
    path: []const u8,
    source: std.Build.LazyPath,
};

const App = struct {
    artifact: *std.Build.Step.Compile,
    features: Features = .{},
};

/// Assemble a cacheable directory. The caller decides where to install it.
/// Pages can use @assets@/ for the revision shared by every asset and app file.
pub fn addStaticSite(b: *std.Build, input: struct {
    dependency: *std.Build.Dependency,
    pages: []const SiteFile = &.{},
    assets: []const SiteFile = &.{},
    files: []const SiteFile = &.{},
    app: ?App = null,
}) std.Build.LazyPath {
    const run = b.addRunArtifact(input.dependency.artifact("zg-site"));
    const tree = run.addOutputDirectoryArg("site");
    addInputs(run, "--page", input.pages);
    addInputs(run, "--asset", input.assets);
    if (input.app) |app| addInputs(run, "--asset", appFiles(b, input.dependency, app));
    addInputs(run, "--file", input.files);
    return tree;
}

fn addInputs(run: *std.Build.Step.Run, flag: []const u8, files: []const SiteFile) void {
    for (files) |file| {
        run.addArgs(&.{ flag, file.path });
        run.addFileArg(file.source);
    }
}

pub fn addWebApp(b: *std.Build, input: struct {
    dependency: *std.Build.Dependency,
    artifact: *std.Build.Step.Compile,
    features: Features = .{},
}) void {
    for (appFiles(b, input.dependency, .{ .artifact = input.artifact, .features = input.features })) |file| {
        b.getInstallStep().dependOn(&b.addInstallFile(file.source, b.fmt("web/{s}", .{file.path})).step);
    }
}

fn appFiles(b: *std.Build, dependency: *std.Build.Dependency, app: App) []const SiteFile {
    const target = app.artifact.root_module.resolved_target.?.result;
    if (target.cpu.arch != .wasm32 or target.os.tag != .freestanding)
        @panic("web applications require a freestanding wasm32 artifact");
    const wasm = b.fmt("{s}.wasm", .{app.artifact.name});
    const declaration = .{
        .version = 1,
        .wasm = b.fmt("./{s}", .{wasm}),
        .browser = app.features.browser,
        .math = app.features.math,
    };
    const manifest = if (app.features.files)
        std.json.Stringify.valueAlloc(b.allocator, .{ .version = 2, .wasm = declaration.wasm, .browser = declaration.browser, .math = declaration.math, .files = true }, .{}) catch @panic("OOM")
    else
        std.json.Stringify.valueAlloc(b.allocator, declaration, .{}) catch @panic("OOM");
    var files: std.ArrayList(SiteFile) = .empty;
    files.append(b.allocator, .{ .path = "app.json", .source = b.addWriteFiles().add("app.json", manifest) }) catch @panic("OOM");
    files.append(b.allocator, .{ .path = wasm, .source = app.artifact.getEmittedBin() }) catch @panic("OOM");
    inline for (.{
        .{ true, "runtime.js" },
        .{ true, "dom.js" },
        .{ true, "behavior.js" },
        .{ true, "behavior.wasm" },
        .{ true, "node-registry.js" },
        .{ true, "local-datetime.js" },
        .{ true, "startup.js" },
        .{ true, "auto-start.js" },
        .{ app.features.browser, "browser-host.js" },
        .{ app.features.math, "math-host.js" },
        .{ app.features.prepaint, "prepaint.js" },
        .{ app.features.files, "file-host.js" },
        .{ app.features.navigation, "navigation.js" },
        .{ app.features.interactions, "interaction-host.js" },
        .{ app.features.responses, "response-host.js" },
        .{ app.features.worker, "worker-host.js" },
        .{ app.features.worker, "projection-worker.js" },
    }) |entry| {
        if (entry[0]) files.append(b.allocator, .{
            .path = "gui/" ++ entry[1],
            .source = dependency.path("web/" ++ entry[1]),
        }) catch @panic("OOM");
    }
    return files.items;
}
