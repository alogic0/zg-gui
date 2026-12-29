# Optimistic updates

Use `gui.browser.Optimistic.decide` to test admission and completion without
a browser. It borrows one observation and returns a command. The host owns
the pending action IDs, references to live elements and the original values
of the fields it changed.

```zig
const Optimistic = gui.browser.Optimistic;
const command = Optimistic.decide(.{
    .event = .rollback,
    .pending = 1,
    .owned = true,
    .known = true,
    .current = false,
});
// A newer edit superseded the pending value. Release its record.
std.debug.assert(command == .discard);
```

| Observation | Command | Host effect |
| --- | --- | --- |
| Admitted apply | `.begin` | Capture changed fields and mark pending |
| Current confirmation | `.confirm` | Release the record and mark confirmed |
| Current rollback | `.restore` | Restore changed fields and mark reverted |
| Stale completion | `.discard` | Release the record without restoring stale values |
| Invalid admission or unknown ID | `.reject` | Keep existing records untouched |

## DOM host

Use the methods on `createDomHost` or `zg-view`. The application supplies a
unique nonempty string or positive safe integer for each operation. Pass
that same ID when resolving it. Allocate a fresh ID for retries so a late
response cannot resolve a later action.

```js
dom.applyOptimistic(button, {
  actionId: 12,
  updates: { className: 'bookmark active', attributes: { 'aria-pressed': 'true' } }
});
// Once the application receives the outcome
if (accepted) dom.confirmOptimistic(12);
else dom.rollbackOptimistic(12);
```

Each host accepts up to 64 pending actions. Targets must be connected and
inside that host. Rejecting a duplicate ID, overlapping target, invalid
update or full buffer throws before changing the element. A pending target
reserves its descendants and ancestors. Sibling actions can complete in
either order.

Use string `className` for classes and string `textContent` for leaf text.
Changing a container's text would destroy its controls, so target a leaf
label instead. The `attributes` object accepts `title`, `data-active` and
`aria-*` names. Use strings for values and `null` for removal. The host
owns `data-optimistic-state`.

Both completion methods return `true` on success and `false` for a missing
or stale operation. Rollback preserves unrelated attributes and child
elements, including focused drafts. If a pending field has since changed,
or the target has left the host, the old result cannot overwrite the newer
value. Full initialization and disposal invalidate pending records.
