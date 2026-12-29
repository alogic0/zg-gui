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
