# Browser navigation

Use this adapter when several routes share a mounted application. It owns
the window's history events and vertical scroll restoration. Your router
decides which links can stay in the document, how to render a route and
when to ask the user to confirm a change.

## Install

Set `.features = .{ .navigation = true }` in the application passed to
`addWebApp` or in `addStaticSite`'s `.app`. This installs `gui/navigation.js`.
The feature defaults to false. It leaves the startup manifest and Wasm ABI
unchanged. Import the installed module or the `zg-gui/navigation` export.

## Use

```js
import { createNavigation } from './gui/navigation.js';

const navigation = createNavigation({
  root,
  onRoute(url) {
    renderRoute(url.pathname + url.search);
  },
  shouldBlock: () => editor.hasDraft(),
  onBlocked(delta) {
    showDiscardDialog(() => {
      editor.discard();
      navigation.traverse(delta);
    });
  },
});

// Called after admitting a link, including any required confirmation.
function visit(url) {
  if (!navigation.push(url)) location.assign(url);
}

// Called after committing content for the current route, including first load.
function didRender() {
  if (isCurrentRouteReady()) navigation.settle();
}
```

Mount once per window with a root element and a synchronous `onRoute`.
Supply both guard callbacks or omit both. Invalid options and duplicate
owners throw. Startup rendering belongs to the application. The adapter
does not intercept clicks, mount UI or fetch content. Leave fragment links,
modified clicks, downloads and external links to the browser. Only use a
document fallback for a destination the application has already approved.

## History and callbacks

- `push(url, state?)` accepts a nonempty URL reference or URL object.
  Only same-origin HTTP(S) destinations without credentials are accepted.
  It saves the outgoing position, adds one entry and calls `onRoute` with
  a fresh URL after the address changes. A successful push or identical URL
  returns true. Identical URLs skip the callback. Rejecting a destination
  or failing a write returns false. Callback exceptions propagate after
  the URL change. Handle rendering failures in the application.
- `replaceQuery(search)` accepts an empty string or a query beginning with
  `?` and containing no literal `#`. It preserves state, pathname and
  fragment without adding an entry or calling the router. It returns false
  on invalid input or a failed write.
- State must be a plain object with cloneable fields. The framework reserves
  `zgNavigation` for a step and optional offset. Keep secrets out of history.
  The read-only `managed` flag indicates whether the router has a tracked
  history step. Leave history writes to a single owner.
- Back and Forward notify the router when the pathname or query changes.
  For a managed route, returning true from `shouldBlock()` asks the adapter
  to restore the edited entry before calling `onBlocked(delta)`. Cancel by
  doing nothing. To retry, clear the guard and call `traverse(delta)`.
  It returns true when a nonzero signed 32-bit delta was submitted to
  `history.go`. The browser determines if there is a destination.
- The adapter keeps the current navigation entry and reads its live index
  during traversal. This includes native fragment entries in the distance
  even when the browser drops old history and renumbers the remaining entries.
  Without usable indices it falls back to the difference between two managed
  steps, which cannot count untracked fragment changes. Traversals without a
  known distance reach the router directly.
  Applications handle cross-document protection with `beforeunload`.

## Scroll and disposal

`savePosition()` saves the vertical window offset before a document change.
It returns false if history cannot be updated. Saving or pushing activates
manual restoration. Up to 128 recent positions are also kept in memory for
in-document traversals.

Call `settle()` when the current destination has enough content to scroll,
including after initial rendering. On the next frame it restores the saved
offset or scrolls to a decoded fragment ID within the root. Repeated calls
are harmless. A new route, pointer press, touch, wheel or key press cancels
pending restoration. Keep stale asynchronous responses out of the renderer.

Call `dispose()` when unmounting. It releases listeners, the queued frame,
retained offsets and window ownership, and restores the original scroll
restoration setting. Repeated disposal is safe.
