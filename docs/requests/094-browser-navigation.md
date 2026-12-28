# Retained application navigation

## Contract

A mounted application needs to change the current URL without replacing
the document, losing unrelated DOM nodes or restoring a scroll position
before a destination has content. Provide an opt-in browser adapter and
install it as an optional web asset. Keep the ordinary runtime independent
of this adapter.

Export `createNavigation({root, onRoute, shouldBlock, onBlocked})` from
`gui/navigation.js`. One owner per window supplies an element and a
synchronous `onRoute(url)` callback receiving a fresh URL. Optional paired
callbacks guard browser traversals. The application admits links and owns
route classification, rendering, permission checks, dialogs and recovery.

- `push(url, state?)` accepts a same-origin HTTP(S) URL or reference.
  Call only after admitting the destination. Update history before calling
  the receiver. Return true for success or an identical URL, false on a
  rejected URL or failed history write. Never silently follow a link.
  Expose a read-only `managed` flag so callers can distinguish managed
  routes from entries without framework metadata.
- `replaceQuery(search)` updates the current search string without a route
  callback or a new entry. Retain fragment, user state and position.
- On Back or Forward across routes, notify the receiver once. If
  `shouldBlock()` returns true, go back to the edited entry before calling
  `onBlocked(delta)`. Cancelling needs no history write. After approval
  and clearing the guard, call `traverse(delta)` to retry the traversal.
  Same-page anchor changes stay native. Recover the actual traversal
  distance across anchor entries even after eviction of old history
  renumbers live entries. Use tracked steps when indices are unavailable.
- `savePosition()` records an offset before a document navigation.
  Call `settle()` after the target content is ready. Apply the saved
  position or initial fragment once on an animation frame. Ignore stale
  frames and stop waiting when the user scrolls or interacts.
- `dispose()` cancels callbacks and releases listeners, retained positions
  and the window's scroll restoration setting. Bound in-memory history.
  Keep unrelated history fields intact. Store no route data, credentials
  or DOM objects in history on behalf of the framework.

## Acceptance

Exercise real history in a synthetic browser journey. Check callback order,
header identity and focus, delayed restoration, cancellation, retry, rapid
changes, same-origin rejection, query replacement, fragments, failed writes
and disposal. Include a full history with older entries removed and a
guarded traversal spanning a native fragment. Verify restoration of the
edited URL, one guard callback and a successful retry in each direction.
Check optional installation and unchanged default assets.
Record the asset size and whether the adapter changes Wasm memory or patch
work. Keep consumer verification separate.

## Provider verification

`zig build test-all` covers the independent build fixture, real Back and
Forward, cancelled and retried traversals, failed writes, focus, delayed
content, interaction cancellation, reload and remount. A Chromium test fills
history before a guarded push, then checks a one-entry Back and two-entry
traversals across a fragment and a replaced query. Run the focused
journeys with `zig build test-browser -Dbrowser-filter="browser navigation"`.

The optional module is 7,190 bytes uncompressed and retains one live
navigation entry while mounted. In a fresh counter build,
enabling navigation added one file and preserved the other eight files
byte for byte, including the startup manifest and Wasm. The adapter adds
no Wasm allocation, changes to initial or peak Wasm memory requirements,
or DOM patch commands. It stores at most 128 positions and queues at most
one frame per window. JavaScript heap use was not measured.
