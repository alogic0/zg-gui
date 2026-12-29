# Virtual scrolling

Use `gui.Window` with fixed-height rows. Render the half-open range
`[start_index, end_index)` between the top and bottom spacers.

```zig
const rows = gui.Window{ .item_height = 40, .overscan = 0 };
const slice = try rows.calculateChecked(.{
    .scroll_top = 41,
    .viewport_height = 40,
    .total_items = 20,
});
// Rows 1 and 2 are both partly visible. The spacers are 40 and 680.
```

`calculateChecked` returns `error.Overflow` if the item count or full
height exceeds the unsigned 32-bit range. The original `calculate`
method returns an all-zero slice on overflow. Use
`gui.Window.calculatePixels(Window.PixelInput)` for fractional CSS pixels.
It accepts finite dimensions, rejects negative heights with
`error.InvalidGeometry`, and checks both heights and their resulting total
against the same limit. Negative scrolling is clamped to the start.

Both paths round the viewport edges independently, count partially visible
rows and add up to `overscan` extra rows on each side (default 3). Zero row
height or an empty list gives an all-zero slice. A zero-height viewport
or a scroll position past the list shows no rows and preserves the total
height in the spacers.

The synchronous `calculateWindowSlice` export from `dom.js` uses the same
Zig calculation. Pass an object with `scrollTop`, `viewportHeight`,
`itemHeight`, `totalItems` and `overscan`. It returns `startIndex`,
`endIndex`, `topSpacer`, `bottomSpacer` and `totalHeight`. Invalid inputs
and overflow produce an all-zero result. Counts and overscan must be
unsigned 32-bit integers. Each result is independent of later calls.
