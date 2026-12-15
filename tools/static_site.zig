//! Assemble a static directory. Source files are read once, including when
//! hashing binary assets. No generated path is exposed until the tree is ready.
const std = @import("std");
const Io = std.Io;
const Sha256 = std.crypto.hash.sha2.Sha256;
const Revision = [Sha256.digest_length * 2]u8;
const marker = "@assets@/";
const block_size = 32 * 1024;
const Kind = enum { asset, page, file };
const Entry = struct {
    kind: Kind,
    path: []const u8,
    source: []const u8,

    fn lessThan(_: void, a: Entry, b: Entry) bool {
        return std.mem.lessThan(u8, a.path, b.path);
    }
};

const PathIndex = std.StringHashMapUnmanaged(struct { path: []const u8, directory: bool });

fn validSegment(segment: []const u8) bool {
    if (segment.len == 0 or segment[segment.len - 1] == '.') return false;
    for (segment) |c| {
        if (!std.ascii.isAlphanumeric(c) and std.mem.indexOfScalar(u8, "-._~", c) == null) return false;
    }
    // Device names remain reserved on Windows even with an extension.
    const stem = std.mem.sliceTo(segment, '.');
    for ([_][]const u8{ "con", "prn", "aux", "nul" }) |device|
        if (std.mem.eql(u8, stem, device)) return false;
    if (stem.len == 4 and (std.mem.eql(u8, stem[0..3], "com") or std.mem.eql(u8, stem[0..3], "lpt")) and
        stem[3] >= '1' and stem[3] <= '9') return false;
    return true;
}

fn register(arena: std.mem.Allocator, index: *PathIndex, entry: Entry) !void {
    const lower = try std.ascii.allocLowerString(arena, entry.path);
    var segments = std.mem.splitScalar(u8, lower, '/');
    var start: usize = 0;
    while (segments.next()) |segment| {
        if (!validSegment(segment)) return error.InvalidDestination;
        if (entry.kind != .asset and start == 0 and std.mem.eql(u8, segment, "assets")) return error.ReservedDestination;
        const end = start + segment.len;
        const directory = end != lower.len;
        const result = try index.getOrPut(arena, lower[0..end]);
        if (result.found_existing) {
            const previous = result.value_ptr.*;
            if (!previous.directory or !directory or !std.mem.eql(u8, previous.path, entry.path[0..end]))
                return error.DestinationConflict;
        } else result.value_ptr.* = .{ .path = entry.path[0..end], .directory = directory };
        start = end + 1;
    }
}

fn plan(arena: std.mem.Allocator, args: []const []const u8) ![]Entry {
    if (args.len % 3 != 0) return error.ExpectedDestinationAndSource;
    const entries = try arena.alloc(Entry, args.len / 3);
    var assets: PathIndex = .empty;
    var stable: PathIndex = .empty;
    for (entries, 0..) |*entry, i| {
        const group = args[i * 3 ..][0..3];
        const flag = std.mem.cutPrefix(u8, group[0], "--") orelse return error.InvalidFlag;
        const kind = std.meta.stringToEnum(Kind, flag) orelse return error.InvalidFlag;
        if (group[2].len == 0) return error.EmptySource;
        entry.* = .{ .kind = kind, .path = group[1], .source = group[2] };
        try register(arena, if (kind == .asset) &assets else &stable, entry.*);
    }
    if (assets.count() == 0) return error.MissingAsset;
    std.mem.sortUnstable(Entry, entries, {}, Entry.lessThan);
    return entries;
}

const Digest = struct {
    hash: Sha256 = Sha256.init(.{}),
    remaining: u64 = std.math.maxInt(u64) / 8,

    fn length(self: *Digest, n: u64) !void {
        var encoded: [8]u8 = undefined;
        if (self.remaining < encoded.len or n > self.remaining - encoded.len) return error.AssetSetTooLarge;
        self.remaining -= encoded.len + n;
        std.mem.writeInt(u64, &encoded, n, .little);
        self.hash.update(&encoded);
    }
};

const Page = struct { depth: usize, revision: *const Revision };

