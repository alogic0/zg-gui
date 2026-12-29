# Layout and exit transitions

Give each moving element a stable, unique `data-layout-id` within its host.
The host measures rectangles before and after each patch. When an element
moves, Zig computes the offset from its new position back to its previous
one. The host applies that translation, then animates to the original inline
transform over 200 ms. A new patch measures the current position before
canceling the old animation. Invalid or unchanged coordinates skip motion.

## Removing and restoring a row

Give the row a stable `data-node-id` and set `data-exit-transition="fade"`.
Use a single CSS class token for the transition name and supply the styles
in your application. On removal, the host adds `zg-exit` and `fade-exit`,
forces layout, then adds `zg-exit-active` and `fade-exit-active`. The row
temporarily has pointer events disabled and `aria-hidden="true"`.

Appending the same node ID before the exit completes moves the retained
row into the appended position, preserving its controls, focus and draft.
Use ordinary patches for any changes to that content. The host restores
pointer events and accessibility attributes and applies the equivalent
`enter` classes. A second removal interrupts the entrance.

A transition or animation end on the row finishes the effect. Child events
are ignored. Set `data-exit-timeout` to an integer from 0 through 60000 ms
for the exit and return safety timer. Missing, malformed or out-of-range
values use 500 ms. Layout effects have a separate 500 ms safety timer.

Reduced motion suppresses layout animation, removes rows immediately and
skips the return effect if the preference changes during an exit. Replacing
a subtree, initializing, hydrating or disposing the host cancels affected
registrations. Late frames and timers cannot remove a reused node.

## Testing decisions in Zig

`gui.browser.Motion.decide` maps an `Observation` to a `Decision` with a
command, delay in milliseconds and pixel offset. The function allocates
nothing and retains no handles. For example, a native test can check how an
interrupted exit behaves when the preference changes.

```zig
const Motion = gui.browser.Motion;
const decision = Motion.decide(.{
    .event = .reuse,
    .phase = .exiting,
    .named = true,
    .reduced = true,
});
try std.testing.expectEqual(Motion.Command.release, decision.command);
```

The DOM adapter uses the shared behavior Wasm instance. It owns the node,
listener, timer and frame handles and reports whether an event belongs to
the current registration. A release restores the element and clears these
handles. Only the remove command detaches the element.
