# Fieldwork workspace example

The default example is a synthetic project-planning workspace. Its purpose is to
make the framework's capabilities inspectable through a complete small app.
There are no customer records, backend services or authentication. Workspace
data is retained in the current tab’s sessionStorage; the appearance preference
is shared through browser localStorage.
The original introduction is still available at `/basics.html`.

## Run and explore

Use the compiler in `.zigversion` and run `zig build serve`. Open
http://127.0.0.1:4180 to try the workspace.

1. Click a name to edit it. Enter saves, Escape cancels and Tab commits the
   edit and moves to the next control. **Notes** expands beneath the row.
   Enter inserts a line break there. Ctrl+Enter or Command+Enter saves.
2. Change the status, priority or assignee directly in the row. The circle
   beside the name toggles completion. The metrics and activity update.
3. In **Manual order**, drag a handle onto another row or focus it and use
   the up and down arrow keys. The row menu also offers **Move up**,
   **Move down** and **Delete task**. Reordering keeps open notes in place.
4. Search by task name or identifier, or choose a status filter. Hidden rows
   leave the DOM, but Zig keeps their data and their positions in the manual
   order. Clearing the filter creates new elements for the returning rows.
5. **Add task** clears filters, returns to manual order and selects the new
   name for editing. Delete the task or reset the sample when finished.
6. Use A− / A+ by the project title to adjust workspace text from 80% to 140%
   in 10% steps (default 100%). Switch themes and resize to a mobile viewport.
   The same fields remain available on small screens.

Task changes survive navigation and reloads in the same tab. Closing the tab
ends that workspace session; there is no cross-device saving. The theme persists
across all examples, including reloads. Reset restores the tasks and
activity while retaining the chosen theme and font size. The sample accepts at
most 24 tasks; creation disables at capacity, and the status message explains
how to continue.

## Inspect a render

Open **How it works** by the title. Each step performs a real action on
your current tasks. The inspector repeats the steps so you can continue
without scrolling back to the top.

1. Choose **Edit a name**, type a new name and press Enter. Select
   **Set value** to highlight the input. The numeric ID matches the
   element's `data-node-id`.
2. Choose **Move** to reorder the selected task. Look for **Move** commands
   that retained existing elements. Use manual order with two or more rows.
3. Choose **Filter** to see **Remove** commands for excluded tasks, then
   **Restore** to see **Append** bring those tasks back.

Open **DOM inspector** on its own to see the initial HTML byte count and
highlight live elements. **Next task** selects another visible task.
**Pause** freezes the list and clears highlights. Choose **Resume** to see
the latest render. Close the panel with **×** or Escape. While editing,
the first Escape cancels the draft.

![Workspace inspector after editing a task name](images/workspace-inspector.png)

The inspector reports [commands](protocol.md) from the latest render that
the host applied. Several commands can target one element. A value command
can match what the user already typed, so the count can differ from the
number of browser mutations. A valid empty patch shows zero commands
and brings back the list of live elements. Removed targets are disabled.
The panel shows the first 24 commands and counts the entire UTF-8 stream.

The [inspector template](../examples/inspector.gui.html) has its own
[typed view and projection](../examples/inspector_view.zig) in the workspace
Wasm module. The page supplies an empty `#inspector-host` beside `#app`.
Each host resolves node IDs inside its own root. Command buttons use their
one-based position as a key because several commands can share a target.
Selecting a button keeps that button and the workspace elements in place.

The [Zig controller](../examples/inspector.zig) chooses the next walkthrough
action, enabled controls, labels and hints. The [browser adapter](../examples/web/workspace-inspector.js)
reports structural information, runs the requested browser actions and
highlights targets. It never reads task text for labels. Pausing the panel
freezes the report while the workspace continues saving edits.

The [feedback projection](../examples/workspace_feedback.zig) owns eight
bindings in the workspace root. They cover the two toolbar buttons, guide
visibility, three step markers and two status labels. After a task change,
the browser reports the storage outcome and any inspector observations.
Zig projects just the changed bindings. Guide-only changes can use the
same projection without triggering a save or replacing the task patch.

### Private inspector hooks

1. `initInspector()` writes the panel's initial HTML. Read the returned
   byte length from `getInspectorBuffer()`, bounded by `getInspectorCapacity()`
   (32 KiB). The controller has its own snapshot and 2 KiB row scratch space.
2. Write an event name to the 4 KiB exchange at `getInspectorViewBuffer()`.
   `inspectEvent(length, position)` stages a transition and returns the byte
   length of a JSON request in that same exchange. Use zero for events
   without a list position. Read it before writing the next observation.
   The request covers external actions, the open state, step and target IDs.
