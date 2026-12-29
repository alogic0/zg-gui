//! One DOM event sequence exercises both delegated input transports.
const std = @import("std");
const Harness = @import("../browser_harness.zig").Harness;

test "browser dispatch: direct and worker mounts deliver only admitted clicks and edits once" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/dom.js");
    try guard.evalCheck(
        \\const { mount } = await import('/runtime.js');
        \\const { mountWorker } = await import('/worker-host.js');
        \\const html = new TextEncoder().encode(`
        \\  <button data-event="7" data-value="-42"><span>Apply</span></button>
        \\  <input data-input-kind="1">
        \\  <input data-input-kind="2" type="checkbox" data-value-format="checked">
        \\  <input data-input-kind="3" type="radio" value="blue">
        \\  <select data-input-kind="4"><option>old</option><option>new</option></select>
        \\  <button disabled data-event="8">Blocked</button><input disabled data-input-kind="5">
        \\  <div inert><button data-event="9">Inert</button><input data-input-kind="6"></div>`);
        \\for (const workerMode of [false, true]) {
        \\  const root = document.createElement('main');
        \\  document.body.append(root);
        \\  const calls = [], errors = [], onError = err => errors.push(err.message);
        \\  const memory = new WebAssembly.Memory({ initial: 1 });
        \\  new Uint8Array(memory.buffer).set(html);
        \\  const wasm = {
        \\    memory, init: () => html.length, resync: () => { throw Error('unexpected resync'); },
        \\    getRenderMode: () => calls.length ? 1 : 0, getRenderBuffer: () => 0, getRenderLength: () => 0,
        \\    getExchangeBuffer: () => 8192, getExchangeCapacity: () => 1024,
        \\    dispatch(action, value) { calls.push(['dispatch', action, value]); return 0; },
        \\    setInput(kind, length) {
        \\      calls.push(['setInput', kind, new TextDecoder().decode(new Uint8Array(memory.buffer, 8192, length))]);
        \\      return 0;
        \\    },
        \\  };
        \\  const worker = new EventTarget();
        \\  worker.postMessage = msg => {
        \\    if (msg.type === 'dispatch') calls.push([msg.type, msg.action, msg.value]);
        \\    if (msg.type === 'setInput') calls.push([msg.type, msg.kind, msg.value]);
        \\  };
        \\  const app = workerMode ? mountWorker({ root, worker, onError }) : mount({ root, wasm, onError });
        \\  if (workerMode) {
        \\    const receive = data => worker.dispatchEvent(new MessageEvent('message', { data }));
        \\    receive({ type: 'render', mode: 0, length: html.length, buffer: html.slice().buffer });
        \\    receive({ type: 'ready' });
        \\    await app.ready;
        \\  }
        \\  const click = (node, options = {}) => node.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true, ...options }));
        \\  const emit = (node, type) => node.dispatchEvent(new Event(type, { bubbles: true }));
        \\  const span = root.querySelector('span');
        \\  for (const options of [{button:1}, {button:2}, {metaKey:true}, {ctrlKey:true}, {shiftKey:true}, {altKey:true}])
        \\    assert.ok(click(span, options));
        \\  for (const node of root.querySelectorAll('button:disabled, [inert] button')) assert.ok(click(node));
        \\  for (const field of root.querySelectorAll('input:disabled, [inert] input')) {
        \\    emit(field, 'input'); emit(field, 'change');
        \\  }
        \\  assert.equal(calls.length, 0);
        \\  assert.equal(click(span), false);
        \\  assert.deepEqual(calls, [['dispatch', 7, -42]]);
        \\  const [text, check, radio, select] = root.querySelectorAll('[data-input-kind]');
        \\  text.focus(); text.value = 'draft 🧭';
        \\  emit(text, 'input');
        \\  assert.equal(calls.length, 2);
        \\  emit(text, 'change');
        \\  assert.equal(calls.length, 2);
        \\  assert.equal(document.activeElement, text);
        \\  check.checked = radio.checked = true;
        \\  select.value = 'new';
        \\  for (const field of [check, radio, select]) {
        \\    const before = calls.length;
        \\    emit(field, 'input');
        \\    assert.equal(calls.length, before);
        \\    emit(field, 'change');
        \\    assert.equal(calls.length, before + 1);
        \\  }
        \\  assert.deepEqual(calls.slice(1), [
        \\    ['setInput', 1, 'draft 🧭'], ['setInput', 2, 'true'], ['setInput', 3, 'blue'], ['setInput', 4, 'new']
        \\  ]);
        \\  app.dispose();
        \\  assert.ok(click(span));
        \\  emit(text, 'input'); emit(check, 'change');
        \\  assert.equal(calls.length, 5);
        \\  assert.deepEqual(errors, []);
        \\  root.remove();
        \\}
    );
}
