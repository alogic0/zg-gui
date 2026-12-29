# 102. Keep interactive decisions in typed Zig

## Capability

Move editing policy, selection and focus intent, guide state, inspector
presentation and session feedback out of the example browser scripts.
Retain the ability to inspect the last real patch even when the guide
or diagnostic panel changes. Provide a reusable typed Zig interface for
browser editing decisions where existing APIs do not cover them.

## Ownership and failure

Zig owns transitions, validation, effects and presentation choices.
JavaScript observes browser events, validates the bridge, accesses storage,
executes DOM operations and manages browser handles. Keep instance state
isolated and bounded. The example owns its private ABI, including buffers
borrowed until the next call. No change to persistent snapshot format.

Reject unknown events and invalid data without partial effects. Failure
to inspect a render or save a session must leave editing usable. Prevent
recursive edits during patch application. Never include user input in
diagnostic labels. Preserve native keyboard, composition and drag behavior.

## Acceptance

- Cover migrated decisions and invalid paths with native tests. Exercise
  real Chrome editing, cancellation, retained focus, guide and inspector
  actions, malformed diagnostics, storage recovery and disposal.
- Enforce the browser boundary in CI with checks that detect regressions
  inside existing modules. Measure the example scripts, combined JavaScript
  and Wasm, memory and patch work after each slice. Keep code readable
  and report any gap to the estimated 40–60% script reduction.
- Verify the complete architecture and regression suites and the example
  beneath a project subpath. Document public Zig additions and ownership.

## Delivery

[`gui.browser.Edit.decide`](../browser-requests.md#editing-a-browser-control)
is the reusable API. The [workspace](../workspace-showcase.md#code-and-ownership)
owns its event buffers, decisions about tasks, walkthrough, command labels
and session feedback. The framework runtime scripts are unchanged.

The [architecture checks](../contributing.md) flag new mutable bindings,
shortcut literals and display copy in the example adapters for review.
They check source tokens. Computed strings and changes to object properties
still need code review and behavioral tests.

## Measurements

Build with Zig 0.17.1 and `zig build -Ddiagrams=true`, then run
`zig run tools/browser_modules.zig`. Sizes are bytes, with gzip level 6
applied to each asset separately. Page JS includes the three workspace
scripts and their shared dependencies. Totals exclude HTML and CSS.

| Revision | Workspace JS lines | Workspace JS | Page JS | Wasm | JS + Wasm | JS + Wasm gzip | Linear memory (KiB) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Original `50865f7` | 523 | 22,923 | 80,181 | 178,515 | 258,696 | 55,935 | 1,024 |
| Session `e1db609` | 513 | 22,392 | 79,650 | 192,064 | 271,714 | 58,529 | 1,088 |
| Row events `2690226` | 461 | 20,646 | 77,904 | 196,547 | 274,451 | 60,051 | 1,088 |
| Inspector `f766918` | 348 | 16,267 | 73,525 | 218,742 | 292,267 | 65,625 | 1,088 |
| Versioned assets `4dd64fb` | 348 | 16,318 | 73,576 | 218,742 | 292,318 | 65,636 | 1,088 |

The standalone edit helper and CI checks had no effect on the example sizes.
For revisions before the size report, use the reporting tool from `111751c`
against the older build. Count lines in `examples/web/workspace*.js`.

The scripts shrank by 33.5% in lines and 28.8% in bytes, below the estimated
40–60%. Browser event handling, bridge validation, access to storage, drag
handles, focus and DOM updates remain in JavaScript. Gzipped workspace JS
fell from 7,478 to 5,870 bytes. Gzipped Wasm grew from 33,189 to 44,498
bytes. The combined page scripts and Wasm grew by 9,701 gzip bytes.

In a fresh Chrome instance of each build, moving task 3 up one position
after initialization emitted eight commands totaling 143 bytes. Initial
render output grew from 59,526 to 61,447 bytes. The session text buffer
added one 64 KiB page of linear memory. Initial and peak allocations matched
at each revision through 30 add attempts, inspection after each attempt,
snapshot encoding where available and a final full resync.
