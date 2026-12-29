# Local date and time

The browser supplies the calendar fields and timezone offset for a value
using the device's timezone. `gui.browser.DateTime` validates calendar dates,
checks for daylight saving gaps and formats the result in Zig.

| Host entry point | Zig mode | Result | Invalid input |
| --- | --- | --- | --- |
| `localDatetime` | `.field` | `2026-09-14T00:34:56.123` | Empty string |
| `instantFromLocal` | `.instant` | `2026-09-14T05:34:56.123Z` | `invalid-local-time` |
| `localTimeLabel` with `instant-local` | `.label` | `09/14, 12:34 AM` | Original text |
| `localTimeLabel` with `instant-local-date` | `.dated_label` | `09/14/2026, 12:34 AM` | `n/a` |

Use `data-value-format="instant-local"` on a `datetime-local` control and
`data-text-format` on a label. Populate the control's `data-initial-value`
and the label's initial text with an ISO instant. The same rules apply to
later value and text patches. An empty control submits an empty string.

## Input rules

Local controls accept `YYYY-MM-DDTHH:mm` with optional seconds and one to
three fractional digits after seconds. Server instants accept up to nine
fractional digits for display at the browser's millisecond precision.
Instants require a timezone suffix, either `Z` or a signed `HH:mm` offset.
Use years 0001 through 9999
and a 24-hour clock. Missing seconds default to zero and fractions are
padded to milliseconds.

During a spring gap the browser can shift an impossible input to a later
time. Zig compares all local fields with the original request and rejects
that shift. During a repeated hour, the browser selects the offset. A
local control has no way to distinguish two occurrences of the same time.
Keep the original instant separately if that distinction matters.

## Native Zig

```zig
const DateTime = gui.browser.DateTime;
var buffer: [DateTime.max_output_bytes]u8 = undefined;
const value = try DateTime.project(.{
    .mode = .instant,
    .value = "2026-12-31T23:59",
    .local = try DateTime.parseLocal("2026-12-31T23:59"),
    .offset_minutes = 360,
}, &buffer);
// value.? is "2027-01-01T05:59:00.000Z"
```

Supply the offset in minutes using the sign of `Date.getTimezoneOffset()`,
UTC minus local, for the instant under consideration. `parseLocal` returns
`error.InvalidDateTime` for invalid fields. `project` returns a borrowed
slice of the caller's buffer or null to preserve the original text. It
accepts overlapping input and output and reports `error.NoSpaceLeft`
without writing any bytes if the result exceeds capacity.
