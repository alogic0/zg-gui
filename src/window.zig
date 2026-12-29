const std = @import("std");

/// Declarative window configuration for virtual scrolling.
pub const Window = struct {
    item_height: u32,
    overscan: u32 = 3,

    pub const Input = struct {
        scroll_top: u32,
        viewport_height: u32,
        total_items: usize,
    };

    pub const PixelInput = struct {
        scroll_top: f64,
        viewport_height: f64,
        item_height: f64,
        total_items: u32,
        overscan: u32 = 3,
    };

    pub const Slice = struct {
        start_index: usize = 0,
        end_index: usize = 0,
        top_spacer: u32 = 0,
        bottom_spacer: u32 = 0,
        total_height: u32 = 0,

        pub fn count(self: Slice) usize {
            return self.end_index - self.start_index;
        }
    };

    pub const PixelSlice = struct {
        start_index: u32 = 0,
        end_index: u32 = 0,
        top_spacer: f64 = 0,
        bottom_spacer: f64 = 0,
        total_height: f64 = 0,
    };

    /// Return an empty slice if the list height cannot be represented.
    /// Use calculateChecked to distinguish overflow from an empty list.
    pub fn calculate(self: Window, input: Input) Slice {
        return self.calculateChecked(input) catch .{};
    }

    /// The checked integer interface conserves the full list height exactly.
    /// Every accepted coordinate and height fits exactly into f64.
    pub fn calculateChecked(self: Window, input: Input) error{Overflow}!Slice {
        if (self.item_height == 0) return .{};
        const pixels = try project(.{
            .scroll_top = @floatFromInt(input.scroll_top),
            .viewport_height = @floatFromInt(input.viewport_height),
            .item_height = @floatFromInt(self.item_height),
            .total_items = std.math.cast(u32, input.total_items) orelse return error.Overflow,
            .overscan = self.overscan,
        });
        return .{
            .start_index = pixels.start_index,
            .end_index = pixels.end_index,
            .top_spacer = @intFromFloat(pixels.top_spacer),
            .bottom_spacer = @intFromFloat(pixels.bottom_spacer),
            .total_height = @intFromFloat(pixels.total_height),
        };
    }

    /// Accept fractional CSS pixels and clamp elastic scrolling to the list.
    /// A zero viewport or a position beyond the end shows no rows.
    pub fn calculatePixels(input: PixelInput) error{ Overflow, InvalidGeometry }!PixelSlice {
        if (!std.math.isFinite(input.scroll_top) or !std.math.isFinite(input.viewport_height) or
            !std.math.isFinite(input.item_height) or input.viewport_height < 0 or input.item_height < 0)
            return error.InvalidGeometry;
        if (input.viewport_height > std.math.maxInt(u32) or input.item_height > std.math.maxInt(u32))
            return error.Overflow;
        return project(input);
    }

    // Decimal CSS dimensions can put an aligned edge just to either side
    // of a row boundary, e.g. (0.1 + 0.2) / 0.1 > 3.
    fn rowCoordinate(input: PixelInput, pixel: f64) f64 {
        const count: f64 = @floatFromInt(input.total_items);
        const position = @min(count, pixel / input.item_height);
        const nearest = @floor(position + 0.5);
        return if (std.math.approxEqRel(f64, position, nearest, 2 * std.math.floatEps(f64))) nearest else position;
    }

    fn project(input: PixelInput) error{Overflow}!PixelSlice {
        if (input.item_height == 0 or input.total_items == 0) return .{};
        const count_f: f64 = @floatFromInt(input.total_items);
        const total = count_f * input.item_height;
        if (total > std.math.maxInt(u32)) return error.Overflow;

        // Round the two viewport edges independently. A partial first row
        // can expose another row at the bottom even for whole-row heights.
        const top = @min(total, @max(0, input.scroll_top));
        const bottom = @min(total, top + input.viewport_height);
        const first: u32 = @intFromFloat(rowCoordinate(input, top));
        const end: u32 = @intFromFloat(@ceil(rowCoordinate(input, bottom)));
        const empty = input.viewport_height == 0 or first == input.total_items;
        const start_index = if (empty) first else first -| input.overscan;
        const end_index = if (empty) first else @min(input.total_items, @max(first + 1, end) +| input.overscan);
        return .{
            .start_index = start_index,
            .end_index = end_index,
            .top_spacer = @as(f64, @floatFromInt(start_index)) * input.item_height,
            .bottom_spacer = @as(f64, @floatFromInt(input.total_items - end_index)) * input.item_height,
            .total_height = total,
        };
    }
};

