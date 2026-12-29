//! Assemble the example documents with navigation available before Wasm starts.
const std = @import("std");

const Page = enum {
    index,
    basics,
    source,
    charts,
    diagrams,
    startup,

    fn label(page: Page) []const u8 {
        return switch (page) {
            .index => "Showcase",
            .basics => "Basics",
            .source => "Source",
            .charts => "Charts",
            .diagrams => "Diagrams",
            .startup => "Startup",
        };
    }
};

const Options = struct { diagrams: bool };

pub fn install(b: *std.Build, options: Options) void {
    b.installDirectory(.{
        .source_dir = b.path("examples/web"),
        .install_dir = .prefix,
        .install_subdir = "web",
        .exclude_extensions = &.{".html"},
    });
    if (options.diagrams) installPages(b, .{ .diagrams = true }) else installPages(b, .{ .diagrams = false });
}

fn installPages(b: *std.Build, comptime options: Options) void {
    const files = b.addWriteFiles();
    inline for (std.enums.values(Page)) |page| {
        if (page == .diagrams and !options.diagrams) continue;
        const path = "web/" ++ @tagName(page) ++ ".html";
        const head, const body = std.mem.cut(u8, @embedFile(path), "<body>") orelse
            @panic("Missing <body> in " ++ path);
        const nav = comptime header(page, options);
        const html = b.fmt("{s}<body>\n{s}{s}", .{ head, nav, body });
        const document = files.add(path, if (page == .index) workspacePage(b, html) else html);
        b.getInstallStep().dependOn(&b.addInstallFile(document, path).step);
    }
}

// A cached module can call exports from a different version of the Wasm.
// Give the entry, imports and Wasm one version without changing the base
// directory used as the tab's storage key.
fn workspacePage(b: *std.Build, html: []const u8) []const u8 {
    var version = std.hash.Wyhash.init(0);
    version.update(html);
    inline for (.{
        "workspace.zig",            "workspace.gui.html", "workspace-metric.gui.html",
        "workspace_feedback.zig",   "inspector.zig",      "inspector_view.zig",
        "inspector.gui.html",       "web/workspace.js",   "web/workspace-inspector.js",
        "web/workspace-session.js", "web/workspace.css",  "../web/dom.js",
        "../web/behavior.wasm",     "../web/behavior.js", "../web/runtime.js",
        "../web/local-datetime.js",
    }) |path| version.update(@embedFile(path));
    return std.mem.replaceOwned(u8, b.allocator, html, "@workspace@", b.fmt("{x}", .{version.final()})) catch @panic("out of memory");
}

fn header(current: Page, options: Options) []const u8 {
    var links: []const u8 = "";
    for (std.enums.values(Page)) |page| {
        if (page == .diagrams and !options.diagrams) continue;
        const marker = if (page == current) " aria-current=\"page\"" else "";
        links = links ++ "        <a href=\"" ++ @tagName(page) ++ ".html\"" ++ marker ++ ">" ++ page.label() ++ "</a>\n";
    }
    return std.fmt.comptimePrint(
        \\  <header class="site-header">
        \\    <nav class="site-bar" aria-label="Demo pages">
        \\      <a class="site-brand" href="index.html">zg-gui<span>Zig + WebAssembly</span></a>
        \\      <div class="site-nav">
        \\{s}      </div>
        \\      <button type="button" class="theme-toggle" aria-label="Use dark theme">Dark theme</button>
        \\    </nav>
        \\  </header>
    , .{links});
}
