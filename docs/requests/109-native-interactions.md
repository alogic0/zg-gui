# 109. Native dialogs, disclosures and file selection

Applications with incremental DOM updates need native dialogs to retain their
opener through nested prompts, restore scroll settings after the final close
and stop holding detached nodes. Disclosures can control a modal drawer, whose
links must still work. A dropped file should reach the same native picker and
change listener as a manual selection.

Provide an optional interactions adapter and typed Zig decisions. The caller
chooses selectors, initial focus and what a dismissal request means. Zig
chooses when to show, dismiss, restore, ignore or forward from bounded facts.
The browser owns live elements, focus, file handles and event cancellation.
Never open a second copy of an existing dialog, invoke a stale callback,
restore focus to a detached target or overwrite a disabled picker. Preserve
native gestures outside the selected scope. Releasing the host must remove
listeners, clear drag feedback and release any locks it acquired.

Check invalid protocol values, repeated synchronization and nested dismissal
in native tests. Exercise real modal focus, drawer toggling, outside clicks,
Escape, disposal, file selection, replacement and rejected drops in Chromium.
Verify optional asset installation for fixed and versioned sites. Leave the
standard startup path and application-specific routing and file validation
unchanged.

## Delivery

The [adapter](../native-interactions.md) is optional. Both package install
paths passed the consumer asset check. Architecture checks, native decisions,
focused Chrome interactions and the full suite with diagrams enabled passed
with Zig 0.17.1. The new adapter is 10,676 bytes (3,237 estimated gzip).
The shared loader and Wasm together are 19,542 bytes (8,795 estimated gzip).
The example workspace imports no extra script. Decisions use fixed-size
flags and the existing keyboard buffer, allocate no Wasm memory and emit
no projection patches. The host keeps one record per open dialog and
releases listeners and handles on disposal.
