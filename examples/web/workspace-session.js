import { mount } from './runtime.js';

const encoder = new TextEncoder();
const decoder = new TextDecoder('utf-8', { fatal: true });

function bytes(wasm, pointer, length, capacity) {
  if (![pointer, length, capacity].every(Number.isSafeInteger) || pointer < 0 ||
      length <= 0 || length > capacity || pointer + capacity > wasm.memory.buffer.byteLength)
    throw new RangeError('Invalid workspace buffer');
  return new Uint8Array(wasm.memory.buffer, pointer, length);
}

export function writeView(wasm, pointer, capacity, text) {
  const { read, written } = encoder.encodeInto(text, bytes(wasm, pointer, capacity, capacity));
  if (read !== text.length) throw new RangeError('Workspace input exceeds capacity');
  return written;
}

export function readText(wasm, pointer, length, capacity) {
  return decoder.decode(bytes(wasm, pointer, length, capacity));
}

export function readView(wasm, pointer, length, capacity) {
  return JSON.parse(readText(wasm, pointer, length, capacity));
}

export async function loadWorkspace({ root, url, createPatchListener }) {
  const resource = new URL(url, document.baseURI);
  const key = 'zg-gui.workspace.session:' + new URL('.', resource).pathname;
  const response = await fetch(resource);
  if (!response.ok) throw new Error('WASM fetch failed: ' + response.status);
  const { instance: { exports: wasm } } = await WebAssembly.instantiate(await response.arrayBuffer());
  const address = wasm.getSessionTextBuffer(), capacity = wasm.getSessionTextCapacity();
  const read = length => readText(wasm, address, length, capacity);
  try {
    const saved = sessionStorage.getItem(key);
    if (saved !== null) wasm.restoreStored(writeView(wasm, address, capacity, saved));
  } catch { wasm.restoreStored(0); }

  function save() {
    try {
      sessionStorage.setItem(key, read(wasm.saveStored()));
      return true;
    } catch { return false; }
  }

  // Moving a focused element may synchronously fire change and focus events.
  let patching = false;
  const mutate = method => (...args) => {
    const length = wasm[method](...args);
    patching = true;
    return length;
  };
  let present;
  function refresh() {
    try {
      const size = wasm.renderFeedback();
      if (size !== 0) present(readText(wasm, wasm.getFeedbackBuffer(), size, wasm.getFeedbackCapacity()));
    } catch {
      // Republish the leaves on the next event without repeating a task or save.
      wasm.invalidateFeedback();
    }
  }
  const inspect = createPatchListener?.(wasm, refresh);
  const app = mount({
    root, wasm: { ...wasm, dispatch: mutate('dispatch'), setInput: mutate('setInput') },
    onPatch(node, applyPresentation) {
      patching = false;
      present = applyPresentation;
      wasm.sessionFeedback(Number(save()));
      inspect?.(node);
      refresh();
    },
  });
  // The row adapter uses these exports. The public demo handle omits them.
  return Object.freeze(Object.defineProperty({ ...app, isPatching: () => patching }, 'wasm', { value: wasm }));
}
