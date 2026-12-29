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

fn workspace(page: *J.Page) !void {
    try page.wait("!!window.workspace && !!document.querySelector('#task-title')");
    _ = try page.eval("window.originalInput = document.querySelector('#task-title'); void 0");
    try page.css("#task-title").fill("Check retained input");
    try page.wait(
        \\document.activeElement === window.originalInput &&
        \\document.querySelector('#task-title') === window.originalInput &&
        \\document.querySelector('#tasks tbody').innerText.includes('Check retained input')
    );
    const theme = J.str(try page.eval("document.documentElement.dataset.theme"));
    try page.css(".theme-toggle").click();
    try page.wait(try page.a.print("document.documentElement.dataset.theme !== {s}", .{try J.json(page.a, theme)}));
    try page.reload();
    try page.wait("document.querySelector('#task-title')?.value === 'Check retained input'");
    _ = try page.command("Emulation.setDeviceMetricsOverride", .{ .width = 390, .height = 844, .deviceScaleFactor = 1, .mobile = true });
    try page.wait("innerWidth === 390 && document.documentElement.scrollWidth <= innerWidth");
    _ = try page.command("Emulation.clearDeviceMetricsOverride", .{});
}

fn examples(page: *J.Page, base: Text) !void {
    try workspace(page);
    try visit(page, base, "basics.html");
    try page.css("#name").fill("Zig");
    try page.wait("document.querySelector('#greeting').textContent === 'Zig'");
    try page.role(.{ .role = "button", .name = "Increment" }).click();
    try page.wait("document.querySelector('.counter output').textContent === '1'");
    try visit(page, base, "charts.html");
    try page.css("#chart-data").fill("12, -8, 4");
    try page.role(.{ .role = "button", .name = "Update charts" }).click();
    try page.wait("document.querySelectorAll('.chart-bar').length === 3 && document.querySelectorAll('tbody tr').length === 3");
    try visit(page, base, "diagrams.html");
    try page.css("#flow-source").fill("flowchart LR\n Read[Input] --> Draw[Published SVG]");
    try page.role(.{ .role = "button", .name = "Render flowchart" }).click();
    try page.wait("document.querySelectorAll('#app svg').length === 2 && document.querySelector('#app svg').textContent.includes('Published SVG')");
    try download(page, .{ .selector = "[data-download='0']", .filename = "flowchart.svg", .contains = "Published SVG" });
    try visit(page, base, "source.html");
    try download(page, .{ .selector = "a[download][href='source/workspace.zig']", .filename = "workspace.zig", .contains = "@import(\"zg_gui\")" });
    try visit(page, base, "startup.html");
    try page.css("#name").fill("Manifest");
    try page.wait("document.querySelector('#greeting').textContent === 'Manifest'");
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
    std.debug.print("PASS: workspace, mobile layout, basics, charts, diagrams, downloads and shared startup ({s})\n", .{browser.version});
}
