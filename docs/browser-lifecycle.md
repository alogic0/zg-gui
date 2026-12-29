# Mount and recovery

Direct and worker mounts use `gui.browser.Lifecycle.decide`. Each mount
owns its current `State`. Pass an `Observation` for each event and store
the returned state before executing the command. The decision retains no
browser handles, callbacks or render bytes.

```zig
const Lifecycle = gui.browser.Lifecycle;
const start = Lifecycle.decide(.{ .event = .full, .hydrate = true });
// start.command == .hydrate. After the DOM accepts the full render:
const live = Lifecycle.decide(.{ .state = start.state, .event = .committed });
// live.command == .resolve and live.state == .active.
```

| State | Accepted work |
| --- | --- |
| `starting` | Use the first full render to initialize or hydrate the tree. A premature patch fails startup. |
| `mounting` | Wait for the initial DOM commit before resolving readiness. |
| `active` | Forward input and apply patches. Reject an unsolicited full render. |
| `recovering` | Discard queued patches while awaiting a full render. |
| `replacing` | Commit the replacement tree before admitting new input. |
| `failed` | Ignore further work until disposal. |
| `disposed` | Ignore every event, including repeated disposal. |

## Worker readiness and failure

Set `.features = .{ .worker = true }` in either build helper to ship
`worker-host.js` and `projection-worker.js`. Enable worker execution
with `createApp({ root, wasmUrl, worker: true })`. Keep the worker and
DOM modules together when copying files manually.

Await `app.ready` when calling `mountWorker` directly. A worker's
`ready` message cannot establish that the DOM accepted its first full
render. Only a successful initial commit resolves readiness. Failure or
disposal during startup rejects the pending promise. When worker startup
fails, `createApp` releases its failed mount before retrying on the main
thread. A precompiled `WebAssembly.Module` can be reused for this retry.

## Patch recovery

If a patch fails, report `.patch_failed` once and request a full resync.
Some commands may already have modified the document. Even if the initial
mount used hydration, the recovery command is `.initialize`, which replaces
the damaged DOM. A successful replacement returns the mount to `.active`
without resolving readiness again.

Report a worker's application error as `.reported_error`. An active
mount reports the error and stays usable. During startup or recovery
the same error fails the mount. Fatal transport and DOM errors use
`.failure`. Dispose failed mounts to release listeners and handles.
