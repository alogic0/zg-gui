//! Example-only, read-only view of the workspace's last render buffer.
const std = @import("std");
const gui = @import("zg_gui");

const limit = 24;
const Op = enum { T, V, C, A, R, H, J, D, M, F };
const Command = struct { op: Op, node: u32 };
const Input = struct { mode: gui.patch.RenderMode, stream: []const u8 };

fn nodeId(field: []const u8) !u32 {
    for (field) |byte| if (!std.ascii.isDigit(byte)) return error.InvalidCommand;
    return std.fmt.parseUnsigned(u32, field, 10) catch error.InvalidCommand;
}

// Validate framing only. The host already handled payloads and target types.
// Only the opcode and node number survive parsing, never a slice of user data.
fn command(line: []const u8) !Command {
    if (std.mem.indexOfScalar(u8, line, '\r') != null) return error.InvalidCommand;
    var fields = std.mem.splitScalar(u8, line, '\t');
    const op = std.meta.stringToEnum(Op, fields.first()) orelse return error.InvalidCommand;
    const node = try nodeId(fields.next() orelse return error.InvalidCommand);
    const value = fields.next();
    switch (op) {
        .D => if (value != null) return error.InvalidCommand,
        .F => if (value) |target| {
            if (!std.mem.eql(u8, target, "nearest") and !std.mem.eql(u8, target, "end")) return error.InvalidCommand;
        },
        .T, .V, .H, .J => {
            const text = value orelse return error.InvalidCommand;
            if (text.len < 2 or text[0] != '"' or text[text.len - 1] != '"') return error.InvalidCommand;
        },
        .C => {
            const flag = value orelse return error.InvalidCommand;
            if (!std.mem.eql(u8, flag, "true") and !std.mem.eql(u8, flag, "false")) return error.InvalidCommand;
        },
        .A, .R => {
            if ((value orelse return error.InvalidCommand).len == 0) return error.InvalidCommand;
            if (op == .A and fields.next() == null) return error.InvalidCommand;
        },
        .M => {
            _ = try nodeId(value orelse return error.InvalidCommand);
            const placement = fields.next() orelse return error.InvalidCommand;
            _ = std.meta.stringToEnum(gui.patch.Placement, placement) orelse return error.InvalidCommand;
        },
    }
    if (fields.next() != null) return error.InvalidCommand;
    return .{ .op = op, .node = node };
}

pub fn summarize(input: Input, buffer: []u8) !u32 {
    if (input.stream.len > std.math.maxInt(u32)) return error.Overflow;
    var prefix: [limit]Command = undefined;
    var count: usize = 0;
    if (input.mode == .patch) {
        var bytes = input.stream;
        while (bytes.len != 0) {
            const line, const rest = std.mem.cutScalar(u8, bytes, '\n') orelse return error.InvalidCommand;
            const item = try command(line);
            if (count < limit) prefix[count] = item;
            count += 1;
            bytes = rest;
        }
    }
    var out = gui.html.Writer{ .buffer = buffer };
    out.print("{{\"mode\":\"{s}\",\"bytes\":{d},\"count\":{d},\"commands\":[", .{ @tagName(input.mode), input.stream.len, count });
    for (prefix[0..@min(limit, count)], 0..) |item, index| {
        if (index != 0) out.add(",");
        out.print("{{\"op\":\"{s}\",\"node\":{d}}}", .{ @tagName(item.op), item.node });
    }
    out.add("]}");
    if (out.failed) return error.NoSpaceLeft;
    return @intCast(out.len);
}

test "inspection keeps only kinds and decimal node IDs" {
    var buffer: [1024]u8 = undefined;
    const stream = "T\t20\t\"private\\ttext\"\nM\t2\t17\tbefore\nD\t4294967295\n";
    const length = try summarize(.{ .mode = .patch, .stream = stream }, &buffer);
    try std.testing.expectEqualStrings(std.fmt.comptimePrint(
        \\{{"mode":"patch","bytes":{d},"count":3,"commands":[{{"op":"T","node":20}},{{"op":"M","node":2}},{{"op":"D","node":4294967295}}]}}
    , .{stream.len}), buffer[0..length]);
    const empty = try summarize(.{ .mode = .patch, .stream = "" }, &buffer);
    try std.testing.expectEqualStrings(
        \\{"mode":"patch","bytes":0,"count":0,"commands":[]}
    , buffer[0..empty]);
}

test "inspection counts and validates beyond its bounded preview" {
    var buffer: [1024]u8 = undefined;
    const stream = comptime blk: {
        var bytes: []const u8 = "";
        for (0..24) |_| bytes = bytes ++ "A\t4294967295\thidden\t\n";
        break :blk bytes ++ "F\t1\tend\n";
    };
    const length = try summarize(.{ .mode = .patch, .stream = stream }, &buffer);
    const summary = buffer[0..length];
    try std.testing.expectEqual(24, std.mem.count(u8, summary, "\"op\":\"A\""));
    try std.testing.expect(std.mem.indexOf(u8, summary, "\"count\":25,") != null);
    try std.testing.expect(std.mem.indexOf(u8, summary, "\"op\":\"F\"") == null);
    try std.testing.expectError(error.InvalidCommand, summarize(.{ .mode = .patch, .stream = stream ++ "?\t3\n" }, &buffer));
    try std.testing.expectError(error.NoSpaceLeft, summarize(.{ .mode = .patch, .stream = stream }, buffer[0..20]));
}

test "inspection accepts each command shape and drops all payloads" {
    const stream = "T\t1\t\"private\"\nV\t2\t\"private\"\nC\t3\tfalse\nA\t4\tclass\tprivate\nR\t5\thidden\n" ++
        "H\t6\t\"<p>private</p>\"\nJ\t7\t\"private\"\nD\t8\nM\t9\t8\tafter\nF\t10\nF\t11\tnearest\nF\t12\tend\n";
    var buffer: [1024]u8 = undefined;
    const len = try summarize(.{ .mode = .patch, .stream = stream }, &buffer);
    const summary = buffer[0..len];
    try std.testing.expectEqual(12, std.mem.count(u8, summary, "\"op\":"));
    for ([_][]const u8{ "private", "false", "class", "hidden", "after", "nearest", "end" }) |payload| {
        try std.testing.expect(std.mem.indexOf(u8, summary, payload) == null);
    }
}

test "inspection rejects malformed commands and integer overflow" {
    var buffer: [1024]u8 = undefined;
    for ([_][]const u8{
        "\n",                        "D\t1",            "D\t\n",            "DD\t3\n",          "D\t+1\n",   "D\t1_2\n", "D\t4294967296\n",
        "D\t4\t5\n",                 "F\t4\tother\n",   "T\t1\tunquoted\n", "V\t2\t\"x\"\t3\n", "C\t1\t1\n", "R\t1\t\n", "A\t1\tfoo\n",
        "M\t1\t4294967296\tafter\n", "M\t1\t2\tnear\n",
    }) |stream| try std.testing.expectError(error.InvalidCommand, summarize(.{ .mode = .patch, .stream = stream }, &buffer));
}
