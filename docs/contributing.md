# Providing reusable framework capabilities

Consumers submit requirements expressed as reusable behavior. The provider
maintains a neutral contract under `docs/requests/` and implements it through
public APIs, general examples and independently reproducible tests.

Consumer-specific motivation and product acceptance stay with the consumer.
Provider contracts must stand alone without access to a customer's repository,
backend, credentials or internal issue tracker.

## Request lifecycle

1. **Requested:** record the reusable problem and observable acceptance checks.
2. **Specified:** define the proposed API, ownership, admission limits, failure
   behavior and compatibility expectations. Record unresolved choices explicitly.
3. **Implemented:** commit a cohesive implementation with native checks and any
   relevant compiler, package or browser tests.
4. **Verified:** record actual commands, results, limits and measurements. Link
   framework evidence and public documentation. Leave unmet criteria unchecked.

Consumer integration is a separate process. A verified provider capability can
remain unadopted by a consumer; a consumer workaround is not a framework API.

## Design boundaries

The framework owns template compilation, typed projections, node identity,
admission checks, the DOM command protocol and the generic browser host.
Consumers own state derivation, domain actions, persistence, authentication,
effects, routing, layout, styles and application interaction policy.

Prefer a small reusable capability to a special case for one screen. Keep
JavaScript responsible for protocol validation and DOM application; state
comparison and mutation selection remain in Zig. Preserve the smallest stable
owner of a changed value and retain unrelated controls and focus.

## Package version

Run `zig build version` or `zig build version -- get` to check and print
the current version. CI fails if the private `package.json` version differs
from `build.zig.zon`. To change both, run `zig build version -- set X.Y.Z`
with the intended numeric release and commit both manifests together.
The [configuration](../versions.zon) lists the exact fields to update.
Asset revisions and dependency pins are independent. Only the explicit
version command starts the [release tool build](../tools/version/build.zig.zon).
Run it online once to populate `tools/version/zig-pkg` before using the
version command with `--system`. Consumer builds never require that cache.
List new tools in `build.zig.zon` so package releases contain their sources.

## CI checks

The [workflow](../.github/workflows/ci.yml) runs on every push and pull
request. Reproduce its required checks from the repository root.

1. Run `zig build check-architecture`. The [import rules](../tools/architecture.json)
   assign each file under `src` to a domain. Declare new domains when
   adding files. A cycle across domains, an unknown import or a forbidden
   path fails the check. The core must remain independent of optional
   adapters and test code. Rendering and state must stay independent of
   the browser adapter. Inline test imports are excluded.
2. Record each new script in the [module inventory](../tools/browser_modules.zig)
   with a specific browser requirement. The same architecture command scans
   `web/` and `examples/web/` recursively for `.js`, `.mjs` and `.cjs`.
   Missing, duplicate, unlisted or unjustified entries fail. Mark scripts
   loaded by the workspace as `.shared` or `.example` and update those
   roles when changing the page's imports.

   The [browser rules](../tools/browser_boundary.zig) scan every listed script,
   including optional adapters, generated modules and examples outside the
   workspace. The workspace role affects size reporting only. CI flags
   unreviewed `let` and `var` declarations, literal editing and navigation
   keys, text literals in common display assignments and capitalized English
   phrases. Forward key observations to Zig and render the returned view.
   Selectors, attribute lookups and protocol diagnostics are allowed.

   To retain a mutable browser handle, explain its ownership in the module's
   `why_browser` and add its name to that module's `bindings`. Each entry
   permits one declaration. A second declaration needs a second entry, even
   in another function. Renaming or removing a binding requires updating
   the inventory. Add a failing fixture for each new rule and a passing one
   for the browser operation it should permit. Run
   `zig test tools/browser_modules.zig` to isolate failures.

   The check scans tokens. It cannot infer object mutations, follow computed
   strings, identify a change of purpose under an existing binding name
   or examine expressions inside template literals. Review changes for
   decisions that belong in Zig and confirm failures cross a typed boundary.
