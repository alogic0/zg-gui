//! Browser-local calendar observations and strict datetime-local editing.
const std = @import("std");

pub const DateTime = struct {
    year: i32,
    month: i32,
    day: i32,
    hour: i32,
    minute: i32,
    second: i32 = 0,
    millisecond: i32 = 0,

    pub const Mode = enum(u32) { field, instant, label, dated_label };
    pub const Observation = struct {
        mode: Mode,
        value: []const u8,
        local: DateTime,
        /// Browser getTimezoneOffset() at the observed instant, UTC minus local.
        offset_minutes: i32,
    };

    const Invalid = error{InvalidDateTime};
    pub const max_output_bytes = 24;

    fn monthLength(self: DateTime) i32 {
        return std.time.epoch.getDaysInMonth(@intCast(self.year), @fromBackingInt(@intCast(self.month)));
    }

    fn valid(self: DateTime) bool {
        return self.year >= 1 and self.year <= 9999 and self.month >= 1 and self.month <= 12 and
            self.day >= 1 and self.day <= self.monthLength() and self.hour >= 0 and self.hour < 24 and
            self.minute >= 0 and self.minute < 60 and self.second >= 0 and self.second < 60 and
            self.millisecond >= 0 and self.millisecond < 1000;
    }

    // Fixed-width components only, at most four ASCII digits.
    fn number(bytes: []const u8) Invalid!i32 {
        var n: i32 = 0;
        for (bytes) |byte| {
            if (!std.ascii.isDigit(byte)) return error.InvalidDateTime;
            n = n * 10 + (byte - '0');
        }
        return n;
    }

    /// Parse YYYY-MM-DDTHH:mm with optional seconds and 1–3 decimal places.
    pub fn parseLocal(value: []const u8) Invalid!DateTime {
        if (value.len != 16 and value.len != 19 and (value.len < 21 or value.len > 23)) return error.InvalidDateTime;
        if (value[4] != '-' or value[7] != '-' or value[10] != 'T' or value[13] != ':' or
            (value.len > 16 and value[16] != ':') or (value.len > 19 and value[19] != '.')) return error.InvalidDateTime;
        const result = DateTime{
            .year = try number(value[0..4]),
            .month = try number(value[5..7]),
            .day = try number(value[8..10]),
            .hour = try number(value[11..13]),
            .minute = try number(value[14..16]),
            .second = if (value.len > 16) try number(value[17..19]) else 0,
            .millisecond = if (value.len > 19) (try number(value[20..])) * @as(i32, switch (value.len) {
                21 => 100,
                22 => 10,
                else => 1,
            }) else 0,
        };
        if (!result.valid()) return error.InvalidDateTime;
        return result;
    }

    // Reject impossible calendar dates even when Date normalizes them.
    fn validInstant(value: []const u8) bool {
        const body = if (std.mem.endsWith(u8, value, "Z")) value[0 .. value.len - 1] else blk: {
            if (value.len < 6) return false;
            const suffix = value[value.len - 6 ..];
            if ((suffix[0] != '+' and suffix[0] != '-') or suffix[3] != ':') return false;
            if ((number(suffix[1..3]) catch return false) >= 24 or (number(suffix[4..]) catch return false) >= 60) return false;
            break :blk value[0 .. value.len - 6];
        };
        // Server instants may include microseconds or nanoseconds. Date
        // exposes only milliseconds. Validate all additional digits before
        // accepting the browser's observation at its available precision.
        if (body.len > 29) return false;
        if (body.len > 23) {
            for (body[23..]) |byte| if (!std.ascii.isDigit(byte)) return false;
        }
        _ = parseLocal(body[0..@min(body.len, 23)]) catch return false;
        return true;
    }

    // An offset smaller than one day can cross only one calendar boundary.
    fn utc(self: DateTime, offset: i32) Invalid!DateTime {
        var result = self;
        const minutes = self.hour * 60 + self.minute + offset;
        result.hour = @divTrunc(@mod(minutes, 1440), 60);
        result.minute = @mod(minutes, 60);
        result.day += @divFloor(minutes, 1440);
        if (result.day == 0) {
            result.month -= 1;
            if (result.month == 0) {
                result.year -= 1;
                if (result.year == 0) return error.InvalidDateTime;
                result.month = 12;
            }
            result.day = result.monthLength();
        } else if (result.day > result.monthLength()) {
            result.day = 1;
            result.month += 1;
            if (result.month == 13) {
                result.year += 1;
                if (result.year > 9999) return error.InvalidDateTime;
                result.month = 1;
            }
        }
        return result;
    }

    fn digits(dest: []u8, value: i32) void {
        var n: u32 = @intCast(value);
        for (0..dest.len) |i| {
            dest[dest.len - 1 - i] = '0' + @as(u8, @intCast(n % 10));
            n /= 10;
        }
    }

    fn iso(self: DateTime, dest: *[max_output_bytes]u8, instant: bool) []const u8 {
        dest.* = "0000-00-00T00:00:00.000Z".*;
        digits(dest[0..4], self.year);
        digits(dest[5..7], self.month);
        digits(dest[8..10], self.day);
        digits(dest[11..13], self.hour);
        digits(dest[14..16], self.minute);
        digits(dest[17..19], self.second);
        digits(dest[20..23], self.millisecond);
        return if (instant) dest else dest[0..23];
    }

    fn label(self: DateTime, dest: *[max_output_bytes]u8, dated: bool) []const u8 {
        dest[0..10].* = "00/00/0000".*;
        digits(dest[0..2], self.month);
        digits(dest[3..5], self.day);
        if (dated) digits(dest[6..10], self.year);
        const start: usize = if (dated) 10 else 5;
        const clock = dest[start..][0..10];
        clock.* = ", 00:00 AM".*;
        digits(clock[2..4], if (@mod(self.hour, 12) == 0) 12 else @mod(self.hour, 12));
        digits(clock[5..7], self.minute);
        if (self.hour >= 12) clock[8] = 'P';
        return dest[0 .. start + clock.len];
    }

    fn format(input: Observation, scratch: *[max_output_bytes]u8) ?[]const u8 {
        const local = input.local;
        const observed = local.valid() and input.offset_minutes > -1440 and input.offset_minutes < 1440;
        if (input.mode == .instant) {
            if (input.value.len == 0) return "";
            const requested = parseLocal(input.value) catch return "invalid-local-time";
            // A gap shifts the observed wall time. A fold retains the fields,
            // so the offset selected by the browser identifies the occurrence.
            if (!observed or !std.meta.eql(requested, local)) return "invalid-local-time";
            const instant = local.utc(input.offset_minutes) catch return "invalid-local-time";
            return instant.iso(scratch, true);
        }
        if (!observed or !validInstant(input.value)) return switch (input.mode) {
            .field => "",
            .label => null,
            .dated_label => "n/a",
            .instant => unreachable,
        };
        return if (input.mode == .field) local.iso(scratch, false) else local.label(scratch, input.mode == .dated_label);
    }

    /// Write only a complete result. The output may overlap the input.
    /// A null result means preserve the original text.
    pub fn project(input: Observation, output: []u8) error{NoSpaceLeft}!?[]const u8 {
        var scratch: [max_output_bytes]u8 = undefined;
        const result = format(input, &scratch) orelse return null;
        if (output.len < result.len) return error.NoSpaceLeft;
        @memcpy(output[0..result.len], result);
        return output[0..result.len];
    }

    /// Length convention for the synchronous host. -1 preserves the input.
    pub fn render(input: Observation, output: []u8) error{NoSpaceLeft}!i32 {
        return @intCast((try project(input, output) orelse return -1).len);
    }
};

