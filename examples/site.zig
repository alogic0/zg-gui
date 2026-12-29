//! Assemble the example documents with navigation available before Wasm starts.
const std = @import("std");

const theme = @import("theme.zig");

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
    const appearance = theme.head(b.allocator) catch @panic("out of memory");
    const version = assetVersion(b);
    inline for (std.enums.values(Page)) |page| {
        if (page == .diagrams and !options.diagrams) continue;
        const path = "web/" ++ @tagName(page) ++ ".html";
        const head, const body = std.mem.cut(u8, @embedFile(path), "<body>") orelse
            @panic("Missing <body> in " ++ path);
        const nav = comptime header(page, options);
        const before, const after = std.mem.cut(u8, head, "@appearance@") orelse
            @panic("Missing appearance in " ++ path);
        const imports = if (page == .source) "" else import_map;
        const html = b.fmt("{s}{s}{s}{s}<body>\n{s}{s}", .{ before, appearance, imports, after, nav, body });
        const document = files.add(path, std.mem.replaceOwned(u8, b.allocator, html, "@version@", version) catch @panic("out of memory"));
        b.getInstallStep().dependOn(&b.addInstallFile(document, path).step);
    }
}

// A cached module can call exports from a different version of the Wasm.
// Give the entry, imports and Wasm one version without changing the base
// directory used as the tab's storage key.
const import_map =
    \\
    \\  <script type="importmap">
    \\    {"imports":{
    \\      "./behavior.js":"./behavior.js?v=@version@",
    \\      "./runtime.js":"./runtime.js?v=@version@",
    \\      "./local-datetime.js":"./local-datetime.js?v=@version@",
    \\      "./dom.js":"./dom.js?v=@version@",
    \\      "./node-registry.js":"./node-registry.js?v=@version@",
    \\      "./response-host.js":"./response-host.js?v=@version@",
    \\      "./startup.js":"./startup.js?v=@version@",
    \\      "./workspace-inspector.js":"./workspace-inspector.js?v=@version@",
    \\      "./workspace-session.js":"./workspace-session.js?v=@version@"
    \\    }}
    \\  </script>
;

fn assetVersion(b: *std.Build) []const u8 {
    var version = std.hash.Wyhash.init(0);
    inline for (std.enums.values(Page)) |page| version.update(@embedFile("web/" ++ @tagName(page) ++ ".html"));
    inline for (.{
        "workspace.zig",            "workspace.gui.html",      "workspace-metric.gui.html",
        "workspace_feedback.zig",   "inspector.zig",           "inspector_view.zig",
        "inspector.gui.html",       "web/workspace.js",        "web/workspace-inspector.js",
        "web/workspace-session.js", "web/workspace.css",       "../web/dom.js",
        "../web/behavior.wasm",     "../web/behavior.js",      "../web/runtime.js",
        "../web/local-datetime.js", "../web/node-registry.js", "../web/response-host.js",
        "../web/auto-start.js",     "../web/startup.js",       "web/demo-theme.js",
        "theme.zig",                "web/demo.js",             "web/charts.js",
        "charts.zig",               "charts.gui.html",         "charts-plot.gui.html",
        "web/diagrams.js",          "diagrams.zig",            "diagrams.gui.html",
        "web/diagram-paint.css",
    }) |path| version.update(@embedFile(path));
    return b.fmt("{x}", .{version.final()});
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
        \\      <button type="button" class="theme-toggle" aria-label="{s}">{s}</button>
        \\    </nav>
        \\  </header>
    , .{ links, theme.initial.aria, theme.initial.label });
}
