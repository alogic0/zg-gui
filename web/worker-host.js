import { bindControls } from './dom.js';
import { openRenderer } from './runtime.js';

export function mountWorker({
  root,
  worker,
  workerUrl,
  wasmUrl,
  wasmBytes,
  wasmModule,
  imports = {},
  hydrate = false,
  onError = error => console.error(error),
  onStructure,
  onPatch,
}) {
  const window = root.ownerDocument.defaultView;
  const controller = new window.AbortController();
  const { signal } = controller;
  let readyResolve, readyReject;
  const readyPromise = new Promise((resolve, reject) => {
    readyResolve = resolve;
    readyReject = reject;
  });
  const renderer = openRenderer({ root, hydrate, onError, onStructure, onPatch,
    onReady: readyResolve, resync: () => actualWorker.postMessage({ type: 'resync' }),
  });
  let actualWorker = worker;
  const decoder = new TextDecoder('utf-8', { fatal: true });

  function fail(error) {
    if (signal.aborted) return;
    renderer.step('failure');
    readyReject(error);
    dispose();
    onError(error);
  }

  function onMessage({ data: msg }) {
    if (signal.aborted || !msg || typeof msg !== 'object') return;
    try {
      if (msg.type === 'render') {
        const { mode, length, buffer } = msg;
        if (!(buffer instanceof ArrayBuffer) || !Number.isSafeInteger(length) || length < 0 || length > buffer.byteLength)
          throw new RangeError('Invalid worker projection buffer');
        try {
          renderer.render(mode, () => decoder.decode(new Uint8Array(buffer, 0, length)));
        } finally {
          if (!signal.aborted) actualWorker.postMessage({ type: 'recycle', buffer }, [buffer]);
        }
      } else if (msg.type === 'ready') renderer.step('ready');
      else if (msg.type === 'error') {
        const error = new Error(msg.message);
        if (msg.stack) error.stack = msg.stack;
        throw error;
      }
    } catch (error) {
      if (renderer.step('reported_error') === 'reject') onError(error);
      else fail(error);
    }
  }
  function onWorkerError(event) {
    fail(event.error || new Error(event.message || 'Worker transport failed'));
  }

  function dispatch({ action, value = 0 }) {
    renderer.assertActive();
    if (!Number.isInteger(action) || action <= 0 || action > 0xffffffff
      || !Number.isInteger(value) || value < -0x80000000 || value > 0x7fffffff) {
      throw new RangeError('Invalid action or signed action value');
    }
    actualWorker.postMessage({ type: 'dispatch', action, value });
  }

  function setInput({ kind, value }) {
    renderer.assertActive();
    if (!Number.isInteger(kind) || kind <= 0 || kind > 0xffffffff || typeof value !== 'string') {
      throw new TypeError('Input requires a positive kind and string value');
    }
    actualWorker.postMessage({ type: 'setInput', kind, value });
  }

  function dispose() {
    if (!renderer.dispose()) return;
    controller.abort();
    readyReject(new Error('Worker disposed before startup completed'));
    if (!actualWorker) return;
    if (actualWorker.onmessage === onMessage) actualWorker.onmessage = null;
    if (actualWorker.onerror === onWorkerError) actualWorker.onerror = null;
    try { actualWorker.postMessage({ type: 'dispose' }); } catch {}
    if (!worker) actualWorker.terminate?.();
  }

  try {
    actualWorker ??= new window.Worker(workerUrl || new URL('./projection-worker.js', import.meta.url), { type: 'module' });
    if (typeof actualWorker.addEventListener === 'function') {
      actualWorker.addEventListener('message', onMessage, { signal });
      actualWorker.addEventListener('error', onWorkerError, { signal });
      actualWorker.addEventListener('messageerror', onWorkerError, { signal });
    } else {
      actualWorker.onmessage = onMessage;
      actualWorker.onerror = onWorkerError;
    }
    bindControls({ root, signal, onError, dispatch, setInput });
    actualWorker.postMessage({ type: 'init', wasmUrl, wasmBytes, wasmModule, imports });
  } catch (error) { fail(error); }
  return Object.freeze({ dispatch, setInput, dispose, ready: readyPromise, worker: actualWorker, dom: renderer.dom });
}

export { mountWorker as createWorkerDomHost };
