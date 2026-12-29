//! Exercise a Pages deployment in an isolated Chrome context. All changes
//! stay in that context, including the workspace and downloaded files.
const std = @import("std");
const J = @import("cdp").journey;
const Text = []const u8;

fn visit(page: *J.Page, base: Text, file: Text) !void {
    const url = try page.a.print("{s}{s}", .{ base, file });
    std.debug.print("Check {s}\n", .{url});
    try page.goto(url);
    if (!std.mem.eql(u8, try page.url(), url)) return error.UnexpectedRedirect;
}

fn download(page: *J.Page, input: struct { selector: Text, filename: Text, contains: Text }) !void {
    const output = try page.a.print("{s}/{s}", .{ page.browser.downloads_dir, input.filename });
    const result = try page.download(page.css(input.selector), output);
    if (!std.mem.eql(u8, J.str(J.field(result, "filename")), input.filename) or
        std.mem.indexOf(u8, J.str(J.field(result, "csv")), input.contains) == null)
        return error.UnexpectedDownload;
}

// Compare each destination against its own position on the initial page.
// Capture after the examples mount so a late layout change cannot hide.
const Header = struct {
    const widths = [_]u16{ 1366, 768, 390, 320 };
    baseline: [widths.len]?Text = @splat(null),
    theme: ?Text = null,

    fn check(self: *Header, page: *J.Page) !void {
        const url = try page.url();
        if (self.theme) |theme| {
            if (!std.mem.eql(u8, theme, J.str(try page.eval("document.documentElement.dataset.theme"))))
                return error.ThemeNotRetained;
        }
        for (widths, &self.baseline) |width, *baseline| {
            _ = try page.command("Emulation.setDeviceMetricsOverride", .{
                .width = width,
                .height = 844,
                .deviceScaleFactor = 1,
                .mobile = width <= 390,
            });
            const geometry = try page.evaluate(
                \\async width => {
                \\  await document.fonts.ready;
                \\  await new Promise(requestAnimationFrame);
                \\  scrollTo({left:0, top:0, behavior:'instant'});
                \\  if (innerWidth !== width || document.documentElement.scrollWidth > width)
                \\    throw Error('Page overflow at ' + width);
                \\  const header = document.querySelector('body > .site-header');
                \\  const links = [...header.querySelectorAll('.site-nav a')];
                \\  const files = ['index.html', 'basics.html', 'source.html', 'charts.html', 'diagrams.html', 'startup.html'];
                \\  const current = location.pathname.split('/').pop() || 'index.html';
                \\  const active = header.querySelectorAll('[aria-current="page"]');
                \\  if (links.length !== files.length || active.length !== 1 ||
                \\      !links.includes(active[0]) || active[0].href !== new URL(current, location.href).href)
                \\    throw Error('Incorrect navigation for ' + current);
                \\  const controls = [header.querySelector('.site-brand'),
                \\    ...files.map(file => links.find(link => link.href === new URL(file, location.href).href)),
                \\    header.querySelector('.theme-toggle')];
                \\  return controls.map(control => {
                \\    if (!control) throw Error('Missing header control on ' + current);
                \\    const {x,y,width:w,height:h,right,bottom} = control.getBoundingClientRect();
                \\    if (!w || !h || x < 0 || y < 0 || right > width || bottom > innerHeight)
                \\      throw Error('Clipped control at ' + width + ': ' + control.textContent);
                \\    return [x,y,w,h];
                \\  });
                \\}
            , width);
            const actual = try J.json(page.a, geometry);
            if (baseline.*) |expected| {
                if (!std.mem.eql(u8, expected, actual)) {
                    std.debug.print("Header moved on {s} at {d}px\nExpected {s}\nFound    {s}\n", .{ url, width, expected, actual });
                    return error.HeaderMoved;
                }
            } else baseline.* = actual;
        }
        _ = try page.command("Emulation.clearDeviceMetricsOverride", .{});
    }
};

