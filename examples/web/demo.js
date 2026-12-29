import { load } from './runtime.js';

const root = document.querySelector('#app');
try {
  // Exposed only by this example, for the browser acceptance journey.
  window.demo = Object.freeze(await load({ root, url: './demo.wasm' }));
  root.removeAttribute('aria-busy');
} catch (error) {
  root.textContent = root.dataset.startError;
  root.removeAttribute('aria-busy');
  console.error(error);
}
