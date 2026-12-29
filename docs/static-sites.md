# Static sites

Use `addStaticSite` to package a directory that works at the domain root or
beneath a subpath. It accepts ordinary files and generated outputs. A site can
contain plain HTML and CSS, a complete interactive application, or both.

## Build a page

In a consuming package with a pinned `zg_gui` dependency, add this to
`build(b: *std.Build)`.

```zig
const api = @import("zg_gui");
const host = b.dependency("zg_gui", .{
    .target = b.graph.host,
    .@"static-only" = true,
});
const site = api.addStaticSite(b, .{
    .dependency = host,
    .pages = &.{
        .{ .path = "index.html", .source = b.path("home.html") },
        .{ .path = "guide/index.html", .source = b.path("guide.html") },
    },
    .assets = &.{
        .{ .path = "site.css", .source = b.path("styles.css") },
        .{ .path = "fonts/body.woff2", .source = b.path("body.woff2") },
    },
    .files = &.{.{ .path = "favicon.svg", .source = b.path("icon.svg") }},
});
b.installDirectory(.{ .source_dir = site, .install_dir = .prefix, .install_subdir = "web" });
```

Use the same link in either source page.

```html
<link rel="stylesheet" href="@assets@/site.css">
```

The assembler replaces each literal `@assets@/` in a page with the relative
path to `assets/<sha256>/`. A page inside `guide/` gets a leading `../`.
This is byte substitution, including in text and comments. Escape literal
markers in dynamic HTML content, for example as `&#64;assets@/`.
Stable files are copied verbatim. Assets also retain their bytes, so a
relative CSS URL such as `url(fonts/body.woff2)` resolves within the revision.

Each `SiteFile` specifies a destination `path` and a `source` of type
`std.Build.LazyPath`. For generated HTML, supply the output of a native
generator's `addOutputFileArg`. The generator can use
[compiled templates and streaming output](templates.md#rendering-static-html-to-a-stream).
The optional `static-only` setting exposes `zg_gui`, `zg-template` and
`zg-site` without configuring the browser tests or building a demo.
Static pages add no implicit client scripts.

## Include an interactive app

Pass the following additional field to `addStaticSite`, using a freestanding
wasm32 compile step with the [shared browser startup ABI](browser-startup.md).

```zig
.app = .{ .artifact = counter, .features = .{ .files = true } },
```

Reference the two entry points from a page.

```html
<div id="app" data-zg-app="@assets@/app.json" aria-busy="true">Loading…</div>
<script type="module" src="@assets@/gui/auto-start.js"></script>
```

The generated manifest, application Wasm and selected scripts share a directory
with your assets. The shared `gui/behavior.js` loader reads `gui/behavior.wasm` from that
same revision. Relative imports and optional modules stay within that revision.
Existing applications can continue using `addWebApp` for fixed URLs.

## Publication and limits

The output is a build-owned directory. A change to any asset's path or bytes
changes the revision. Page-only edits and source timestamps leave it stable.
At least one asset or an app is required. Destinations are portable relative
paths. Conflicting destinations, malformed paths, missing sources and write
errors fail the build before installation. See the
[assembler contract](requests/091-versioned-static-assets.md) for details.

The install step can leave previously installed files in place. Use a fresh
staging directory for an exact copy. Publish the assets before updating pages
and keep prior revisions reachable while older pages may still refer to them.

## Checking other build hosts

The template compiler and assembler always run on the build host. To check
their source for a different host without executing a foreign binary, run
these commands from the framework checkout.

```sh
zig build check-site-tools -Dstatic-only=true -Dtarget=x86_64-windows
zig build check-site-tools -Dstatic-only=true -Dtarget=aarch64-macos
```