3. Run `zig build test-all` with Chrome or Chromium installed. Both native
   tests and real browser tests must pass. A missing browser or a regression
   such as accepting an unknown patch command fails the CI job. The DOM
   test sends actual Zig writer output to the browser and exercises invalid
   commands. To isolate that test, run
   `zig build test-browser -Dbrowser-filter='validates typed patch'`.

After changing shared browser decisions, request shapes, exported behavior
functions or the loader, run `zig build update-behavior`. Commit the resulting
`web/behavior.js` and `web/behavior.wasm` alongside their sources. The Zig
generator in `tools/browser_protocol.zig` derives the tables and function
signatures from Zig and appends `tools/behavior_loader.js`. Keep the numeric
wire tags contiguous and zero-based. Keep loader changes in the source file.
`zig build check-architecture` compares both artifacts with a fresh build.
From `tests/browser_assets`, run `zig build test` to verify the same bytes
reach fixed and revisioned installations through both public build helpers.

After building, run `zig run tools/browser_modules.zig` for the same raw and
gzip level 6 sizes the job summary shows for JavaScript and Wasm. The
workspace totals count each asset once. Page JavaScript includes the
example scripts plus the shared theme and runtime imports. The combined
figure adds Wasm, with each response compressed separately. Run
`zig build bench` for snapshot timings. Measurement failures and size changes
are advisory. GitHub branch rules control whether a failing job prevents
merging. See [request 095](requests/095-architecture-checks.md) for scope.

## Evidence

Use synthetic, neutral fixtures and an independent consumer package for public
build APIs. Cover invalid input and allocation/capacity failure as well as the
normal path. Browser checks should assert DOM object identity and focus when
relevant, rather than relying only on serialized HTML or accessibility snapshots.

Measure artifact size and initial/peak memory separately. State the workload and
limits of measurements. Do not infer application performance from the demo or
tune to an unstated budget.

## Requests

- [001: reusable template components](requests/001-template-components.md)

- [002: description lists](requests/002-description-lists.md)

- [003: projection composition](requests/003-projection-composition.md)

- [005: table fragments](requests/005-table-fragments.md)

- [030: dynamic determinate progress bounds](requests/030-dynamic-progress-bounds.md)

- [031: fragment anchors and explicit HTTP links](requests/031-fragment-and-http-links.md)

Dynamic input kinds use the finite `template.InputType` contract (request 032).
Keep file and checked-input ownership separate from form-value controls.

Object image sources require explicit template and DOM permission (request 033).
Callers retain creation/revocation ownership; ordinary image policy is unchanged.

Form controls support dynamic name/autocomplete metadata and containers support
direction bindings (request 034). Metadata updates never copy draft values.

Revision-owned focus modes are specified and verified under
[request 074](requests/074-projection-focus-modes.md).

SVG chart text, descriptions and clipping containers are specified and verified
under [request 075](requests/075-svg-chart-labels-and-clipping.md).

Local SVG effects are documented in [SVG filters](svg-filters.md) and
[request 082](requests/082-svg-filter-primitives.md).

Optional formula ownership and finite MathML surfaces are documented in
[the math adapter](math.md) and [request 083](requests/083-optional-math-rendering.md).

Bounded post-projection browser requests are specified in
[request 084](requests/084-browser-requests.md) and documented in
[browser requests](browser-requests.md). Consumers own policy and callback tickets.

Shared browser startup and selected asset installation are documented in
[browser startup](browser-startup.md) under
[request 085](requests/085-shared-browser-startup.md).

Optional bounded text-file selection/download is documented in
[text-file controls](text-files.md) under
[request 086](requests/086-text-file-host.md). Consumers own contents and acceptance.

Optional typed click actions retain read-only/interactive elements through
attribute updates; see [request 087](requests/087-optional-click-actions.md).

Observed breakpoint attributes update outside ResizeObserver delivery; see
[request 088](requests/088-observed-size-frame-updates.md).

Optional history and deferred scroll restoration follow
[request 094](requests/094-browser-navigation.md). The
[navigation adapter](browser-navigation.md) leaves route admission and
confirmation UI with the application.
