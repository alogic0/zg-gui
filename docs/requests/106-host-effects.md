# 106. Typed browser effects and example behavior

## Scope and sequence

Keep decisions and presentation in Zig. Keep event delivery, native handles,
DOM observations, timers, storage, computed styles and Blob operations in
the host. Preserve the public application ABI and existing mount paths.

1. Reconcile requests by owner and revision. Guard focus after dialog changes,
   consume skipped revisions and suppress obsolete callbacks. Validate the
   complete browser batch before any effects.
2. Decide layout movement and entry or exit transitions in Zig. Handle
   reduced motion, bounded deadlines, interruption, reuse and disposal.
3. Decide file operation outcomes and ownership. Retain strict UTF-8 and
   byte limits, ignore superseded completions and clean up download URLs.
4. Move diagram download state, labels, filenames and SVG assembly into
   the example's Zig code. Keep the browser in charge of reading the theme
   and delivering a file. Handle failure, overlapping calls and disposal.
5. Make the chart's Zig view the single authority on width limits, rounding
   and redundant observations. Preserve retained controls and input.
6. Produce appearance colors, labels and toggling choices from Zig. Keep
   pre-paint preference lookup independent of application or Wasm startup.
7. Generate shared protocol tags and validation tables from Zig declarations.
   Check reproducibility, reject invalid wire values and ship the generated
   artifacts through both build helpers.
8. Apply automated browser responsibility checks to all shipped examples
   and runtime scripts. Document reviewed exceptions, cover regressions
   with negative fixtures and keep the existing architecture CI gate.

## Acceptance

Use bounded, named Zig types and native tests for decisions and failures.
Check focus, DOM identity, cancellations, rollback and downloads in Chrome.
Run the complete regression and architecture checks and test a consuming
package and the site under a project subpath. Measure combined JavaScript
and Wasm size, linear memory and representative patch work. Leave consumer
adoption separate from provider delivery.

## Delivery and adoption

- [Reconcile](../browser-requests.md) checks ownership and revisions after
  batch validation. [Motion](../browser-motion.md) handles interruptions and
  reusing an exiting element. [Files](../browser-files.md) decides admission
  and completion of text-file reads and downloads. All three are available
  under `gui.browser`.
- The diagram example captures the accepted source for each download. The
  chart example observes CSS pixels without writing into the draft exchange.
  The example site builds its pre-paint preferences in `examples/theme.zig`.
- The [contributor checks](../contributing.md) enforce reproducibility of
  the [shared protocol](../browser-startup.md#shared-protocol-and-manual-installation)
  and review all 22 shipped scripts. Token checks supplement code review.
- Existing application exports and build flags remain compatible. Update
  all runtime assets together. In particular, standalone request and file
  hosts need the shared behavior loader and Wasm. No consumer pin changes
  are required for the framework release.

## Measurements

Zig 0.17.1, diagrams enabled, Chrome 159. The default Showcase totals from
`zig run tools/browser_modules.zig` count each response once. The pairs are
raw bytes and gzip level 6 bytes. HTML, styles and optional modules are
excluded.

| Revision | Page JavaScript | Page Wasm | Combined |
| --- | ---: | ---: | ---: |
| Before (`672b5da`) | 78,601 / 23,695 | 271,116 / 55,660 | 349,717 / 79,355 |
| Typed effects and generated tables | 82,503 / 25,040 | 273,006 / 56,526 | 355,509 / 81,566 |

Combined gzip size increased by 2,211 bytes. The generated protocol header
accounts for 3,758 of the 3,902 additional raw JavaScript bytes. It travels
with the existing loader. The three workspace scripts are unchanged.

Initial and peak linear memory stayed at 1,216 KiB across both Wasm
instances. The workspace used 1,152 KiB during 30 add attempts, snapshot
encoding and full resynchronization. The behavior module used 64 KiB during
5,000 iterations of all three new policies. This excludes the DOM and the
JavaScript heap. Moving task 3 up took eight workspace commands (143 bytes)
and 42 inspector commands (1,541 bytes). A repeated update while paused
emitted zero panel bytes.