test "strict local calendar accepts leap days and preserves millisecond precision" {
    const parse = DateTime.parseLocal;
    try std.testing.expectEqual(0, (try parse("2000-02-29T00:00")).second);
    try std.testing.expectEqual(59, (try parse("2024-02-29T23:59:59")).second);
    try std.testing.expectEqual(100, (try parse("2024-02-29T23:59:59.1")).millisecond);
    try std.testing.expectEqual(10, (try parse("2024-02-29T23:59:59.01")).millisecond);
    try std.testing.expectEqual(1, (try parse("2024-02-29T23:59:59.001")).millisecond);
    for ([_][]const u8{
        "",                    "2026-01-01",               "2100-02-29T12:00",         "0000-01-01T00:00", "2026-04-31T13:02",
        "2026-13-01T12:00",    "2026-00-01T12:00",         "2026-01-00T12:00",         "2026-01-01T24:00", "2026-01-01T00:60",
        "2026-01-01T00:00:60", "2026-01-01T00:00:00.",     "2026-01-01T00:00:00.1234", "2026-01-01 00:00", "2026-01-01T12:00Z",
        "2026-01-01T0x:00",    "2026-01-01T00:00:00.\xff",
    }) |bad| try std.testing.expectError(error.InvalidDateTime, parse(bad));
}

