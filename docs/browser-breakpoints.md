# Responsive breakpoints

Use `:observe-size` or its alias `:container` to select a label based on the
observed element's content width in CSS pixels.

```html
<section :observe-size="compact:400,expanded:800">...</section>
```

The compiler emits `data-observe-size`. The DOM host reads the width from
`ResizeObserver` and reflects Zig's choice in `data-size` on the next
animation frame. For this example, widths below 400 select `compact`,
widths from 400 up to 800 select `standard`, and widths of 800 or more
select `expanded`. A single declaration such as `narrow:320` selects
`narrow` below 320 and `standard` at 320 or above.

## Declaration and limits

- Provide one or two comma-separated `name:width` pairs in either order.
  Names and widths must be distinct. A declaration is at most 1,024 bytes.
- Names start with an ASCII letter or underscore. Later characters may
  also include digits and hyphens.
- Widths are unsigned decimal numbers up to 4,294,967,295 with an optional
  fractional part of one to six digits. Write `0.5` for half a pixel.
  Spaces, tabs and line breaks around names and widths are allowed.
- Each element has one declaration. The template compiler rejects invalid
  static declarations and conflicting aliases. Dynamic `data-observe-size`
  values are checked by the same Zig parser when observed.

## Native Zig

```zig
const Breakpoints = gui.browser.Breakpoints;
const label = try Breakpoints.choose("wide:800,small:400.5", 400.25);
// label == "small"
const sizes = try Breakpoints.parse("small:400,wide:800");
const next = try sizes.at(400);
// next == "standard"
```

`parse` returns `error.InvalidDeclaration` for invalid data. `at` rejects
negative and non-finite observations with `error.InvalidWidth`. `choose`
combines both steps. All three functions are allocation-free. The parsed
thresholds and selected names borrow their input bytes. The fallback label
`standard` has static storage.
