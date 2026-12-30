# Native interactions

Enable `.features = .{ .interactions = true }` on a web app or static site
and import `createInteractions` from `./gui/interaction-host.js`. The module
uses the shared behavior loader and Wasm. Ship these three files together.
An incompatible protocol rejects the import so an application can recover
before starting. The adapter is opt-in and independent of automatic startup.

```js
const host = createInteractions({
  root,
  initialFocus: dialog => dialog.querySelector('input:enabled'),
  fallbackFocus: () => root.querySelector('h1'),
  onDismiss: dialog => cancelEditor(dialog.id),
  closeOnAction: '[data-menu-choice]',
  dropzone: '[data-dropzone]',
});
```

Call `host.sync()` after each complete patch. The host reconciles native
`dialog[data-open]` elements declared with `true` or `false`. It holds the
document scroll lock until the last layer closes. Use one host per document
for modal ownership. Return an element inside the dialog from `initialFocus`
and a focusable element in the root from `fallbackFocus`. Both are optional.
The required `onDismiss` callback receives the still-open top dialog after
a native cancel or a bubbling `dialog-close` event. The application can
decline dismissal by leaving its declaration open. A removed or replaced
layer drops pending callbacks. The DOM host still owns Tab and focus traps.

The `disclosures` selector defaults to `details[data-disclosure]`. Set
`disclosureRoot` to a containing element or document to include adjacent
static markup. Escape returns focus to the summary. Outside clicks preserve
their own focus. A disabled summary cannot open its disclosure. Matching
`closeOnAction` controls collapse the owner on activation.
`host.collapse(details, restore = true)` also supports explicit dismissal.
A `details[data-drawer]` inside the root can reference a separate native
dialog by ID. Omit `data-open` on that dialog. The optional `drawerClose`
selector defaults to `[data-close-drawer]`. The drawer closes on dismissal,
backdrop clicks or link activation. Link navigation belongs to the caller.

Use `host.pick(input)` during user activation and `host.restore(input, file)`
to restore an existing selection or clear it with null. Neither operation
synthesizes a change. A configured drop zone containing a file input forwards
a single dropped file via one bubbling change event. Empty and multi-file
drops preserve the previous selection. Disabled, inert and detached controls
are ignored. The caller validates file contents, limits and application
ownership. No file data crosses the framework Wasm boundary.

Call `host.reset()` to close menus and clear drag feedback on a route change.
Call `host.dispose()` to remove listeners, close owned dialogs and restore
scroll styles. Repeated disposal is harmless. Zig callers can use
`gui.browser.Interactions.decide(event, facts)` directly. The browser
protocol derives its flags and command tags from the same types.
