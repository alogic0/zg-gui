# 102. Keep interactive decisions in typed Zig

## Capability

Move editing policy, selection and focus intent, guide state, inspector
presentation and session feedback out of the example browser scripts.
Retain the ability to inspect the last real patch even when the guide
or diagnostic panel changes. Provide a reusable typed Zig interface for
browser editing decisions where existing APIs do not cover them.

## Ownership and failure

Zig owns transitions, validation, effects and presentation choices.
JavaScript observes browser events, validates the bridge, accesses storage,
executes DOM operations and manages browser handles. Keep instance state
isolated and bounded. The example owns its private ABI, including buffers
borrowed until the next call. No change to persistent snapshot format.

Reject unknown events and invalid data without partial effects. Failure
to inspect a render or save a session must leave editing usable. Prevent
recursive edits during patch application. Never include user input in
diagnostic labels. Preserve native keyboard, composition and drag behavior.

## Acceptance

- Cover migrated decisions and invalid paths with native tests. Exercise
  real Chrome editing, cancellation, retained focus, guide and inspector
  actions, malformed diagnostics, storage recovery and disposal.
- Enforce the browser boundary in CI with checks that detect regressions
  inside existing modules. Measure the example scripts, combined JavaScript
  and Wasm, memory and patch work after each slice. Keep code readable
  and report any gap to the estimated 40–60% script reduction.
- Verify the complete architecture and regression suites and the example
  beneath a project subpath. Document public Zig additions and ownership.
