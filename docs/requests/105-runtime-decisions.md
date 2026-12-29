# 105. Typed browser runtime decisions

## Contract and delivery order

Use the existing shared behavior Wasm and native Zig types for decisions
that can be tested without a document. Preserve application exports and
existing host entry points. Browser code observes the platform, checks
wire values, executes effects and owns live handles. No DOM objects or
browser callbacks cross the Wasm boundary.

1. Route delegated clicks and control events through one policy for direct
   and worker mounts. Keep modified clicks native and deliver each edit once.
2. Parse and validate responsive size declarations with the same rules in
   the template compiler and in the host. Preserve fractional observations,
   threshold equality and the standard size between compact and expanded.
3. Admit, confirm and revert optimistic actions without overlapping
   ownership, losing descendants, or restoring obsolete values over edits.
4. Model mount, ready, patch, recovery, failure and disposal. Never apply a
   stale patch while waiting for resync. Clean up failed worker starts before
   a fallback mount. Keep worker messages and transfer buffers in the host.
5. Decide history traversal, guard retries and scroll restoration in Zig.
   Keep link admission, draft policy and routing in the application.
6. Type visible and idle hydration. Reject duplicate, detached, superseded
   or disposed activations and release pending browser work.
7. Parse and format local dates in Zig. The browser supplies local calendar
   observations and timezone conversions. Preserve existing formats,
   fallbacks, precision and rejection of nonexistent wall times.

## Acceptance

Cover valid and invalid decisions with native tests. Exercise each browser
adapter with real DOM and worker tests including failure paths, retained
focus and node identity. Rebuild and check the shipped behavior module and
both packaging helpers. Run architecture, full regression and packaged-site
checks. Report page JavaScript and Wasm size together, initial and peak
Wasm memory, and the cost of a representative workspace patch.

## Public API and adoption

| Native type in `gui.browser` | Contract |
| --- | --- |
| `Dispatch` | [Admit delegated events once](../integration.md#delegated-events) |
| `Breakpoints` | [Validate declarations and select size labels](../browser-breakpoints.md) |
| `Optimistic` | [Reserve targets and protect newer edits](../browser-optimistic.md) |
| `Lifecycle` | [Wait for a DOM commit and recover from failed patches](../browser-lifecycle.md) |
| `Navigation` | [Guard traversal and restore scroll position](../browser-navigation.md) |
| `Hydration` | [Cancel obsolete callbacks for deferred content](../browser-hydration.md) |
| `DateTime` | [Parse local edits and format instants](../browser-datetime.md) |

Both build helpers include the new `behavior.js` loader. Deploy it alongside
`behavior.wasm` and the JavaScript modules from the same revision. Use
`.features = .{ .worker = true }` when packaging worker execution. Manual
installations of the navigation or date module also need the shared loader
and Wasm. The application Wasm ABI and startup manifest are unchanged.

Review existing declarations when upgrading. Invalid static breakpoints
now produce compiler diagnostics. Invalid dynamic observations preserve the
last valid size. Use named label leaves for optimistic text updates. The
host rejects overlapping optimistic targets and limits optimistic attributes
to `title`, `data-active` and `aria-*`. Use ISO instants with explicit offsets
for display and local calendar strings for input.

## Measurements

Run `zig build -Ddiagrams=true` with Zig 0.17.1 and then
`zig run tools/browser_modules.zig`. Each row includes preceding changes.
Sizes are bytes in the default workspace, raw followed by per-file gzip
level 6. Optional modules such as the worker scripts are excluded. Their
Zig decisions are part of the shared Wasm.

| Change | Page JavaScript | Page Wasm | Combined |
| --- | ---: | ---: | ---: |
| Baseline (`e88dd8e`) | 74,261 / 22,104 | 264,590 / 52,606 | 338,851 / 74,710 |
| Dispatch | 74,654 / 22,383 | 264,730 / 52,691 | 339,384 / 75,074 |
| Breakpoints | 74,032 / 22,234 | 266,541 / 53,463 | 340,573 / 75,697 |
| Optimistic updates | 75,937 / 22,767 | 266,693 / 53,535 | 342,630 / 76,302 |
| Mount lifecycle | 77,363 / 23,256 | 267,276 / 53,815 | 344,639 / 77,071 |
| Navigation | 77,441 / 23,286 | 267,888 / 54,083 | 345,329 / 77,369 |
| Deferred activation | 78,739 / 23,703 | 268,095 / 54,192 | 346,834 / 77,895 |
| Date and time | 78,601 / 23,695 | 271,116 / 55,660 | 349,717 / 79,355 |

The shared loader adds one script request. The default page gains 4,340
raw JavaScript bytes and 6,526 raw Wasm bytes, or 4,645 bytes combined
after gzip. The three example scripts are unchanged.

Chrome showed the same 1,216 KiB of initial and peak Wasm linear memory
as before. The workspace stayed at 1,152 KiB through 30 add attempts,
snapshot encoding and a full resync. The shared module stayed at 64 KiB
through 5,000 iterations of the seven decisions. These measurements
exclude the DOM and JavaScript heap. Moving task 3 up still produced
eight workspace commands (143 bytes) and 42 inspector commands (1,541
bytes). A repeated update while paused produced zero panel bytes.