fn workspace(page: *J.Page, header: *Header) !void {
    const selected_name = "tr[data-selected=true] .task-title";
    try page.wait("!!window.workspace && !!document.querySelector('" ++ selected_name ++ "')");
    try header.check(page);
    try page.css("[data-inspector-toggle]").pressEnter();
    try page.wait("document.querySelector('#dom-inspector')?.checkVisibility()");
    try page.wait(
        \\['title','status','priority','owner'].every(field => {
        \\  const input = document.querySelector('tr[data-selected=true] [data-field=' + field + ']');
        \\  return input && document.querySelector('#dom-inspector [data-target="' + input.dataset.nodeId + '"]');
        \\}) &&
        \\!document.querySelector('#dom-inspector [data-op]')
    );
    try page.css("[data-inspector-next]").click();
    try page.wait("!!document.querySelector('tr[data-task=\"4\"][data-selected=true]') && !!document.querySelector('#dom-inspector [data-op=A]')");
    _ = try page.eval("window.originalInput = document.querySelector('" ++ selected_name ++ "'); void 0");
    try page.css("[data-inspector-move]").click();
    try page.wait("!!document.querySelector('#dom-inspector [data-op=M]')");
    try page.css("[data-inspector-edit]").click();
    try page.wait("document.activeElement === window.originalInput");
    try page.css(selected_name).fill("Check retained input");
    try page.css(selected_name).pressEnter();
    try page.wait(
        \\document.querySelector('tr[data-selected=true] .task-title') === window.originalInput &&
        \\originalInput.value === 'Check retained input' &&
        \\document.querySelector('#activity').textContent.includes('Check retained input') &&
        \\!!document.querySelector('#dom-inspector [data-op="V"][data-target="' + originalInput.dataset.nodeId + '"]') &&
        \\!document.querySelector('#dom-inspector').textContent.includes('Check retained input')
    );
    try header.check(page);
    try page.css("[data-inspector-close]").click();
    try page.wait("document.querySelector('#dom-inspector').hidden && !document.querySelector('#app [data-inspected]')");
    try page.css("[data-how-toggle]").click();
    try page.wait("document.querySelector('#how').checkVisibility()");
    try page.css("[data-guide=edit]").click();
    try page.wait("document.activeElement === window.originalInput && document.querySelector('#dom-inspector').checkVisibility()");
    try page.css("[data-guide=move]").click();
    try page.wait("!!document.querySelector('#dom-inspector [data-op=M]')");
    try page.css("[data-guide=filter]").click();
    try page.wait("document.querySelectorAll('tr[data-task]').length === 3 && !!document.querySelector('#dom-inspector [data-op=D]')");
    try page.css("[data-guide=filter]").click();
    try page.wait("document.querySelectorAll('tr[data-task]').length === 8 && !!document.querySelector('#dom-inspector [data-op=J]')");
    try page.css("[data-inspector-close]").click();
    try page.css("[data-how-toggle]").click();
    try page.wait("document.querySelector('#how').hidden && document.querySelector('#dom-inspector').hidden");
    try page.css("[aria-label='Increase font size']").click();
    try page.wait("document.querySelector('[aria-label=\"Font size\"]').textContent === '110%'");
    const theme = J.str(try page.eval("document.documentElement.dataset.theme"));
    try page.css(".theme-toggle").click();
    try page.wait(try page.a.print("document.documentElement.dataset.theme !== {s}", .{try J.json(page.a, theme)}));
    header.theme = J.str(try page.eval("document.documentElement.dataset.theme"));
    try page.reload();
    try page.wait("document.querySelector('" ++ selected_name ++ "')?.value === 'Check retained input'");
    try page.wait("document.querySelector('[aria-label=\"Font size\"]').textContent === '110%'");
    try header.check(page);
}

fn examples(page: *J.Page, base: Text) !void {
    var header: Header = .{};
    try workspace(page, &header);
    try visit(page, base, "basics.html");
    try page.css("#name").fill("Zig");
    try page.wait("document.querySelector('#greeting').textContent === 'Zig'");
    try page.role(.{ .role = "button", .name = "Increment" }).click();
    try page.wait("document.querySelector('.counter output').textContent === '1'");
    try header.check(page);
    try visit(page, base, "charts.html");
    try page.css("#chart-data").fill("12, -8, 4");
    try page.role(.{ .role = "button", .name = "Update charts" }).click();
    try page.wait("document.querySelectorAll('.chart-bar').length === 3 && document.querySelectorAll('tbody tr').length === 3");
    try header.check(page);
    try visit(page, base, "diagrams.html");
    try page.css("#flow-source").fill("flowchart LR\n Read[Input] --> Draw[Published SVG]");
    try page.role(.{ .role = "button", .name = "Render flowchart" }).click();
    try page.wait("document.querySelectorAll('#app svg').length === 2 && document.querySelector('#app svg').textContent.includes('Published SVG')");
    try header.check(page);
    try download(page, .{ .selector = "[data-download='0']", .filename = "flowchart.svg", .contains = "Published SVG" });
    try visit(page, base, "source.html");
    try header.check(page);
    try download(page, .{ .selector = "a[download][href='source/workspace.zig']", .filename = "workspace.zig", .contains = "@import(\"zg_gui\")" });
    try download(page, .{ .selector = "a[download][href='source/inspector.gui.html']", .filename = "inspector.gui.html", .contains = "data-inspector-commands" });
    try visit(page, base, "startup.html");
    try page.css("#name").fill("Manifest");
    try page.wait("document.querySelector('#greeting').textContent === 'Manifest'");
    try header.check(page);
    try page.pump();
    for (page.requests.items) |req| {
        if (req.status >= 400) {
            std.debug.print("HTTP {d} for {s}\n", .{ req.status, req.url });
            return error.AssetUnavailable;
        }
    }
    if (page.errors.items.len != 0) {
        std.debug.print("Page exception: {s}\n", .{page.errors.items[0]});
        return error.UncaughtException;
    }
}

pub fn main(init: std.process.Init) !void {
    var args = std.process.Args.Iterator.init(init.minimal.args);
    _ = args.next();
    const base = args.next() orelse return error.MissingBaseUrl;
    const revision = args.next();
    if (args.next() != null) return error.UnexpectedArgument;
    if ((!std.mem.startsWith(u8, base, "https://") and !std.mem.startsWith(u8, base, "http://127.0.0.1:")) or
        !std.mem.endsWith(u8, base, "/") or std.mem.indexOfAny(u8, base, "?#") != null)
        return error.ExpectedSiteUrlEndingInSlash;

    const browser = try J.Browser.startWithOptions(init.arena.allocator(), init.io, .{ .executable = @import("browser_options").executable });
    defer browser.stop();
    const page = try browser.page(&.{base[0 .. base.len - 1]});
    defer page.close();
    _ = try page.command("Network.setCacheDisabled", .{ .cacheDisabled = true });
    try visit(page, base, "");
    if (revision) |sha| {
        const found = try page.evaluate(
            \\async sha => {
            \\  const r = await fetch('./revision.txt?rev=' + encodeURIComponent(sha), {cache:'no-store'});
            \\  return r.ok ? (await r.text()).trim() : '';
            \\}
        , sha);
        if (!std.mem.eql(u8, J.str(found), sha)) return error.DeploymentRevisionMismatch;
    }
    try examples(page, base);
    std.debug.print("PASS: inline workspace, walkthrough, DOM inspector, stable navigation at {any}px, basics, charts, diagrams, downloads and shared startup ({s})\n", .{ Header.widths, browser.version });
}
