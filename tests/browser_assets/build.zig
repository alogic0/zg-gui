//! Exercise both public installation paths without relying on the example site.
const std = @import("std");
const gui = @import("zg_gui");

pub fn build(b: *std.Build) void {
    const dep = b.dependency("zg_gui", .{ .target = b.graph.host, .@"static-only" = true });
    const files = b.addWriteFiles();
    const app = b.addExecutable(.{ .name = "fixture", .root_module = b.createModule(.{
        .root_source_file = files.add("fixture.zig", "export fn fixture() void {}"),
        .target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding }),
        .optimize = .small,
    }) });
    app.entry = .disabled;
    app.rdynamic = true;
    const features = gui.WebAppFeatures{ .worker = true, .files = true, .interactions = true };
    gui.addWebApp(b, .{ .dependency = dep, .artifact = app, .features = features });
    const site = gui.addStaticSite(b, .{
        .dependency = dep,
        .app = .{ .artifact = app, .features = features },
        .pages = &.{.{ .path = "guide/index.html", .source = files.add("index.html", "@assets@/gui/") }},
    });
    b.installDirectory(.{ .source_dir = site, .install_dir = .prefix, .install_subdir = "site" });

    const options = b.addOptions();
    options.addOptionPathUntracked("prefix", .{ .relative = .{ .base = .install_prefix } });
    const tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("check.zig"),
        .target = b.graph.host,
    }) });
    tests.root_module.addOptions("install", options);
    inline for (.{ "behavior.js", "behavior.wasm", "file-host.js", "interaction-host.js" }) |asset|
        tests.root_module.addAnonymousImport(asset, .{ .root_source_file = dep.path("web/" ++ asset) });
    const run = b.addRunArtifact(tests);
    run.has_side_effects = true;
    run.step.dependOn(b.getInstallStep());
    b.step("test", "Verify fixed and revisioned browser assets").dependOn(&run.step);
}
