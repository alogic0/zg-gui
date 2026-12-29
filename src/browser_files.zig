//! Stateless admission and completion rules for bounded text files.
//! The host retains FileReader, DOM, Blob and timer handles.
const std = @import("std");

pub const Files = struct {
    pub const max_bytes = 256 * 1024;
    pub const max_controls = 16;
    pub const max_urls = 8;

    pub const Event = enum(u32) {
        declarations,
        reconcile,
        select,
        loaded,
        invalid_encoding,
        failed,
        prepare,
        encoded,
    };
    pub const Command = enum(u32) {
        reject,
        accept,
        ignore,
        cancel,
        read,
        decode,
        encode,
        download,
        too_large,
        invalid_utf8,
        read_failed,
    };

    pub const Observation = struct {
        event: Event,
        /// Total declarations, selected files or outstanding download URLs.
        count: u32 = 0,
        /// A File.size can exceed the range of a Wasm u32. For prepare this
        /// is the UTF-16 length, a lower bound on the encoded byte count.
        bytes: f64 = 0,
        limit: u32 = max_bytes,
        owned: bool = true,
        /// Same declaration and, for completions, the same reader.
        current: bool = true,
        modified: bool = false,
        missing_source: bool = false,
    };

    pub fn decide(o: Observation) Command {
        if (o.limit == 0 or o.limit > max_bytes) return .reject;
        switch (o.event) {
            .declarations => return if (o.count <= max_controls) .accept else .reject,
            .reconcile => return if (o.current and o.owned) .accept else .cancel,
            else => {},
        }
        if (!o.owned or !o.current) return .ignore;
        switch (o.event) {
            .select => {
                if (o.count == 0) return .cancel;
                if (o.count != 1) return .read_failed;
            },
            .prepare, .encoded => {
                if (o.modified) return .ignore;
                if (o.missing_source) return .read_failed;
            },
            .invalid_encoding => return .invalid_utf8,
            .failed => return .read_failed,
            .loaded => {},
            .declarations, .reconcile => unreachable,
        }
        if (!std.math.isFinite(o.bytes) or o.bytes < 0 or @trunc(o.bytes) != o.bytes) return .read_failed;
        if (o.bytes > @as(f64, @floatFromInt(o.limit))) return .too_large;
        return switch (o.event) {
            .select => .read,
            .loaded => .decode,
            .prepare => if (o.count < max_urls) .encode else .read_failed,
            .encoded => if (o.count < max_urls) .download else .read_failed,
            else => unreachable,
        };
    }

    pub fn fromWire(o: struct { event: u32, flags: u32, count: u32, bytes: f64, limit: u32 }) i32 {
        if (o.flags > 15) return -1;
        return @intCast(@backingInt(decide(.{
            .event = std.enums.fromInt(Event, o.event) orelse return -1,
            .count = o.count,
            .bytes = o.bytes,
            .limit = o.limit,
            .owned = o.flags & 1 != 0,
            .current = o.flags & 2 != 0,
            .modified = o.flags & 4 != 0,
            .missing_source = o.flags & 8 != 0,
        })));
    }
};

test "file declarations enforce control and byte bounds before reconciliation" {
    const decide = Files.decide;
    const expect = std.testing.expect;
    try expect(decide(.{ .event = .declarations, .count = 16, .limit = 262144 }) == .accept);
    try expect(decide(.{ .event = .declarations, .count = 17 }) == .reject);
    try expect(decide(.{ .event = .declarations, .limit = 0 }) == .reject);
    try expect(decide(.{ .event = .declarations, .limit = 262145 }) == .reject);
    try expect(decide(.{ .event = .reconcile }) == .accept);
    try expect(decide(.{ .event = .reconcile, .current = false }) == .cancel);
    try expect(decide(.{ .event = .reconcile, .owned = false }) == .cancel);
}

test "file selection and read completion preserve byte limits without narrowing sizes" {
    const decide = Files.decide;
    const expect = std.testing.expect;
    try expect(decide(.{ .event = .select }) == .cancel);
    try expect(decide(.{ .event = .select, .count = 2 }) == .read_failed);
    try expect(decide(.{ .event = .select, .count = 1, .bytes = 0 }) == .read);
    try expect(decide(.{ .event = .select, .count = 1, .bytes = 4, .limit = 4 }) == .read);
    try expect(decide(.{ .event = .select, .count = 1, .bytes = 4294967297 }) == .too_large);
    try expect(decide(.{ .event = .loaded, .bytes = 4, .limit = 4 }) == .decode);
    try expect(decide(.{ .event = .loaded, .bytes = 5, .limit = 4 }) == .too_large);
    for ([_]f64{ -1, 0.5, std.math.inf(f64), std.math.nan(f64) }) |bad|
        try expect(decide(.{ .event = .select, .count = 1, .bytes = bad }) == .read_failed);
    try expect(decide(.{ .event = .invalid_encoding }) == .invalid_utf8);
    try expect(decide(.{ .event = .failed }) == .read_failed);
    for ([_]Files.Event{ .loaded, .failed, .invalid_encoding }) |event| {
        try expect(decide(.{ .event = event, .owned = false }) == .ignore);
        try expect(decide(.{ .event = event, .current = false }) == .ignore);
    }
}

test "downloads check the allocation bound, encoded bytes, ownership and temporary URL slots" {
    const decide = Files.decide;
    const expect = std.testing.expect;
    try expect(decide(.{ .event = .prepare, .count = 7, .bytes = 2, .limit = 3 }) == .encode);
    try expect(decide(.{ .event = .encoded, .count = 7, .bytes = 3, .limit = 3 }) == .download);
    for ([_]Files.Event{ .prepare, .encoded }) |event| {
        try expect(decide(.{ .event = event, .count = 8 }) == .read_failed);
        try expect(decide(.{ .event = event, .bytes = 4, .limit = 3 }) == .too_large);
        try expect(decide(.{ .event = event, .modified = true }) == .ignore);
        try expect(decide(.{ .event = event, .missing_source = true }) == .read_failed);
        try expect(decide(.{ .event = event, .owned = false }) == .ignore);
    }
}

test "file operation wire tags reject unknown flags, events and unbounded declarations" {
    const wire = Files.fromWire;
    const expect = std.testing.expect;
    try expect(wire(.{ .event = 99, .flags = 3, .count = 1, .bytes = 1, .limit = 8 }) == -1);
    try expect(wire(.{ .event = 2, .flags = 16, .count = 1, .bytes = 1, .limit = 8 }) == -1);
    try expect(wire(.{ .event = 2, .flags = 3, .count = 1, .bytes = 1, .limit = 0 }) == @backingInt(Files.Command.reject));
    try expect(wire(.{ .event = 2, .flags = 3, .count = 1, .bytes = 1, .limit = 8 }) == @backingInt(Files.Command.read));
}
