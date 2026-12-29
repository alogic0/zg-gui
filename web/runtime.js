import { createDomHost, bindControls } from './dom.js';
import { behavior } from './behavior.js';

const owners = new WeakSet();
const events = ['full','patch','ready','committed','patch_failed','failure','dispose','input','reported_error'];
const commands = ['ignore','initialize','hydrate','apply','resolve','resync','reject','fail','release','forward'];

// Internal bridge shared with worker-host. A single Zig transition authorizes
// each effect. Store the state first since browser callbacks may be synchronous.
export function openRenderer({ root, hydrate, onError, onStructure, onPatch, onReady, resync }) {
  if (owners.has(root)) throw new Error('Root already has a mounted GUI');
  const dom = createDomHost({ root, onStructure, onPatch });
  owners.add(root);
  let state = 0;
  function step(event) {
    const result = behavior.api.lifecycle(state, events.indexOf(event), +!!hydrate);
    const command = commands[result & 255];
    if (result < 0 || (result >>> 8) > 6 || !command) throw new Error('Invalid lifecycle result');
    state = result >>> 8;
    return command;
  }
  function assertActive() {
    if (step('input') !== 'forward') throw new Error('GUI is not active or has been disposed');
  }
  function render(mode, read) {
    if (mode !== 0 && mode !== 1) throw new Error('Unknown render mode');
    const op = step(events[mode]);
    if (op === 'ignore') return;
    if (op === 'reject') throw new Error('Full render requires explicit resynchronization');
    if (op === 'fail') throw new Error('Premature render');
    if (op === 'apply') {
      try { dom.applyPatchStream(read()); }
      catch (error) {
        if (step('patch_failed') === 'resync') resync();
        onError(error);
      }
      return;
    }
    const bytes = read();
    if (op === 'hydrate') {
      try { dom.hydrate(bytes); }
      catch (error) { onError(error); } // hydrate already installed its fallback
    } else if (op === 'initialize') dom.initialize(bytes);
    else throw new Error('Invalid render operation');
    if (step('committed') === 'resolve') onReady?.();
  }
  function dispose() {
    if (step('dispose') !== 'release') return false;
    dom.dispose();
    owners.delete(root);
    return true;
  }
  return { dom, render, step, assertActive, dispose };
}
const requiredExports = ['init', 'resync', 'dispatch', 'setInput', 'getRenderBuffer',
  'getRenderLength', 'getRenderMode', 'getExchangeBuffer', 'getExchangeCapacity'];

// A single WASM instance owns one application. Instantiate separately for each root.
export function mount({ root, wasm, hydrate = false, onError = error => console.error(error), onStructure, onPatch }) {
  for (const name of requiredExports) {
    if (typeof wasm[name] !== 'function') throw new Error(`Missing WASM export: ${name}`);
  }
  if (!(wasm.memory instanceof WebAssembly.Memory)) throw new Error('Missing WASM memory');
  const renderer = openRenderer({ root, hydrate, onError, onStructure, onPatch,
    resync() {
      try {
        const length = wasm.resync();
        if (wasm.getRenderMode() !== 0) throw new Error('Resync did not return a full projection');
        render(length);
      } catch (error) {
        renderer.step('failure');
        api.dispose();
        throw error;
      }
    },
  });
  const window = root.ownerDocument.defaultView;
  const controller = new window.AbortController();
  const encoder = new TextEncoder();
  const decoder = new TextDecoder('utf-8', { fatal: true });
  const { assertActive } = renderer;

  function readText(pointer, length) {
    return decoder.decode(new Uint8Array(wasm.memory.buffer, pointer, length));
  }
  function writeExchange(value) {
    const capacity = wasm.getExchangeCapacity();
    const target = new Uint8Array(wasm.memory.buffer, wasm.getExchangeBuffer(), capacity);
    const { read, written } = encoder.encodeInto(value, target);
    if (read !== value.length) {
      target.fill(0, 0, written);
      throw new RangeError(`WASM exchange payload exceeds ${capacity} bytes`);
    }
    return written;
  }
  function render(length = wasm.getRenderLength()) {
    renderer.render(wasm.getRenderMode(), () => readText(wasm.getRenderBuffer(), length));
  }
  function dispatch({ action, value = 0 }) {
    assertActive();
    if (!Number.isInteger(action) || action <= 0 || action > 0xffffffff
      || !Number.isInteger(value) || value < -0x80000000 || value > 0x7fffffff)
      throw new RangeError('Invalid action or signed action value');
    render(wasm.dispatch(action, value));
  }
  function setInput({ kind, value }) {
    assertActive();
    if (!Number.isInteger(kind) || kind <= 0 || kind > 0xffffffff || typeof value !== 'string')
      throw new TypeError('Input requires a positive kind and string value');
    render(wasm.setInput(kind, writeExchange(value)));
  }
  function hostEvent({ kind, value = '' }) {
    assertActive();
    if (!Number.isInteger(kind) || kind <= 0 || kind > 0xffffffff || typeof value !== 'string')
      throw new TypeError('Host event requires a positive kind and string value');
    if (typeof wasm.hostEvent !== 'function') throw new Error('WASM does not expose optional hostEvent');
    render(wasm.hostEvent(kind, writeExchange(value)));
  }
  bindControls({ root, signal: controller.signal, onError, dispatch, setInput });
  const api = Object.freeze({
    render(length) { assertActive(); render(length); },
    dispatch, setInput, hostEvent,
    dispose() { if (renderer.dispose()) controller.abort(); },
  });
  try { render(wasm.init()); }
  catch (error) { api.dispose(); throw error; }
  return api;
}

export async function load({ root, url, wasmBytes, imports = {}, hydrate = false, onError, onStructure, onPatch }) {
  let bytes = wasmBytes;
  if (!bytes && url) {
    const response = await fetch(url);
    if (!response.ok) throw new Error(`WASM fetch failed: ${response.status}`);
    bytes = await response.arrayBuffer();
  }
  const { instance } = await WebAssembly.instantiate(bytes, imports);
  return mount({ root, wasm: instance.exports, hydrate, onError, onStructure, onPatch });
}

export async function createApp({
  root,
  wasmUrl,
  wasmBytes,
  wasmModule,
  worker = false,
  workerUrl,
  imports = {},
  hydrate = false,
  onError = error => console.error(error),
  onStructure,
  onPatch,
}) {
  const window = root.ownerDocument?.defaultView || globalThis;
  const hasWorkerSupport = typeof window.Worker === 'function';

  if (worker && hasWorkerSupport) {
    try {
      const { mountWorker } = await import('./worker-host.js');
      const app = mountWorker({
        root,
        workerUrl,
        wasmUrl,
        wasmBytes,
        wasmModule,
        imports,
        hydrate,
        onError,
        onStructure,
        onPatch,
      });
      await app.ready;
      return app;
    } catch (workerError) {
      console.warn('Web Worker startup failed; falling back to main-thread execution', workerError);
    }
  }

  let bytes = wasmBytes;
  if (!bytes && !wasmModule && wasmUrl) {
    const response = await fetch(wasmUrl);
    if (!response.ok) throw new Error(`WASM fetch failed: ${response.status}`);
    bytes = await response.arrayBuffer();
  }
  const instance = wasmModule
    ? await WebAssembly.instantiate(wasmModule, imports)
    : (await WebAssembly.instantiate(bytes, imports)).instance;
  return mount({ root, wasm: instance.exports, hydrate, onError, onStructure, onPatch });
}

