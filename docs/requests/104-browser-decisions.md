# 104. Typed decisions for shared browser behavior

## Goal

Make delegated keyboard, dialog and form decisions testable in native Zig.
Use the same decisions in the browser across application mounts and direct
DOM hosts. Keep existing event attributes and synchronous host functions.
Keep browser handles, layout queries, actual focus, storage and listeners
in the browser. Avoid adding required exports to application Wasm modules.

## Delivery order

1. Add `gui.browser.Keyboard` for shortcut matching and horizontal and
   vertical roving focus, including Home, End and wrapping. Preserve Ctrl
   and Meta aliases, distinguish shifted letters, respect composition,
   canceled events, text editing and hidden or disabled controls.
2. Add typed dialog decisions for capture, Tab boundaries, Escape and
   restoration. Keep focus inside the relevant trap. Verify nested traps,
   detached triggers and repeated open and close.
3. Add typed pristine, dirty and touched transitions. Respect hydrated
   state, canceled resets, retained controls, disposal and native values.
4. Use one overflow-safe Zig implementation of viewport slicing. Keep
   the JavaScript helper and its result shape for existing callers.
5. Project walkthrough visibility, active steps, accessibility attributes
   and save feedback from typed views. Avoid recursive saves or replacing
   the last inspected workspace patch with a presentation update.

## Ownership, limits and verification

Ship the shared logic as a small stateless Wasm module beside the host.
Package it for both build helpers and the example site. Keep observations
bounded, check results before applying effects, and never store DOM handles
or form values in the shared module. Report invalid or oversized inputs
without partial effects. Keep application and diagnostic state independent.

Document the public types and packaging requirements. Cover each capability
in native tests and Chrome. Check consumers using the build helpers, the
architecture checks, the full suite, the packaged site and desktop and
mobile journeys. Record JS and Wasm transfer sizes together, Wasm memory,
and workspace patch work. Treat timing and size measurements as advisory.

## Measurements

Built with Zig 0.17.1 and diagrams enabled. Run
`zig run tools/browser_modules.zig` after the build. Each cell shows
uncompressed bytes followed by gzip level 6 bytes, measured per asset.
Page totals exclude HTML and styles. Each row includes the previous changes.

| Change | Page JavaScript | Page Wasm | Combined |
| --- | ---: | ---: | ---: |
| Baseline (`61f0751`) | 71,964 / 20,631 | 258,187 / 49,716 | 330,151 / 70,347 |
| Keyboard | 71,789 / 20,845 | 261,462 / 51,402 | 333,251 / 72,247 |
| Dialogs | 71,944 / 21,245 | 262,289 / 51,794 | 334,233 / 73,039 |
| Forms | 72,752 / 21,715 | 262,451 / 51,881 | 335,203 / 73,596 |
| Scrolling | 72,958 / 21,746 | 263,436 / 52,288 | 336,394 / 74,034 |
| Walkthrough and save status | 74,261 / 22,104 | 264,590 / 52,606 | 338,851 / 74,710 |

The three example scripts shrank from 14,706 to 14,494 bytes. The shared
host gained browser observations, Wasm validation and a checked writer
for secondary updates. Overall JavaScript grew by 2,297 bytes and the
combined gzip estimate grew by 4,363 bytes. The behavior module adds one
5,249-byte request and one 64 KiB Wasm memory shared by the two DOM hosts.
The workspace stayed at 1,152 KiB through 30 add attempts, session encoding
and a full resync in Chrome. Combined initial and peak Wasm memory was
1,216 KiB. These numbers exclude the DOM and the JavaScript heap.

The workspace produced 61,447 bytes of initial HTML and the panel 1,948.
With the inspector open, moving task 3 up one place still took eight
workspace commands (143 bytes) and 42 panel commands (1,541 bytes).
A repeated update while paused produced zero panel bytes.

In a separate run the initial feedback patch took eight commands (250
bytes). Opening the guide took two (36 bytes) and choosing Edit took three
(126 bytes). Move updated two step markers (41 bytes) and then the outcome
label (73 bytes). A storage failure changed one label (68 bytes). Repeating
it produced zero bytes. These patches leave the last task report intact.
