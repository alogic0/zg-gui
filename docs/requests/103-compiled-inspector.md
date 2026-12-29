# 103. Render the inspector with a compiled template

## Capability

Give a diagnostic panel its own typed Zig view and compiled template.
Opening, pausing or selecting a command must leave the inspected application's
most recent render, session, focus and control identity intact. Keep the
existing walkthrough and the live element list. Retain the first 24 commands
in execution order, including multiple changes to the same node.

## Ownership and failure

Use a separate projection, snapshot, output buffer and DOM host for the
panel. Zig chooses the labels, commands, control state and highlighted
position. The browser reports structural target information and performs
focus, scrolling and highlighting. Keep all browser exchanges bounded.
Never copy user values or text content into the diagnostic view. Recovery
from a bad report or patch must affect only the panel. Dispose the panel
with its workspace. No public API or persistent session change is required.

## Acceptance

- The page shell contains only a mount point for the panel. Render both
  initial HTML and incremental updates through the framework. Provide the
  template and typed renderer on the source page.
- Exercise overflow, failure and recovery, repeated targets, escaping,
  retained nodes and pause/resume in native Zig and browser tests.
- Verify the packaged site beneath a project subpath, check architecture
  and the full regression suite, and measure JavaScript, Wasm, linear memory
  and the workspace and panel patches separately.

## Measurements

With Zig 0.17.1, run `zig build -Ddiagrams=true` followed by
`zig run tools/browser_modules.zig`. Gzip level 6 is applied per asset.
Page totals include the shared scripts and exclude HTML and CSS.

| Metric | Before (`b4f8f08`) | Compiled panel (`3650164`) |
| --- | ---: | ---: |
| Inspector adapter (lines) | 161 | 125 |
| Three workspace scripts (lines) | 348 | 316 |
| Three workspace scripts (bytes) | 16,318 | 14,706 |
| All page JavaScript (bytes) | 73,576 | 71,964 |
| Wasm (bytes) | 218,742 | 258,187 |
| Page JavaScript + Wasm (gzip bytes) | 65,636 | 70,347 |
| Initial and peak Wasm linear memory (KiB) | 1,088 | 1,152 |

The workspace still produced 61,447 bytes of initial HTML in Chrome.
The inspector produced 1,948 bytes for its hidden panel. With the panel
open, moving task 3 up one position produced eight workspace commands
(143 bytes) and a separate 42-command panel patch (1,541 bytes). Selecting
the first Move command updated the hint and pressed state in two commands
(87 bytes). A repeated update while paused produced zero panel bytes.

Linear memory stayed at its initial allocation during 30 add attempts with
the inspector open, snapshot encoding and a full workspace resync. These
figures cover Wasm pages only. The [showcase guide](../workspace-showcase.md#private-inspector-hooks)
describes how to read the two render streams independently.
