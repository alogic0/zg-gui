# File operation decisions

Use [text-file controls](text-files.md) for the declarative interface.
The optional `file-host.js` module uses the shared `behavior.js` loader
and `behavior.wasm`. Both build helpers install those dependencies.
Existing application exports and event values are unchanged.

## Native checks

`gui.browser.Files.decide` takes one `Observation` and returns a `Command`.
It retains no browser references and never copies a file into the shared Wasm.
For example, this selection exceeds the declared byte limit.

```zig
const Files = gui.browser.Files;
const result = Files.decide(.{
    .event = .select,
    .count = 1,
    .bytes = 4_294_967_297,
    .limit = 32768,
});
std.debug.assert(result == .too_large);
```

| Event | Browser observations | Decision |
| --- | --- | --- |
| `declarations` | Total controls, individual byte limit | Accept up to 16 controls and 1–262,144 bytes per control. Reject before changing any reader. |
| `reconcile` | Live control, unchanged declaration | Retain the reader or cancel it. |
| `select` | Selected file count and byte size | Clear an old selection, read one file or report an error. |
| `loaded` | Current reader and result size | Ignore stale results or check the byte limit again before strict UTF-8 decoding. |
| `invalid_encoding`, `failed` | Encoding or platform failure | Report a finite error only for a current operation. |
| `prepare` | Unmodified click, current textarea, UTF-16 length, pending URLs | Check a lower bound before allocating the UTF-8 buffer. |
| `encoded` | Exact UTF-8 byte length and pending URLs | Start the download only within the byte limit and eight URL slots. |

## Ownership

The host compares declaration fields and live handles. For a pending read it
reports whether the control is still connected and enabled (`.owned`) and
the same reader still belongs to that declaration (`.current`). Check those
facts for both success and failure callbacks. A superseded read cannot send
a late error or clear a newer reader. The browser clears the native input
after selection so the same file can be chosen again.

A temporary URL is registered before the anchor click. This ensures that
synchronous disposal from a click handler can release it. Disposal, a failed
click or the cleanup timer each release a URL at most once. A removed or
renumbered textarea cannot supply stale text for a download.

Run `zig test src/browser_files.zig` for the decision tests and
`zig build test-browser -Dbrowser-filter='text files:'` for browser behavior.
