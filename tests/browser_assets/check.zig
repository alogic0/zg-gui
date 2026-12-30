const std = @import("std");
const testing = std.testing;

fn checkHost(root: std.Io.Dir, path: []const u8) !void {
    var dir = try root.openDir(testing.io, path, .{});
    defer dir.close(testing.io);
    try dir.access(testing.io, "dom.js", .{});
    try dir.access(testing.io, "worker-host.js", .{});
    try dir.access(testing.io, "projection-worker.js", .{});
    inline for (.{ "behavior.js", "behavior.wasm", "file-host.js", "interaction-host.js" }) |asset| {
        const expected = @embedFile(asset);
        const bytes = try dir.readFileAlloc(testing.io, asset, testing.allocator, .limited(expected.len + 1));
        defer testing.allocator.free(bytes);
        try testing.expectEqualSlices(u8, expected, bytes);
    }
}

test "both build helpers ship the generated protocol, shared Wasm and file adapter beside the DOM host" {
    var root = try std.Io.Dir.cwd().openDir(testing.io, @import("install").prefix, .{});
    defer root.close(testing.io);
    try checkHost(root, "web/gui");

    // Follow the nested page's current asset URL, ignoring any older revisions.
    const page = try root.readFileAlloc(testing.io, "site/guide/index.html", testing.allocator, .limited(128));
    defer testing.allocator.free(page);
    try testing.expect(std.mem.startsWith(u8, page, "../assets/"));
    try testing.expect(std.mem.endsWith(u8, page, "/gui/"));
    const path = try std.fs.path.join(testing.allocator, &.{ "site/guide", page });
    defer testing.allocator.free(path);
    try checkHost(root, path);
}
