# Keyboard decisions

`gui.browser.Keyboard` matches declarative shortcuts and chooses focus
destinations in native Zig and Wasm. Both functions borrow their inputs for
one call, allocate no memory and retain no state. The host observes eligible
elements and performs clicks, focus changes and `tabindex` updates.

## Shortcuts

Use `:hotkey` in a template or `data-hotkey` in host markup.

```html
<button type="button" :hotkey="ctrl+k, alt+s">Search</button>
<button type="button" :hotkey="ctrl+shift+k">Advanced search</button>
```

```zig
const Keyboard = gui.browser.Keyboard;
const event = Keyboard.Key{ .key = "K", .ctrl = true, .shift = true };
const search = Keyboard.matches(.{ .event = event, .declaration = "ctrl+k, alt+s" });
const advanced = Keyboard.matches(.{ .event = event, .declaration = "ctrl+shift+k" });
// search is false and advanced is true.
```

- Separate alternatives with commas. Each alternative accepts modifiers in
  any order followed by one `KeyboardEvent.key` value. ASCII comparisons
  ignore case. Other UTF-8 characters match exactly.
- `ctrl` and `meta` represent the same primary modifier. `alt` and `shift`
  must also match exactly, even for letters. Use `Space` or `Spacebar` for
  the space key. A final `+` can name the plus key.
- Unknown or repeated modifiers invalidate that alternative. A malformed
  UTF-8 declaration or one longer than 1,024 bytes invalidates the whole list.
- Set `.editing` for an editable target. Only Escape or a shortcut with
  Ctrl, Meta or Alt can activate there.

## Roving focus

Use `:roving-tabindex="horizontal"` or `:roving-tabindex="vertical"` for a
group. Supply the number of eligible controls and the current zero-based
index after excluding hidden and disabled controls.

```zig
const destination = gui.browser.Keyboard.rove(.{
    .event = .{ .key = "ArrowDown" },
    .orientation = "vertical",
    .count = 3,
    .current = 2,
});
// The destination is 0 because the last control wraps to the first.
```

Horizontal groups use Left and Right. Vertical groups use Up and Down.
Home and End select the first and last control in either group. The default
orientation is horizontal. When `.current` is null, forward navigation
starts at the first eligible control and backward navigation at the last.

`rove` returns null for empty groups, invalid indices or orientation,
unrelated or modified keys, and editing targets. Both functions ignore
keys during composition, events already prevented by another handler,
and empty, invalid UTF-8 or oversized keys. The key limit is 64 bytes.

## Dialog focus

`gui.browser.Dialog.decide` takes an `Observation` for a single trap.
The host keeps a separate opener handle for each trap. It supplies
`.has_items` and the active element's `.current` position among eligible
controls. When opening an empty dialog the command is `.container`.
Otherwise it is `.first`.

```zig
const action = gui.browser.Dialog.decide(.{
    .event = .key,
    .key = .{ .key = "Tab", .shift = true },
    .current = .first,
    .has_items = true,
});
// action == .last
```

Tab and Shift+Tab wrap at the boundaries. Escape requests dismissal
through the active dialog's close control or a bubbling `dialog-close`
event. The application controls whether it closes. A `.focus_in`
observation can request `.remember` for an outside trigger. On `.close`
the host checks that the opener is connected, visible and enabled in its
root. Zig then requests `.restore` or `.forget`.