test "Window slice conserves total scroll height and bounds slice indices" {
    const w = Window{ .item_height = 40, .overscan = 5 };

    // At top of 10,000 item list
    const top = w.calculate(.{ .scroll_top = 0, .viewport_height = 800, .total_items = 10000 });
    try std.testing.expectEqual(@as(usize, 0), top.start_index);
    try std.testing.expectEqual(@as(usize, 25), top.end_index);
    try std.testing.expectEqual(@as(u32, 0), top.top_spacer);
    try std.testing.expectEqual(@as(u32, (10000 - 25) * 40), top.bottom_spacer);
    try std.testing.expectEqual(@as(u32, 400000), top.total_height);
    try std.testing.expectEqual(top.total_height, top.top_spacer + @as(u32, @intCast(top.count())) * 40 + top.bottom_spacer);

    // Scrolled into middle: scrollTop = 2000
    const mid = w.calculate(.{ .scroll_top = 2000, .viewport_height = 800, .total_items = 10000 });
    // visible_start = 50, visible_count = 20
    // start = 50 - 5 = 45
    // end = 50 + 20 + 5 = 75
    try std.testing.expectEqual(@as(usize, 45), mid.start_index);
    try std.testing.expectEqual(@as(usize, 75), mid.end_index);
    try std.testing.expectEqual(@as(usize, 30), mid.count());
    try std.testing.expectEqual(@as(u32, 45 * 40), mid.top_spacer);
    try std.testing.expectEqual(@as(u32, (10000 - 75) * 40), mid.bottom_spacer);
    try std.testing.expectEqual(mid.total_height, mid.top_spacer + @as(u32, @intCast(mid.count())) * 40 + mid.bottom_spacer);

    // Scrolled near bottom
    const bottom = w.calculate(.{ .scroll_top = 399500, .viewport_height = 800, .total_items = 10000 });
    try std.testing.expect(bottom.end_index == 10000);
    try std.testing.expectEqual(@as(u32, 0), bottom.bottom_spacer);
    try std.testing.expectEqual(bottom.total_height, bottom.top_spacer + @as(u32, @intCast(bottom.count())) * 40 + bottom.bottom_spacer);

    // Empty list
    const empty = w.calculate(.{ .scroll_top = 0, .viewport_height = 800, .total_items = 0 });
    try std.testing.expectEqual(@as(usize, 0), empty.count());
    try std.testing.expectEqual(@as(u32, 0), empty.total_height);
}

test "checked window includes both partial rows and keeps exclusive end boundaries" {
    const w = Window{ .item_height = 40, .overscan = 0 };
    var input = Window.Input{ .scroll_top = 39, .viewport_height = 40, .total_items = 4 };
    const partial = try w.calculateChecked(input);
    try std.testing.expectEqual(partial, w.calculate(input));
    try std.testing.expectEqual(0, partial.start_index);
    try std.testing.expectEqual(2, partial.end_index);
    input.scroll_top = 40;
    const aligned = w.calculate(input);
    try std.testing.expectEqual(1, aligned.start_index);
    try std.testing.expectEqual(2, aligned.end_index);
}