fn renderPage(in: *Io.Reader, out: *Io.Writer, page: Page) !void {
    while (true) {
        _ = in.streamDelimiter(out, marker[0]) catch |err| switch (err) {
            error.EndOfStream => return,
            else => return err,
        };
        const prefix = in.peek(marker.len) catch |err| switch (err) {
            error.EndOfStream => return out.writeAll(in.buffered()),
            else => return err,
        };
        if (std.mem.eql(u8, prefix, marker)) {
            in.toss(marker.len);
            try out.splatBytesAll("../", page.depth);
            try out.print("assets/{s}/", .{page.revision});
        } else {
            in.toss(1);
            try out.writeByte(marker[0]);
        }
    }
}

const Operation = union(Kind) { asset: *Digest, page: *const Revision, file };

fn emit(io: Io, dirs: struct { source: Io.Dir, output: Io.Dir }, entry: Entry, op: Operation) !void {
    const input = try dirs.source.openFile(io, entry.source, .{});
    defer input.close(io);
    const stat = try input.stat(io);
    if (stat.kind != .file) return error.ExpectedRegularFile;

    if (std.fs.path.dirname(entry.path)) |parent| try dirs.output.createDirPath(io, parent);
    const output = try dirs.output.createFile(io, entry.path, .{ .exclusive = true });
    defer output.close(io);
    var buffer: [block_size]u8 = undefined;
    if (op == .page) {
        var reader = input.reader(io, &buffer);
        var write_buffer: [8192]u8 = undefined;
        var writer = output.writer(io, &write_buffer);
        try renderPage(&reader.interface, &writer.interface, .{
            .depth = std.mem.countScalar(u8, entry.path, '/'),
            .revision = op.page,
        });
        return writer.interface.flush();
    }
    if (op == .asset) {
        try op.asset.length(entry.path.len);
        op.asset.hash.update(entry.path);
        try op.asset.length(stat.size);
    }
    var remaining = stat.size;
    while (true) {
        const n = input.readStreaming(io, &.{&buffer}) catch |err| switch (err) {
            error.EndOfStream => break,
            else => return err,
        };
        if (n > remaining) return error.SourceSizeChanged;
        remaining -= n;
        if (op == .asset) op.asset.hash.update(buffer[0..n]);
        try output.writeStreamingAll(io, buffer[0..n]);
    }
    if (remaining != 0) return error.SourceSizeChanged;
}

fn assemble(io: Io, dirs: struct { source: Io.Dir, stage: Io.Dir }, entries: []const Entry) !Revision {
    var digest: Digest = .{};
    {
        var payload = try dirs.stage.createDirPathOpen(io, "assets/pending", .{});
        defer payload.close(io);
        for (entries) |entry| if (entry.kind == .asset) {
            try emit(io, .{ .source = dirs.source, .output = payload }, entry, .{ .asset = &digest });
        };
    }
    const revision = std.fmt.bytesToHex(digest.hash.finalResult(), .lower);
    const versioned = "assets/".* ++ revision;
    try dirs.stage.rename("assets/pending", dirs.stage, &versioned, io);
    for (entries) |entry| {
        const op: Operation = switch (entry.kind) {
            .asset => continue,
            .page => .{ .page = &revision },
            .file => .file,
        };
        try emit(io, .{ .source = dirs.source, .output = dirs.stage }, entry, op);
    }
    return revision;
}

fn publish(allocator: std.mem.Allocator, io: Io, dir: Io.Dir, args: []const []const u8) !Revision {
    if (args.len == 0) return error.MissingOutput;
    const leaf = std.fs.path.basename(args[0]);
    if (leaf.len == 0 or std.mem.eql(u8, leaf, ".") or std.mem.eql(u8, leaf, "..")) return error.InvalidOutput;
    var scratch = std.heap.ArenaAllocator.init(allocator);
    defer scratch.deinit();
    const entries = try plan(scratch.allocator(), args[1..]);
    const parent_path = std.fs.path.dirname(args[0]) orelse ".";
    var parent = try dir.createDirPathOpen(io, parent_path, .{});
    defer parent.close(io);
    if (parent.openDir(io, leaf, .{ .iterate = true, .follow_symlinks = false })) |existing| {
        defer existing.close(io);
        var it = existing.iterate();
        if (try it.next(io) != null) return error.OutputNotEmpty;
    } else |err| if (err != error.FileNotFound) return err;

    var nonce: [16]u8 = undefined;
    io.random(&nonce);
    const temporary = ".zg-site-".* ++ std.fmt.bytesToHex(nonce, .lower);
    try parent.createDir(io, &temporary, .default_dir);
    errdefer parent.deleteTree(io, &temporary) catch {};
    const revision = blk: {
        var stage = try parent.openDir(io, &temporary, .{});
        defer stage.close(io);
        break :blk try assemble(io, .{ .source = dir, .stage = stage }, entries);
    };
    // Some filesystems cannot rename over a pre-created empty directory.
    parent.deleteDir(io, leaf) catch |err| if (err != error.FileNotFound) return err;
    try parent.renamePreserve(&temporary, parent, leaf, io);
    return revision;
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    _ = publish(init.gpa, init.io, Io.Dir.cwd(), args[1..]) catch |err| {
        std.debug.print("zg-site failed ({s})\nUsage: zg-site OUTPUT_DIR (--asset|--page|--file RELATIVE_PATH SOURCE_FILE)...\n", .{@errorName(err)});
        return err;
    };
}

