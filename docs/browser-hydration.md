# Deferred island activation

Use `:hydrate="visible"` to wait for an island to approach the viewport or
`:hydrate="idle"` to wait for idle time. A visible island uses the idle path
when the browser lacks `IntersectionObserver`. The idle path uses a timer
when `requestIdleCallback` is unavailable. The host marks the same element
with `data-hydrated="true"` and dispatches a bubbling `zg:hydrate` event.
The element is available as `event.detail.island`.

## Decisions in Zig

`gui.browser.Hydration.decide` takes a single `Observation` and returns a
command. The following example schedules a visible island on an older
browser and then admits its idle callback.

```zig
const Hydration = gui.browser.Hydration;
var item = Hydration.Observation{
    .mode = .visible,
    .event = .scan,
    .owned = true,
    .can_observe = false,
};
const start = Hydration.decide(item); // .schedule
item.pending = item.mode;
item.event = .idle;
const next = Hydration.decide(item); // .activate
```

The browser owns observer registrations and cancellation handles. Record
the declared mode with each registration, including when visible activation
falls back to idle. Keep the capability observation consistent for that
registration. Map missing and unknown host declarations to `.none`.

- On a scan, `.observe` and `.schedule` replace any older registration.
  A repeated scan of the same mode returns `.ignore`.
- Set `.stale` when an asynchronous callback's registration differs from the
  current one. An obsolete callback cannot release newer work, even if the
  mode changed back to its original value.
- Recheck ownership, connection, declaration and hydration at delivery.
  On `.cancel` release the pending work. On `.activate` release it before
  marking the element and notifying listeners. An island activates once.
- Removal, replacement and host disposal release pending browser work.
  Unrelated controls retain their identity, draft values and focus.
