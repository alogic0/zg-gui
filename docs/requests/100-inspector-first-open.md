# Useful inspection before the first edit

## Capability

Show real, selectable elements as soon as the inspector opens on a full
render or an empty patch. Let a visitor get a real update with one click,
without having to invent and enter a new task name.

## Ownership and limits

The example template names the elements and exposes its existing move
controls. The browser resolves visible elements in the current mount and
forwards shortcuts to existing workspace controls. Zig retains ownership
of selection, reordering, edits and command reporting. Opening or locating
an element must leave the task data alone. No new framework API.

## Acceptance

- Distinguish live elements from actual commands. Never manufacture a patch
  or show form values. Keep the full byte count and zero-command reports.
- Offer selection, movement and editing when the workspace permits them.
  Explain that typing triggers a patch. Unavailable actions must be safe
  with a filtered list, a single row, no selection or a paused inspector.
- Verify a real command on the first click, highlight cleanup, retained
  identity, pause and keyboard access on desktop and narrow screens.

## Verification

With the sample tasks, opening the panel offered seven real targets.
Selecting the next task sent 10 commands in 284 bytes. Moving that task
up sent eight commands in 174 bytes. Merely opening the panel or locating
an element sent no workspace commands.

With Zig 0.17.1, workspace JavaScript and Wasm totaled 249,494 bytes,
or 53,460 bytes with each asset gzipped separately. The compressed total
increased by 531 bytes from the first inspector release.