const testing = std.testing;

fn expectFile(dir: Io.Dir, path: []const u8, expected: []const u8) !void {
    const contents = try dir.readFileAlloc(testing.io, path, testing.allocator, .limited(expected.len + 1));
    defer testing.allocator.free(contents);
    try testing.expectEqualSlices(u8, expected, contents);
}

test "binary asset framing matches a known SHA-256, pages use their depth and stable files stay exact" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const data = "ABC\x00\xff";
    const html = "<link href=\"@assets@/x.css\">@assets@/";
    try tmp.dir.writeFile(io, .{ .sub_path = "data", .data = data });
    try tmp.dir.writeFile(io, .{ .sub_path = "page", .data = html });
    try tmp.dir.writeFile(io, .{ .sub_path = "empty", .data = "" });
    try tmp.dir.createDir(io, "site", .default_dir);
    const revision = try publish(testing.allocator, io, tmp.dir, &.{
        "site",
        "--page",
        "index.html",
        "page",
        "--file",
        "raw.txt",
        "page",
        "--asset",
        "x.css",
        "data",
        "--page",
        "docs/en/index.html",
        "page",
        "--file",
        ".nojekyll",
        "empty",
    });
    const expected = "22da28c7787857a156b520d8cfc804fdd563d63d7296036625b6c305461c7fe4";
    try testing.expectEqualStrings(expected, &revision);
    const prefix = "assets/" ++ expected ++ "/";
    try expectFile(tmp.dir, "site/" ++ prefix ++ "x.css", data);
    try expectFile(tmp.dir, "site/index.html", "<link href=\"" ++ prefix ++ "x.css\">" ++ prefix);
    try expectFile(tmp.dir, "site/docs/en/index.html", "<link href=\"../../" ++ prefix ++ "x.css\">../../" ++ prefix);
    try expectFile(tmp.dir, "site/raw.txt", html);
    try expectFile(tmp.dir, "site/.nojekyll", "");
}

test "asset revision follows paths and bytes, independent of argument order and stable files" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var bytes: [block_size + 17]u8 = @splat(0xff);
    bytes[32] = 0;
    try tmp.dir.writeFile(io, .{ .sub_path = "large", .data = &bytes });
    try tmp.dir.writeFile(io, .{ .sub_path = "small", .data = "123" });
    const first = try publish(testing.allocator, io, tmp.dir, &.{
        "out/first", "--asset", "js/z.js", "small", "--file", "data.txt", "small", "--asset", "a/b", "large",
    });
    const path = "out/first/assets/".* ++ first ++ "/a/b".*;
    try expectFile(tmp.dir, &path, &bytes);
    const reordered = try publish(testing.allocator, io, tmp.dir, &.{
        "out/reordered", "--asset", "a/b", "large", "--asset", "js/z.js", "small",
    });
    try testing.expectEqualStrings(&first, &reordered);
    const renamed = try publish(testing.allocator, io, tmp.dir, &.{
        "out/renamed", "--asset", "a/c", "large", "--asset", "js/z.js", "small",
    });
    try testing.expect(!std.mem.eql(u8, &first, &renamed));
    // Both logical records concatenate to "js/z.js123" without length prefixes.
    try tmp.dir.writeFile(io, .{ .sub_path = "small", .data = "23" });
    const reframed = try publish(testing.allocator, io, tmp.dir, &.{
        "out/reframed", "--asset", "a/b", "large", "--asset", "js/z.js1", "small",
    });
    try testing.expect(!std.mem.eql(u8, &first, &reframed));
    try tmp.dir.writeFile(io, .{ .sub_path = "small", .data = "124" });
    const changed = try publish(testing.allocator, io, tmp.dir, &.{
        "out/changed", "--asset", "a/b", "large", "--asset", "js/z.js", "small",
    });
    try testing.expect(!std.mem.eql(u8, &first, &changed));
}