test "submission detects gaps and uses the observed offset for each folded hour" {
    var out: [DateTime.max_output_bytes]u8 = undefined;
    var request = DateTime.Observation{
        .mode = .instant,
        .value = "2026-03-08T02:30",
        .local = try DateTime.parseLocal("2026-03-08T03:30"),
        .offset_minutes = 300,
    };
    try std.testing.expectEqualStrings("invalid-local-time", (try DateTime.project(request, &out)).?);
    request.value = "2026-11-01T01:30:00.5";
    request.local = try DateTime.parseLocal(request.value);
    try std.testing.expectEqualStrings("2026-11-01T06:30:00.500Z", (try DateTime.project(request, &out)).?);
    request.offset_minutes = 360;
    try std.testing.expectEqualStrings("2026-11-01T07:30:00.500Z", (try DateTime.project(request, &out)).?);
    request.offset_minutes = std.math.maxInt(i32);
    try std.testing.expectEqualStrings("invalid-local-time", (try DateTime.project(request, &out)).?);
    request.value = "";
    try std.testing.expectEqual(0, try DateTime.render(request, &out));
}

test "date conversion crosses leap days and year boundaries and permits overlapping buffers" {
    const Case = struct { local: []const u8, offset: i32, expected: []const u8 };
    for ([_]Case{
        .{ .local = "2024-03-01T00:01", .offset = -345, .expected = "2024-02-29T18:16:00.000Z" },
        .{ .local = "2025-01-01T00:00", .offset = -60, .expected = "2024-12-31T23:00:00.000Z" },
        .{ .local = "2026-12-31T23:59", .offset = 330, .expected = "2027-01-01T05:29:00.000Z" },
        .{ .local = "9999-12-31T23:59", .offset = 60, .expected = "invalid-local-time" },
        .{ .local = "0001-01-01T00:00", .offset = -60, .expected = "invalid-local-time" },
    }) |case| {
        var out: [DateTime.max_output_bytes]u8 = undefined;
        @memcpy(out[0..case.local.len], case.local);
        const result = try DateTime.project(.{
            .mode = .instant,
            .value = out[0..case.local.len],
            .local = try DateTime.parseLocal(case.local),
            .offset_minutes = case.offset,
        }, &out);
        try std.testing.expectEqualStrings(case.expected, result.?);
    }
}

test "local fields and 12-hour labels validate dates and preserve invalid input fallbacks" {
    var out: [DateTime.max_output_bytes]u8 = @splat('!');
    var request = DateTime.Observation{
        .mode = .field,
        .value = "2026-09-14T05:34:56.123Z",
        .local = try DateTime.parseLocal("2026-09-14T00:34:56.123"),
        .offset_minutes = 300,
    };
    try std.testing.expectError(error.NoSpaceLeft, DateTime.project(request, out[0..22]));
    try std.testing.expectEqualStrings("!!!!!!!!!!!!!!!!!!!!!!!!", &out);
    try std.testing.expectEqualStrings("2026-09-14T00:34:56.123", (try DateTime.project(request, &out)).?);
    request.value = "2026-09-14T05:34:56.123456Z";
    try std.testing.expectEqualStrings("2026-09-14T00:34:56.123", (try DateTime.project(request, &out)).?);
    request.value = "2026-09-14T05:34:56.123456789Z";
    request.mode = .label;
    try std.testing.expectEqualStrings("09/14, 12:34 AM", (try DateTime.project(request, &out)).?);
    request.mode = .dated_label;
    request.value = "2026-09-14T12:34:56.123-05:00";
    request.local.hour = 12;
    try std.testing.expectEqualStrings("09/14/2026, 12:34 PM", (try DateTime.project(request, &out)).?);
    request.local.hour = 23;
    try std.testing.expectEqualStrings("09/14/2026, 11:34 PM", (try DateTime.project(request, &out)).?);
    for ([_][]const u8{ "", "plain", "2026-02-30T00:00Z", "2026-01-01T00:00+24:00", "2026-01-01T00:00-00:60", "2026-01-01T00:00:00.0000aZ", "2026-01-01T00:00:00.1234567890Z" }) |bad| {
        request.value = bad;
        try std.testing.expectEqualStrings("n/a", (try DateTime.project(request, &out)).?);
    }
    request.mode = .label;
    try std.testing.expectEqual(-1, try DateTime.render(request, &out));
    request.mode = .field;
    try std.testing.expectEqual(0, try DateTime.render(request, &out));
    request.value = "2026-09-14T05:34:56.123Z";
    request.local.month = std.math.minInt(i32);
    try std.testing.expectEqual(0, try DateTime.render(request, &out));
}