test "window avoids overflow at maximum indices, height and overscan" {
    const max = std.math.maxInt(u32);
    const w = Window{ .item_height = 1, .overscan = max };
    var input = Window.Input{ .scroll_top = max - 1, .viewport_height = max, .total_items = max };
    const all = try w.calculateChecked(input);
    try std.testing.expectEqual(max, all.total_height);
    try std.testing.expectEqual(max, all.count());
    input.viewport_height = 0;
    const hidden = try w.calculateChecked(input);
    try std.testing.expectEqual(0, hidden.count());
    try std.testing.expectEqual(max, hidden.top_spacer + hidden.bottom_spacer);
    const too_tall = Window{ .item_height = 2 };
    try std.testing.expectError(error.Overflow, too_tall.calculateChecked(input));
    try std.testing.expectEqual(Window.Slice{}, too_tall.calculate(input));
    input.total_items = std.math.maxInt(usize);
    try std.testing.expectError(error.Overflow, too_tall.calculateChecked(input));
    if (@bitSizeOf(usize) > 32) try std.testing.expectError(error.Overflow, w.calculateChecked(input));
}

test "pixel windows conserve fractional spacers and clip both scroll edges" {
    var input = Window.PixelInput{
        .scroll_top = 10.75,
        .viewport_height = 10.5,
        .item_height = 10.5,
        .total_items = 5,
        .overscan = 0,
    };
    const partial = try Window.calculatePixels(input);
    try std.testing.expectEqual(Window.PixelSlice{
        .start_index = 1,
        .end_index = 3,
        .top_spacer = 10.5,
        .bottom_spacer = 21,
        .total_height = 52.5,
    }, partial);
    input.scroll_top = -1;
    try std.testing.expectEqual(1, (try Window.calculatePixels(input)).end_index);
    input.scroll_top = 1e300;
    input.overscan = 3;
    const past = try Window.calculatePixels(input);
    try std.testing.expectEqual(5, past.start_index);
    try std.testing.expectEqual(5, past.end_index);
    try std.testing.expectEqual(past.total_height, past.top_spacer);
    try std.testing.expectEqual(0, past.bottom_spacer);
    input.item_height = 0;
    try std.testing.expectEqual(Window.PixelSlice{}, try Window.calculatePixels(input));
}

test "decimal row boundaries do not introduce phantom rows" {
    var input = Window.PixelInput{
        .scroll_top = 0.1,
        .viewport_height = 0.2,
        .item_height = 0.1,
        .total_items = 10,
        .overscan = 0,
    };
    try std.testing.expectEqual(3, (try Window.calculatePixels(input)).end_index);
    input.scroll_top = 0.3;
    try std.testing.expectEqual(3, (try Window.calculatePixels(input)).start_index);
    input.viewport_height = 0.20001;
    try std.testing.expectEqual(6, (try Window.calculatePixels(input)).end_index);
}

test "pixel windows reject invalid and oversized geometry before conversion" {
    const input = Window.PixelInput{ .item_height = 20, .total_items = 8, .scroll_top = 0, .viewport_height = 10 };
    inline for (.{ "item_height", "scroll_top", "viewport_height" }) |field| {
        for ([_]f64{ std.math.inf(f64), -std.math.inf(f64), std.math.nan(f64) }) |bad| {
            var invalid = input;
            @field(invalid, field) = bad;
            try std.testing.expectError(error.InvalidGeometry, Window.calculatePixels(invalid));
        }
    }
    inline for (.{ "item_height", "viewport_height" }) |field| {
        var invalid = input;
        @field(invalid, field) = -1;
        try std.testing.expectError(error.InvalidGeometry, Window.calculatePixels(invalid));
        @field(invalid, field) = 4294967296;
        try std.testing.expectError(error.Overflow, Window.calculatePixels(invalid));
    }
    var oversize = input;
    oversize.total_items = std.math.maxInt(u32);
    try std.testing.expectError(error.Overflow, Window.calculatePixels(oversize));
}
