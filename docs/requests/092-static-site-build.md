# Building static sites from Zig packages

A native generator should be able to combine typed HTML templates with CSS,
fonts and optional interactive modules, then pass the resulting directory to
another build step. Consumers own page content, their chosen assets and the
installation location. Static pages should require no client-side runtime.

## Public contract

Expose `SiteFile` with a relative destination `path` and a `std.Build.LazyPath`
named `source`. Provide `addStaticSite(b, options)` with a framework dependency,
slices of `pages`, `assets` and `files`, and an optional `app` containing a
freestanding wasm32 artifact and the existing web feature choices.
Return the generated directory as a lazy path. Only explicit dependents run
the assembler. Every declared source, including generated files, participates
in the build graph. The build owns the paths and the cached output.

An app contributes its manifest, module and selected runtime files to the same
revision as other assets. Reuse the existing feature selection and manifest
format. Keep the established fixed paths of `addWebApp` for existing callers.
Consumers can select a static-only dependency to obtain the native tools and
GUI module without resolving the browser test driver.

## Failures, limits and verification

[Asset assembly](091-versioned-static-assets.md) defines valid paths,
substitution, revision calculation and failure behavior. The build rejects
an incompatible app target. The assembler must succeed before a downstream
step can install its result. Separate install steps may retain previously
installed files. Consumers decide how long to serve old revisions.

Verify with an independent Zig package. Exercise a generated page, nested
paths, a stable file, a plain static build with no implicit scripts, and a
versioned app with optional features. Check that a changed asset updates the
revision and that the original startup helper still installs its fixed tree.
Check that static-only use needs no browser tool dependencies.

## Verification

On Linux x86_64 with Zig 0.17.1, `zig build test-all` passed 118 build steps
and `zig build test-all -Ddiagrams=true` passed 132. The
[independent package test](../../tools/template_compiler_test.zig) installs
both kinds of site, checks the nested stylesheet URL, tests optional file
controls and verifies the existing fixed layout. The plain build contains
only a page, stylesheet and an empty stable file. No runtime JavaScript,
Wasm, browser allocations or patch work are added to that site.

With a fresh global cache and only the pinned tokenizer in the local package
directory, `zig build -Dstatic-only=true` built the two native tools and
installed the tokenizer notices. No other packages were fetched. See the
[public build guide](../static-sites.md) for usage and lifetime rules.

## Portable native tools

A static package must support the template compiler and site assembler on
Linux, Windows and macOS hosts. Use the platform's argument decoding with
storage owned for the full command. Propagate initialization failures and
recognize the standalone formatter with a Windows executable suffix. Keep
generated files and the native build host independent of the application
target. Provide an explicit compile check for a chosen target without running
foreign binaries. Verify the Linux CLI tests and cross-check Windows x86_64
and macOS arm64 with the pinned compiler.

`zig build test-templates` passed on Linux x86_64 with Zig 0.17.1. The
[host checks](../static-sites.md#checking-other-build-hosts) passed for both
targets. These checks verify compilation without executing a foreign binary.
