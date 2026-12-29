//! Deterministic transport failures exercise the actual worker DOM adapter.
const std = @import("std");
const Harness = @import("../browser_harness.zig").Harness;

const fixture =
    \\const { mountWorker } = await import('/worker-host.js');
    \\const root = document.createElement('main');
    \\document.body.append(root);
    \\const markup = '<input data-node-id="1"><p data-node-id="2">initial</p>';
    \\function start(hydrate = false) {
    \\  const worker = new EventTarget(), sent = [], errors = [];
    \\  worker.postMessage = msg => sent.push(msg.type);
    \\  const receive = data => worker.dispatchEvent(new MessageEvent('message', { data }));
    \\  function render(mode, text) {
    \\    const bytes = new TextEncoder().encode(text);
    \\    receive({ type:'render', mode, length: bytes.length, buffer: bytes.buffer });
    \\  }
    \\  const app = mountWorker({ root, worker, hydrate, onError: error => errors.push(error.message) });
    \\  const fixture = { app, worker, sent, errors, receive, render, status:'pending' };
    \\  fixture.done = app.ready.then(() => fixture.status = 'ready', () => fixture.status = 'rejected');
    \\  return fixture;
    \\}
    \\
;

test "browser lifecycle: worker readiness waits for the DOM and recovery replaces hydrated nodes" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/dom.js");
    try guard.evalCheck(fixture ++
        \\root.innerHTML = markup;
        \\const field = root.firstElementChild, label = root.lastElementChild;
        \\field.focus(); field.value = 'draft';
        \\const f = start(true);
        \\f.receive({ type:'ready' });
        \\await Promise.resolve();
        \\assert.equal(f.status, 'pending');
        \\f.render(0, markup);
        \\assert.equal(await f.done, 'ready');
        \\assert.ok(document.activeElement === field && field.value === 'draft');
        \\f.render(0, '<p>unexpected</p>');
        \\assert.equal(f.errors.length, 1);
        \\assert.equal(root.firstElementChild, field);
        \\f.render(1, 'T\t2\t"patched"\n');
        \\assert.equal(label.textContent, 'patched');
        \\f.render(1, 'T\t99\t"missing target"\n');
        \\assert.equal(f.errors.length, 2);
        \\f.render(1, 'T\t2\t"stale"\n');
        \\f.render(1, 'T\t99\t"second missing target"\n');
        \\assert.equal(label.textContent, 'patched');
        \\assert.equal(f.errors.length, 2);
        \\assert.equal(f.sent.filter(type => type === 'resync').length, 1);
        \\f.render(0, '<p data-node-id="2">recovered</p>');
        \\assert.ok(!field.isConnected && !label.isConnected);
        \\assert.equal(root.textContent, 'recovered');
        \\f.receive({ type:'error', message:'rejected input' });
        \\assert.equal(f.errors.at(-1), 'rejected input');
        \\f.render(1, 'T\t2\t"current"\n');
        \\assert.equal(root.textContent, 'current');
        \\f.app.dispose();
        \\const next = start();
        \\next.render(0, markup);
        \\assert.equal(await next.done, 'ready');
        \\f.render(1, 'T\t2\t"late"\n');
        \\assert.equal(root.textContent, 'initial');
        \\next.app.dispose();
        \\root.remove();
    );
}

test "browser lifecycle: failed and disposed starts settle readiness and ignore late effects" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/dom.js");
    try guard.evalCheck(fixture ++
        \\for (const cancel of [
        \\  f => f.app.dispose(),
        \\  f => f.receive({ type:'error', message:'startup failed' }),
        \\  f => f.worker.dispatchEvent(new ErrorEvent('error', { message:'worker failed' })),
        \\  f => f.render(1, 'T\t1\t"premature"\n'),
        \\]) {
        \\  const f = start();
        \\  cancel(f);
        \\  await Promise.resolve();
        \\  assert.equal(f.status, 'rejected');
        \\  f.receive({ type:'ready' });
        \\  f.render(0, markup);
        \\  assert.equal(root.childElementCount, 0);
        \\  f.app.dispose();
        \\}
        \\const f = start();
        \\f.render(0, markup);
        \\assert.equal(await f.done, 'ready');
        \\f.render(1, 'T\t99\t"invalid patch"\n');
        \\f.receive({ type:'error', message:'resync failed' });
        \\f.render(0, '<p>late recovery</p>');
        \\assert.equal(root.textContent, 'initial');
        \\assert.equal(f.sent.filter(type => type === 'resync').length, 1);
        \\f.app.dispose();
        \\root.remove();
    );
}

test "browser lifecycle: failed owned worker releases the root before precompiled fallback" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/dom.js");
    try guard.evalCheck(
        \\const { createApp } = await import('/runtime.js');
        \\const wasmModule = await WebAssembly.compile(await (await fetch('/demo.wasm')).arrayBuffer());
        \\const root = document.createElement('main');
        \\document.body.append(root);
        \\const Worker = window.Worker;
        \\const sent = [];
        \\let stopped = false;
        \\try {
        \\  window.Worker = class extends EventTarget {
        \\    postMessage(msg) {
        \\      sent.push(msg.type);
        \\      if (msg.type === 'init') queueMicrotask(() =>
        \\        this.dispatchEvent(new ErrorEvent('error', { message:'simulated worker failure' })));
        \\    }
        \\    terminate() { stopped = true; }
        \\  };
        \\  const app = await createApp({ root, wasmModule, worker:true, onError() {} });
        \\  assert.ok(stopped && sent.includes('init'));
        \\  const count = root.querySelector('.counter output');
        \\  assert.equal(count.textContent, '0');
        \\  root.querySelector('[data-event="1"]').click();
        \\  assert.equal(count.textContent, '1');
        \\  assert.ok(!sent.includes('dispatch'));
        \\  app.dispose();
        \\  const next = await createApp({ root, wasmModule });
        \\  root.querySelector('[data-event="1"]').click();
        \\  assert.equal(root.querySelector('.counter output').textContent, '1');
        \\  next.dispose();
        \\} finally {
        \\  window.Worker = Worker;
        \\  root.remove();
        \\}
    );
}

test "browser lifecycle: disposal cancels in-flight worker initialization and recycling" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/dom.js");
    try guard.evalCheck(
        \\const { createProjectionRunner } = await import('/projection-worker.js');
        \\const wasmBytes = await (await fetch('/demo.wasm')).arrayBuffer();
        \\const sent = [];
        \\const runner = createProjectionRunner({ postMessage: msg => sent.push(msg.type) });
        \\const pending = runner.handleMessage({ type: 'init', wasmBytes });
        \\runner.dispose();
        \\await pending;
        \\await runner.handleMessage({ type: 'recycle', buffer: new ArrayBuffer(80) });
        \\assert.equal(runner.getPoolSize(), 0);
        \\assert.deepEqual(sent, []);
    );
}
