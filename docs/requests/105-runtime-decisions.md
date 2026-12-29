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