test "streaming page handles split, adjacent, escaped-looking and partial markers literally" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const pad: [block_size - 3]u8 = @splat('a');
    const input = pad ++ "@assets@/@assets@/@@assets@/a@b@assets@".*;
    try tmp.dir.writeFile(io, .{ .sub_path = "page", .data = &input });
    const revision = try publish(testing.allocator, io, tmp.dir, &.{
        "site", "--asset", "one", "page", "--page", "guide/a.html", "page",
    });
    const prefix = "../assets/".* ++ revision ++ "/".*;
    const expected = pad ++ prefix ++ prefix ++ "@".* ++ prefix ++ "a@b@assets@".*;
    try expectFile(tmp.dir, "site/guide/a.html", &expected);
}

test "invalid destinations, ambiguous prefixes and missing groups fail before publication" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const alloc = testing.allocator;
    const base = [_][]const u8{ "out", "--asset", "a/b", "never-read" };
    try testing.expectError(error.MissingAsset, publish(alloc, io, tmp.dir, &.{"out"}));
    try testing.expectError(error.MissingAsset, publish(alloc, io, tmp.dir, &.{ "out", "--page", "x", "input" }));
    try testing.expectError(error.ExpectedDestinationAndSource, publish(alloc, io, tmp.dir, &.{ "out", "--file", "x" }));
    try testing.expectError(error.InvalidFlag, publish(alloc, io, tmp.dir, &.{ "out", "--copy", "x", "input" }));
    for ([_][]const u8{ "", ".", "..", "a/../b", "a/./b", "a//b", "/a", "a/", "x\\y", "C:/x", "a.", "x#y", "a?b", "a%20", "NUL.txt", "com3" }) |path| {
        try testing.expectError(error.InvalidDestination, publish(alloc, io, tmp.dir, &.{ "out", "--asset", path, "input" }));
    }
    for ([_][]const u8{ "a", "a/b", "a/b/c", "A/c", "a/B" }) |path| {
        const args = base ++ [_][]const u8{ "--asset", path, "input" };
        try testing.expectError(error.DestinationConflict, publish(alloc, io, tmp.dir, &args));
    }
    try testing.expectError(error.ReservedDestination, publish(alloc, io, tmp.dir, &(base ++ [_][]const u8{ "--page", "ASSETS/x", "src" })));
    try testing.expectError(error.DestinationConflict, publish(alloc, io, tmp.dir, &(base ++ [_][]const u8{ "--page", "x", "src", "--file", "x", "other" })));
    var it = tmp.dir.iterate();
    try testing.expect(try it.next(io) == null);
}

test "missing input cleans staging, an existing output tree is preserved" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "input", .data = "data" });
    const args = [_][]const u8{ "out", "--asset", "path", "input", "--page", "index.html", "missing" };
    try testing.expectError(error.FileNotFound, publish(testing.allocator, io, tmp.dir, &args));
    var it = tmp.dir.iterate();
    try testing.expectEqualStrings("input", (try it.next(io)).?.name);
    try testing.expect(try it.next(io) == null);
    try tmp.dir.createDir(io, "out", .default_dir);
    try tmp.dir.writeFile(io, .{ .sub_path = "out/original", .data = "kept" });
    try testing.expectError(error.OutputNotEmpty, publish(testing.allocator, io, tmp.dir, &args));
    try expectFile(tmp.dir, "out/original", "kept");
}

fn checkPlan(allocator: std.mem.Allocator) !void {
    var scratch = std.heap.ArenaAllocator.init(allocator);
    defer scratch.deinit();
    _ = try plan(scratch.allocator(), &.{ "--page", "a/index.html", "source", "--asset", "a/file", "input" });
}

test "plan allocation failure and digest overflow are reported" {
    try testing.checkAllAllocationFailures(testing.allocator, checkPlan, .{});
    var digest = Digest{};
    try testing.expectError(error.AssetSetTooLarge, digest.length(std.math.maxInt(u64)));
}
