# Diagram scenes across engine versions

A newer engine can parse more diagram families than an editor advertises.
Keep the example editors limited to their supported flowchart and sequence
headers. A rejected draft must leave the prior drawing and export available
and preserve focus. The same source, node, edge and drawing limits apply.

Applications using the public `addDiagrams` helper can choose an engine and
project its typed scenes independently of the editor. Preserve the outlined
circle used for a terminal state, including changes to that attribute on a
retained shape. Keep support for older engines whose circles have no outline
field. The caller owns each scene and releases it with `deinit`. Projection
keeps the existing bounded identity storage and rollback behavior.

## Acceptance

Check class, state and entity relationship projections, outline removal,
the two-editor input policy, the packaged dependency hash, an independent
consumer and browser recovery. Record the editor's WebAssembly size, memory
and patch measurements separately from the functional results.

## Verification on Zig 0.17.1

```sh
zig build test-diagrams test-tools test-browser -Ddiagrams=true -Dbrowser-filter=diagrams -j2
```

The engine package hash, independent consumer, class and entity relationships,
state terminal outline, editor limits and browser recovery passed. Another
isolated build paired the updated adapter and editor with the previous
0.9.5 manifest and projection tests. Its eight native tests passed.

The browser journey compared the optional two-editor example at framework
revision `9111c5a` with this upgrade. The stripped WebAssembly module grew
from 213,478 to 240,218 bytes. Initial and observed peak linear memory stayed
at 2,228,224 bytes. Initial markup stayed at 12,539 bytes. Editing one label
still emitted six commands consuming 195 bytes in total. These figures
apply to this example and workload.
