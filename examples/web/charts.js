import { mount } from './runtime.js';

const root = document.querySelector('#app');
const controller = new AbortController();
try {
  const response = await fetch('./charts.wasm' + new URL(import.meta.url).search);
  if (!response.ok) throw new Error(`WASM fetch failed: ${response.status}`);
  const { instance } = await WebAssembly.instantiate(await response.arrayBuffer(), {});
  const wasm = instance.exports;
  if (typeof wasm.observeWidth !== 'function') throw new Error('Missing WASM export: observeWidth');
  const observer = new ResizeObserver(([entry]) => {
    if (controller.signal.aborted || !entry) return;
    const length = wasm.observeWidth(entry.contentRect.width);
    if (length) app.render(length);
  });
  const app = mount({ root, wasm });
  controller.signal.addEventListener('abort', () => {
    observer.disconnect();
    app.dispose();
  }, { once: true });
  observer.observe(root.querySelector('.chart-canvas'));
  root.querySelector('form').addEventListener('submit', event => event.preventDefault(), { signal: controller.signal });
  window.chartExample = Object.freeze({ ...app, wasm, dispose: () => controller.abort() });
  root.removeAttribute('aria-busy');
} catch (error) {
  controller.abort();
  root.textContent = root.dataset.startError;
  root.removeAttribute('aria-busy');
  console.error(error);
}
