# Live DOM inspector

## Capability

Let visitors see which DOM commands one interaction sends and where they
land. Demonstrate the difference between changing text, setting a property,
moving a retained row and adding or removing content. Keep the example usable
while inspecting, including on narrow screens and with a keyboard.

## Ownership and failure behavior

The workspace example owns the feature. No framework API or protocol changes.
On request, Zig summarizes the most recent render buffer without mutating it.
Count the complete stream and report its byte length, mode and a bounded
prefix of command kinds and target node IDs. Never include payloads, markup
or input values. Reject invalid framing and numeric overflow.

After a successful render the example host reads the summary only when live.
It owns the inspector DOM, target lookup, highlighting, focus and disposal.
Browser observations must never trigger another render or break recovery.
Report unavailable data in the panel, distinguish full mounts and empty
patches, and identify truncation. Treat removed nodes as unavailable.
Keep no persistent history, telemetry or references to detached subtrees.

## Acceptance

- Exercise real and malformed command streams in native tests.
- In Chrome, edit a title, move a task and verify the report against the
  retained elements. Check input identity, caret, focus and privacy.
- Verify pause, resume, close, highlight cleanup and keyboard use. Check
  desktop and phone layouts in both themes without moving the site header.
- Verify the published example journey against a project subpath.

## Example measurements

With Zig 0.17.1, the workspace's JavaScript and Wasm total 247,551 bytes,
or 52,929 bytes with each response gzipped separately. The preceding build
at `e69396d` used 233,762 and 48,154 bytes respectively. These figures
include the scripts loaded by the workspace and exclude HTML, styles,
images and other examples.

In a fresh Chrome session the initial HTML was 35,074 bytes. Moving the
initial selection up sent eight commands in 174 bytes. Linear memory
remained at 917,504 bytes from startup through 30 add attempts with
inspection after each. This measures allocated Wasm pages. It does not
measure peak stack use or the browser's memory for DOM nodes.
