# 107. Keep package manifests in sync

Use the Zig package version as the source of truth for the private JavaScript
manifest. Maintainers choose the next version. The release command must check
both files every time, fail on disagreement and update just the listed fields
when explicitly asked to set a version. CI runs the read-only check.

Expose the command only when building the framework directly. Keep the tool
off the consumer build graph and preserve existing application APIs, compiler
selection and asset revisioning.

## Verification

With Zig 0.17.1, `zig build version` and `zig build version -- get` both
printed the declared release. In a disposable checkout, the command rejected
a leading zero and a mismatched JavaScript manifest. Setting a temporary
version and restoring the original reproduced both files byte for byte.
`zig build check-architecture` passed. In `tests/browser_assets`, the package
test passed with a fresh global cache and `zig build test --system` pointed
at a directory containing only the HTML tokenizer.

The updater has its own build under `tools/version` to keep the pin out of
the framework dependency graph. The same consumer test passed with a warm
global cache and the pre-existing package directory, without the new tool.
With a warm cache, Zig 0.17.1 can still panic on a tokenizer-only
`--system` directory. This also occurred on the original `a1df9b3` build.
With the updated pins, the same warm-cache test passed when the directory
included all eight framework dependencies. The release helper was absent.
To prepare an offline build, run the first command in the framework root
while online. Keep the resulting `zig-pkg` directory intact.

```sh
zig build --fetch=all
cd tests/browser_assets
zig build test --system ../../zig-pkg
```