3. For a list of IDs, call `observeInspectorTarget(node, length)` in order.
   Write a tab followed by the structural selector into the exchange, or
   pass length zero for a missing target. An empty list requests visible
   live elements with the declared label before the tab. A null list
   skips observations. Labels and selectors are limited to 24 and 64 bytes.
4. `renderInspector()` publishes a patch in the panel output buffer.
   Zero is a valid empty patch. A negative result indicates failure.
   `unavailableInspector()` supplies a full fallback render for just that
   host, including after a partially applied patch. The next valid update
   can restore the report.
5. `renderFeedback()` publishes a separate patch in `getFeedbackBuffer()`
   with a 1 KiB limit from `getFeedbackCapacity()`. Zero means unchanged.
   A negative result signals failure. On failure or rejection by the
   [host writer](integration.md#secondary-status-updates), call
   `invalidateFeedback()` to publish all bindings next time. A full
   workspace render invalidates them automatically.

The original `inspectRender()` summary uses its own 1,024-byte buffer.
None of these hooks replaces the workspace render being inspected.

## Basics and source navigation

The build puts the same navigation above every example. All links remain
visible at every supported width, even when a module fails to load. Build
with `-Ddiagrams=true` to include the optional Diagrams page and its link.
Startup shows the manifest and loader for the same controls used on Basics.

The Basics page walks through live input, count updates, retained rows and independent
component instances. Each experiment links to an explanation and source downloads.
Reverse rows reverses the entire visible list and both mapping tables; toggling a
third row does not change channel options. The separate Remove Email option
experiment explains unavailable selections and restores them when Email returns,
unless the visitor chose SMS instead. Removing a row discards its browser-only
draft. Retained rows keep their drafts.

## Code and ownership

- [workspace.zig](../examples/workspace.zig) owns fixed task/text/activity storage,
  state transitions, validation, filtering, sorting, metrics, and projection.
- [workspace.gui.html](../examples/workspace.gui.html) declares the layout,
  controlled forms, keyed task rows, and a bounded activity list.
- [workspace-metric.gui.html](../examples/workspace-metric.gui.html) is invoked
  three times with independent typed views. One instance includes a derived SVG
  distribution of to-do, active, and completed tasks.
- [workspace.js](../examples/web/workspace.js) retains browser drafts and drag
  handles. It sends events and control state to Zig via the private `rowEvent`
  hook. A 64-byte buffer from `getRowBuffer()` holds the event name and then
  a JSON command to consume before the next event. Zig uses
  [`gui.browser.Edit.decide`](browser-requests.md#editing-a-browser-control),
  chooses the selected row and focus target, and tracks open notes by task ID.
  On commit it checks the task ID and field tag encoded in the input kind.
  The browser executes commands such as focus, select and blur. The session
  adapter marks patches in progress so events caused by DOM moves cannot
  resubmit drafts. The example exposes `window.workspace` for browser tests
  and removes listeners on disposal.
- [site.zig](../examples/site.zig) emits the header outside each mount, including
  relative links and the current page marker. Text sizing stays in the workspace.
- [demo-theme.js](../examples/web/demo-theme.js) restores the saved theme before
  painting and synchronizes it between tabs. The theme control belongs to the
  document and remains usable when storage or application startup fails.
- [workspace.css](../examples/web/workspace.css) owns presentation and responsive
  behavior. All examples share navigation and theme styles in
  [demo-shared.css](../examples/web/demo-shared.css). No network fonts, third-party
  images, or CSS frameworks are used.

### Session snapshot hooks

[workspace-session.js](../examples/web/workspace-session.js) instantiates the
example WASM and uses the public `mount` API. Its adapter saves admitted Zig
state synchronously in `onPatch`, before navigation can discard the instance.
A new instance restores the snapshot before its initial full render.
The key is `zg-gui.workspace.session:` plus the example base pathname, so static
subpath installations do not overwrite each other. Storage errors keep editing
usable and show that changes may be lost; malformed data loads the sample with
an explicit notice. Reset replaces the stored snapshot with the sample.

These exports are internal to this example, not supported framework APIs:

- `getSessionBuffer()` / `getSessionCapacity()` expose a borrowed 32 KiB buffer.
- `saveSession()` writes the current state and returns its length (zero on
  failure). Copy the bytes before another export/import.
- `restoreSession(length)` validates bytes already copied into that buffer and
  prepares the next `init()`. It returns one on success or zero on failure and
  rejects calls after mounting. All admitted text is copied into owned state.
- `getSessionTextBuffer()` / `getSessionTextCapacity()` expose 43,692 bytes
  for Base64 text. `saveStored()` encodes the binary snapshot and returns the
  text length. `restoreStored(length)` decodes and validates it before mount.
- `sessionFeedback(result)` reuses the text buffer for a UTF-8 status message
  after a storage write. Pass zero for unavailable or one for success. Copy
  the returned number of bytes before reusing the buffer. A failed restore
  stays visible through empty patches until the first nonempty update.

The `ZGW1` binary format encodes bounded integers, length-prefixed UTF-8 text,
explicit enum tags, task order and activity. No raw memory, pointers, render
snapshots or focus commands are serialized. Open notes and inspector state
are temporary. Task codes are derived from IDs.
Theme is restored separately, while font size, selection, filter, sort and
search belong to the workspace snapshot. Unsupported versions, trailing or
truncated data, duplicate keys, invalid references and invalid values are
rejected atomically. Corrupt snapshots never partially modify the workspace.

Text fields own their bytes. Titles/search use 192-byte buffers, notes use 1,024
bytes, and exchange capacity is 2,048 bytes. The browser limits titles/search to
48 UTF-16 units and notes to 256; valid text at those limits fits the UTF-8 buffers.
Admission checks also reject invalid UTF-8 and excess bytes at the WASM boundary.
Search folds ASCII case; other UTF-8 characters match exactly.

Candidate state, next snapshot, and complete output commit together only after
both bounded writers succeed. Full renders and patch streams share a 352 KiB
output buffer. A 16 KiB scratch buffer holds an inserted row during a patch.
The template determines snapshot capacity. The WASM stack reserves 512 KiB.
Zig uses no runtime allocation. A separate 32 KiB buffer holds session snapshots.
Task keys stop before 10,000; the five-entry activity history uses a bounded rolling key sequence. Actions and input kinds
are internal example conventions, not new framework APIs.

## Checks

```sh
zig build test-workspace
zig build test
zig build test-browser
```

Native coverage includes state updates, invalid/oversized UTF-8 input, filtering,
creation/deletion and font-size limits, scalar/move patch shape, and maximum
escaped text at full task capacity followed by recovery. Browser journeys use
the real WASM module and assert row/ancestor/control identity, focus and
selection retention, empty states, form updates, sorting, reordering, activity,
reset, session restoration and failure feedback, mobile inline editing,
theme persistence, dragging, keyboard moves, guided inspection, narrow layouts
at 140% and assets
beneath a repository subpath.

Run `zig build test-pages -- http://127.0.0.1:4180/` with the diagram-enabled
server running to compare header positions at 1366, 768, 390 and 320 pixels.
The [images directory](images/) contains current screenshots and an older
recording of the original side-panel layout.

## Measurements

Compare the [original example](requests/042-interactive-workspace-showcase.md),
[inline editing](requests/101-inline-workspace.md),
[typed workspace decisions](requests/102-typed-workspace-decisions.md#measurements),
the [compiled inspector](requests/103-compiled-inspector.md#measurements)
and [shared browser decisions](requests/104-browser-decisions.md#measurements).
Run `zig run tools/browser_modules.zig`
after building to see current asset sizes. The browser artifact test checks
that reordering emits moves and the workspace stays within its initial
linear memory allocation.

## Static hosting

The [live workspace](https://alogic0.github.io/zg-gui/) runs from a static
GitHub Pages artifact. Under Settings → Pages, select GitHub Actions as the
source. Allow only the `main` branch in the `github-pages` environment.

The site builder derives one version from the workspace HTML, styles,
templates, example Zig sources, three JavaScript adapters, DOM host and
shared behavior Wasm. It applies that
version to the workspace asset URLs, including module imports and Wasm.
Changing a workspace source invalidates those cached files together.
The version query leaves the tab's pathname-based storage key unchanged.

[Framework checks](../.github/workflows/ci.yml) builds the examples with
diagrams enabled, runs architecture, native and browser checks and tests
the published layout under a local subpath. On pushes and manual runs on
`main`, it uploads `zig-out/web` with dependency licenses and `revision.txt`.
Only the deployment job has Pages write and OIDC permissions. A separate
job checks the live URL and commit in a fresh Chrome profile.

To exercise the same examples locally, run `zig build serve -Ddiagrams=true`
and use a second terminal. The preview server maps the site under `/web/`.

```sh
zig build test-pages -- http://127.0.0.1:4180/web/
zig build test-pages -- https://alogic0.github.io/zg-gui/
```

Pass the expected commit as a second argument to reject a stale deployment.
The check edits synthetic tasks, verifies retained focus and reload behavior,
checks a 390 px viewport, exercises controls and charts, renders and downloads
an SVG, downloads Zig source and loads the shared startup example.

A failed live check leaves the published site in place. Check the failing
URL and revision before rerunning the job. To roll back a code change,
revert it on `main` and let the checks publish the corrected build. The
tag `archive/gh-pages-35ffbf5` preserves the last branch-published snapshot.
