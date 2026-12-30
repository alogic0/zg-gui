# zg-gui

A compact Zig/WebAssembly GUI framework with HTML-like templates compiled into
Zig. Application state and rendering decisions live in Zig; a small JavaScript
host applies precise DOM updates and forwards declared events.

**Small updates. Steady controls.** Keyed rows, editable forms, and focused inputs
keep their DOM identity across updates and reordering.

[Try the live workspace](https://alogic0.github.io/zg-gui/) ·
[Basics](https://alogic0.github.io/zg-gui/basics.html) ·
[Charts](https://alogic0.github.io/zg-gui/charts.html) ·
[Diagrams](https://alogic0.github.io/zg-gui/diagrams.html) ·
[Startup](https://alogic0.github.io/zg-gui/startup.html) ·
[Source walkthrough](https://alogic0.github.io/zg-gui/source.html)

![Fieldwork: the zg-gui project workspace](docs/images/workspace-desktop.png)

[Try the interactive guide](https://alogic0.github.io/zg-gui/#how) ·
[Mobile screenshot](docs/images/workspace-mobile.png) ·
[Dark theme](docs/images/workspace-dark.png) ·
[DOM inspector](docs/images/workspace-inspector.png) ·
[Source walkthrough](docs/workspace-showcase.md)

## Try the workspace

Build on Linux with the Zig compiler in [`.zigversion`](.zigversion). On the
first build, Zig fetches `zig-html-tokenizer` for template compilation and
`zig-cdp` for browser tooling.

```sh
zig build serve
```

Open **http://127.0.0.1:4180**. Stop the server with Ctrl+C.

Fieldwork is a synthetic project workspace. Edit a name, status, priority or
assignee directly in its row. Open **Notes** beneath a task, drag its handle
or focus the handle and use the arrow keys. Progress, an SVG status chart
and recent activity update from the same Zig state. Light/dark themes work on desktop
and mobile. Use **A− / A+** by the project title to scale workspace text
from 80% to 140%. The site navigation stays in place.
The three overview cards share one compiled template component.

Open **How it works** to try an edit, a move and a filter with the
**DOM inspector**. Press Enter to save a name or Escape to cancel it.
Select a command to locate the element Zig updated.
[Read the walkthrough](docs/workspace-showcase.md#inspect-a-render).

No account, backend, external assets, or runtime npm dependencies. Workspace
changes survive page navigation and reloads within the same browser tab.
**Reset demo** restores the sample. The example holds up to 24 tasks.
Open **How this demo works** for a quick explanation and a source walkthrough.

The shared header works before WebAssembly starts and keeps your theme across
pages. Try **Basics** for guided experiments with inputs, retained rows and
independent component choices. In **Startup**, expand **How this example
starts** to see how the same controls load from a manifest.

## A template, a typed view, a small host

```html
<input :value="$name" :input="$inputs.name">
<ul :loop="$rows" :key="id" :limit="24">
  <li><span :text="$item.label"></span></li>
</ul>
```

The native compiler validates templates and generates stable identities and typed
projection code. The browser receives escaped initial HTML, followed by text,
attribute, form-value, focus, and structural commands. There is no runtime
template parser or virtual DOM.

- Caller-owned, bounded HTML and patch buffers with explicit failure admission.
- Property snapshots and keyed child lists with retained row identity.
- Reusable template components, scoped namespaces, and typed child slots.
- Controlled inputs/selects, SVG, table fragments, and numeric CSS variables.
- UTF-8 exchange, mount/dispose lifecycle, and explicit recovery after bad patches.

For native page generation, see [static sites](docs/static-sites.md) and the
[streaming HTML API](docs/templates.md#rendering-static-html-to-a-stream).

Start with the [template guide](docs/templates.md),
[integration and ownership](docs/integration.md), and
[command protocol](docs/protocol.md). The [roadmap](docs/roadmap.md) documents
capabilities and limits, including unsupported nested keyed loops and multiple
selection. Consumer state, effects, routing, styling, and application policy
remain outside the framework.

Optional [diagram projections](docs/diagrams.md) add flowcharts, sequence diagrams
and SVG export through a caller-selected layout engine. Run
`zig build serve -Ddiagrams=true` and open **http://127.0.0.1:4180/diagrams.html**
for the two-source example. Core-only builds keep the engine dependency unused.

## Explore the example

| File | Responsibility |
| --- | --- |
| [site.zig](examples/site.zig) | Static navigation for all example pages |
| [workspace.zig](examples/workspace.zig) | State, validation, row and focus decisions, session format and feedback |
| [workspace_feedback.zig](examples/workspace_feedback.zig) | Independent updates for the walkthrough and save status |
| [inspector.zig](examples/inspector.zig) | Walkthrough state, controls and bounded command summaries without input values |
| [inspector.gui.html](examples/inspector.gui.html) | Compiled panel and command buttons keyed by position |
| [inspector_view.zig](examples/inspector_view.zig) | Typed panel view and independent projection snapshot |
| [workspace.gui.html](examples/workspace.gui.html) | Workspace layout, forms, keyed task and activity lists |
| [workspace-metric.gui.html](examples/workspace-metric.gui.html) | Reusable summary card and SVG status chart |
| [workspace.css](examples/web/workspace.css) | Responsive layout, visual design, themes |
| [workspace.js](examples/web/workspace.js) | Browser drafts, events, focus operations and drag handles |
| [workspace-session.js](examples/web/workspace-session.js) | Mounting, bounded buffer access and tab storage |
| [workspace-inspector.js](examples/web/workspace-inspector.js) | Panel host, structural observations, focus and element highlighting |
| [workspace_tests.zig](tools/browser/workspace_tests.zig) | Browser checks for the WASM workspace, DOM identity, and focus |

`zig build` produces the complete static site in **zig-out/web**. All application
assets use relative paths, including beneath a repository subpath. See the
[showcase guide](docs/workspace-showcase.md) for hosting and reproducible checks.

Test [keyboard shortcuts and dialog focus](docs/browser-keyboard.md),
[form and editing decisions](docs/browser-requests.md) and
[virtual scrolling](docs/window.md) in native Zig. The DOM host runs
these shared decisions from `behavior.wasm`. Both build helpers package
it automatically. If you copy assets manually, keep it and `behavior.js` beside `dom.js`
and update them together. See the [integration guide](docs/integration.md).

The [runtime decision guide](docs/requests/105-runtime-decisions.md) covers
delegated events, responsive breakpoints, optimistic updates, worker
recovery, history traversal, deferred activation and date formatting.
See [typed browser effects](docs/requests/106-host-effects.md) for request
ownership, [motion](docs/browser-motion.md), [file operations](docs/browser-files.md)
and the generated protocol.

For applications that keep the UI mounted across routes, the optional
[navigation adapter](docs/browser-navigation.md) handles Back, Forward,
draft guards and scroll restoration after asynchronous rendering.

Use the [native interactions adapter](docs/native-interactions.md) for
dialog focus, disclosure menus, modal drawers and single-file drops.

The optional [response helpers](docs/browser-responses.md) decode bounded
UTF-8 streams and trigger browser downloads from Blobs.

## Verify

Install Chrome or Chromium on Linux for the native browser checks. The
[CDP guide](tools/lib/README.md) lists the supported browser locations.

```sh
zig build check-architecture
zig build test-all
```

`test-all` combines `zig build test` for native framework, compiler, workspace
and tool checks with `zig build test-browser` for real CDP scenarios. The
browser suite checks the examples, recovery, retained DOM objects, focus,
selection, desktop/mobile layout and generated-template edge cases. Pass
`-Dtest-browser-path=/absolute/path/to/chrome` to select a specific executable.

[CI checks](docs/contributing.md#ci-checks) run both commands on pushes and
pull requests. JavaScript and Wasm sizes and snapshot timings are advisory.

The [showcase guide](docs/workspace-showcase.md#measurements) records artifact
size, memory, and representative patch work. These are example measurements,
not consumer budgets or peak-memory guarantees.

Framework changes follow [neutral capability requests](docs/contributing.md).
Provider verification and consumer application acceptance remain separate.

The optional diagram example uses the Mermaid engine pinned in `build.zig.zon`.
Run `zig build verify-diagram-engine` to check the fetched package against its
recorded hash. [Diagram dependency maintenance](docs/diagrams.md#pinned-example-engine)

Numerical [chart helpers](docs/charts.md) provide linear/band scales, ticks,
axes and clipped line/bar geometry without an engine or allocator. Run
`zig build serve` and open `/charts.html` for the editable SVG/table example.
