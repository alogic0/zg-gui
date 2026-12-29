import { mount } from './runtime.js';
import { downloadBlob } from './response-host.js';

const root = document.querySelector('#app');
const decode = new TextDecoder('utf-8', { fatal: true });
const encode = new TextEncoder();
try {
  const response = await fetch('./diagrams.wasm' + new URL(import.meta.url).search);
  if (!response.ok) throw new Error(`WASM fetch failed: ${response.status}`);
  const { instance } = await WebAssembly.instantiate(await response.arrayBuffer(), {});
  const exports = instance.exports;
  const app = mount({ root, wasm: exports });
  const controller = new AbortController();

  function exchange() {
    return new Uint8Array(exports.memory.buffer, exports.getExchangeBuffer(), exports.getExchangeCapacity());
  }
  function readExchange(length) {
    const bytes = exchange();
    if (length <= 0 || length > bytes.length) throw new RangeError('Invalid exchange length');
    return decode.decode(bytes.subarray(0, length));
  }
  function readTheme() {
    const style = getComputedStyle(document.documentElement);
    const properties = readExchange(exports.getThemeProperties());
    const values = properties.split(' ').map(name => style.getPropertyValue(name).trim()).join('\n');
    const { read, written } = encode.encodeInto(values, exchange());
    if (read !== values.length) throw new RangeError('Theme exceeds exchange capacity');
    return written;
  }
  async function download(index) {
    if (controller.signal.aborted || !Number.isInteger(index) || index < 0 || index > 0xffffffff) return;
    const button = root.querySelector(`[data-download="${index}"]`);
    const ticket = exports.beginDownload(index, Number(document.activeElement === button));
    if (!ticket) return;
    function finish(delivered) {
      const update = exports.finishDownload(ticket, Number(delivered), Number(document.activeElement === document.body));
      if (update === 0) return;
      if (update !== 1 && update !== 2) throw new RangeError('Invalid download update');
      app.render();
      if (update === 2 && root.contains(button)) button.focus({ preventScroll: true });
    }
    app.render();
    // Let the activation handlers finish before triggering the anchor click.
    await Promise.resolve();
    if (controller.signal.aborted) return;
    try {
      const filename = readExchange(exports.prepareDownload(ticket, readTheme()));
      const svg = new Uint8Array(exports.memory.buffer, exports.getSvgBuffer(), exports.getSvgLength());
      downloadBlob(new Blob([svg], { type: 'image/svg+xml' }), filename, exports.downloadUrlLifetimeMs());
    } catch (error) {
      finish(false);
      console.error(error);
      return;
    }
    finish(true);
  }
  root.addEventListener('click', event => {
    const button = event.target.closest?.('[data-download]');
    if (!button || !root.contains(button)) return;
    const index = Number(button.dataset.download);
    if (String(index) === button.dataset.download) void download(index);
  }, { signal: controller.signal });
  root.querySelectorAll('form').forEach(form => form.addEventListener('submit', event => event.preventDefault(), { signal: controller.signal }));
  window.diagramExample = Object.freeze({ ...app, wasm: exports, download, dispose() {
    controller.abort();
    if (exports.cancelDownload()) app.render();
    app.dispose();
  } });
  root.removeAttribute('aria-busy');
} catch (error) {
  root.textContent = root.dataset.startError;
  root.removeAttribute('aria-busy');
  console.error(error);
}
