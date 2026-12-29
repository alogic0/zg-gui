# 104. Typed decisions for shared browser behavior

## Goal

Make delegated keyboard, dialog and form decisions testable in native Zig.
Use the same decisions in the browser across application mounts and direct
DOM hosts. Keep existing event attributes and synchronous host functions.
Keep browser handles, layout queries, actual focus, storage and listeners
in the browser. Avoid adding required exports to application Wasm modules.

## Delivery order

1. Add `gui.browser.Keyboard` for shortcut matching and horizontal and
   vertical roving focus, including Home, End and wrapping. Preserve Ctrl
   and Meta aliases, distinguish shifted letters, respect composition,
   canceled events, text editing and hidden or disabled controls.
2. Add typed dialog decisions for capture, Tab boundaries, Escape and
   restoration. Keep focus inside the relevant trap. Verify nested traps,
   detached triggers and repeated open and close.
3. Add typed pristine, dirty and touched transitions. Respect hydrated
   state, canceled resets, retained controls, disposal and native values.
4. Use one overflow-safe Zig implementation of viewport slicing. Keep
   the JavaScript helper and its result shape for existing callers.
5. Project walkthrough visibility, active steps, accessibility attributes
   and save feedback from typed views. Avoid recursive saves or replacing
   the last inspected workspace patch with a presentation update.

## Ownership, limits and verification

Ship the shared logic as a small stateless Wasm module beside the host.
Package it for both build helpers and the example site. Keep observations
bounded, check results before applying effects, and never store DOM handles
or form values in the shared module. Report invalid or oversized inputs
without partial effects. Keep application and diagnostic state independent.

Document the public types and packaging requirements. Cover each capability
in native tests and Chrome. Check consumers using the build helpers, the
architecture checks, the full suite, the packaged site and desktop and
mobile journeys. Record JS and Wasm transfer sizes together, Wasm memory,
and workspace patch work. Treat timing and size measurements as advisory.
