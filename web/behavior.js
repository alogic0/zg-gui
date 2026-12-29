// All DOM hosts in this module share a stateless Zig instance. Keep the
// module importable on failure so startup can report errors on the app root.
async function loadBehavior() {
  const url = new URL('./behavior.wasm', import.meta.url);
  url.search = new URL(import.meta.url).search;
  const response = await fetch(url, { redirect: 'error' });
  if (!response.ok) throw new Error('Browser behavior Wasm failed: ' + response.status);
  const { instance: { exports: api } } = await WebAssembly.instantiate(await response.arrayBuffer());
  for (const name of ['matches', 'rove', 'dialog', 'formState', 'windowSlice', 'fileOperation', 'motion', 'reconcile', 'dateTime', 'hydration', 'navigationPop', 'navigationDelta', 'navigationScroll', 'navigationTraverse', 'lifecycle', 'optimistic', 'observedSize', 'routeEvent'])
    if (typeof api[name] !== 'function') throw new Error('Missing behavior export: ' + name);
  const key = new Uint8Array(api.memory.buffer, api.keyBuffer(), api.keyCapacity());
  const text = new Uint8Array(api.memory.buffer, api.textBuffer(), api.textCapacity());
  return { api, key, text };
}

export const behavior = await loadBehavior().catch(error => ({ error }));
