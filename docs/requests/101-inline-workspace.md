# 101. Edit keyed rows in place

## Capability and ownership

Demonstrate editing, disclosure and ordering in a filtered keyed collection.
Use the existing template, mounted application and patch observation APIs.
No new public framework API or persistence format is required.

Zig owns row identity, validated updates, ordering, activity and projection.
The browser owns uncommitted text, focus and selection, disclosure controls,
drag events and the walkthrough of real controls. Keep the workspace bounded
to 24 rows and the existing field limits. Retain the session restore path.

## Failure behavior

Reject invalid fields, values, missing identities and impossible moves without
changing another row. Canceling an edit restores the committed value. Disabled
or empty states must leave a way to get back to the collection. Keep inspector
and persistence failures independent of editing.

## Acceptance

- Edit all fields in a row on desktop and mobile without a separate editor.
  Expose keyboard commit, cancel, traversal and movement as well as drag.
- Retain unaffected DOM nodes, valid focus and the user's position through
  edits and moves. Exercise filtering, reset, removal and reload.
- Put the inspector, an interactive guide and source link above the table.
  Show patches from real edits, moves and membership changes.
- Verify bounds, invalid input and mutation behavior in Zig, run browser
  checks against the packaged site, and record size and memory impact.

## Verification

With Zig 0.17.1, the JavaScript and Wasm loaded by the workspace total
258,696 bytes, or 55,935 bytes with each asset gzipped separately. This adds
2,475 compressed bytes to the [previous inspector](100-inspector-first-open.md).

The initial sample renders 59,526 HTML bytes. Moving the selected task up
emits eight commands in 143 bytes. Allocated Wasm linear memory stays at
1,048,576 bytes from startup through 30 add attempts, inspection after each
and a full resync. This measures the allocation, excluding browser DOM
memory and without measuring the stack high-water mark.

Native tests also exercise 24 rows with maximum escaped text from legacy
sessions, full recovery and reinsertion after filtering. Chrome tests cover
draft cancellation across a move and the report produced when a saved name
changes the sorted position of its own row.
