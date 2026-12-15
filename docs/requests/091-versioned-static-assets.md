# Versioned static assets

Static HTML often references several files that must change together. A native
build step should publish a consistent directory tree under a content-derived
URL while keeping the public page names stable. The caller owns the input
files, page markup, routing, deployment and cache policy. Assembly requires no
browser, client script or WebAssembly runtime.

## Interface and ownership

The host tool accepts a dedicated, absent or empty output directory followed
by one or more groups in any order. At least one group must be an asset.

```sh
zg-site OUTPUT_DIR \
  --asset css/main.css style.css \
  --asset fonts/body.woff2 body.woff2 \
  --page index.html home.html \
  --page guide/index.html guide.html \
  --file .nojekyll empty
```

Each group supplies a relative destination and a regular source file.
The caller keeps inputs stable and the output location exclusive for the
duration of the build. The tool owns temporary storage, file handles and
cleanup. The caller owns the resulting tree.

- Assets retain their relative layout under `assets/<revision>/`. The
  revision is the lowercase hexadecimal SHA-256 of all asset records, sorted
  by destination bytes. Each record consists of the destination byte count,
  destination bytes, content byte count and exact file bytes. Both counts are
  unsigned 64-bit little-endian integers. Source names, timestamps, pages,
  unversioned files and argument order do not affect the revision.
- Pages replace every literal `@assets@/` with the relative path to the asset
  directory, including a trailing slash. The root page uses
  `assets/<revision>/` and the nested example uses `../assets/<revision>/`.
  This is byte substitution. Callers place markers only where they want
  substitution and supply their own HTML escaping.
- Files copy unchanged at stable paths, including any literal marker bytes.

## Limits and failures

Destinations use slash-separated URL-safe segments containing ASCII letters,
digits, hyphens, underscores, dots or tildes. Reject empty segments, trailing
dots, traversal, absolute paths and reserved device names. Reserve the root
`assets` subtree for versioned content. Within each output tree reject
duplicate paths, inconsistent case and file/directory conflicts, including
conflicts between pages and stable files.

Use bounded I/O buffers and keep only metadata in memory across inputs.
Reject data outside the SHA-256 length domain. Host filesystem limits apply.
Reject malformed arguments and conflicting destinations before publication.
Stage output separately and propagate input, allocation and I/O failures.
Never merge with or recursively replace a previous build.

## Acceptance checks

Verify reproducibility across reordered inputs, sensitivity to renamed and
changed assets, unambiguous length framing, binary equality, nested pages,
repeated and split markers, and unchanged stable files. Cover invalid input,
missing sources, allocation failure and preservation of existing output.
Check the host tool independently of consumer adoption.

## Native verification

On Linux x86_64 with Zig 0.17.1, `zig test tools/static_site.zig` and
`zig test tools/static_site.zig -O ReleaseSafe` each passed all six
[assembler tests](../../tools/static_site.zig). A separate CLI run against
a pre-created empty directory produced the expected nested link and the
same revision as `sha256sum` over the length-prefixed binary record.
The [build API](092-static-site-build.md) has separate integration checks.
