import { createDomHost } from './dom.js';
import { readText, readView, writeView } from './workspace-session.js';

const capacity = 4096;
const uint = n => Number.isInteger(n) && n >= 0 && n <= 0xffffffff;

// Structural selectors only. Never copy text, accessibility labels or field values.
function describe(el) {
  if (el.id) return '#' + el.id;
  if (el.dataset.field) return el.localName + '[data-field="' + el.dataset.field + '"]';
  if (el.dataset.task) return 'tr[data-task="' + el.dataset.task + '"]';
  if (el.classList.length) return '.' + el.classList[0];
  return el.localName;
}

export function connectInspector({ root, wasm, signal }) {
  const host = document.querySelector('#inspector-host');
  if (!host) return;
  const dom = createDomHost({ root: host });
  const panel = () => host.querySelector('#dom-inspector');
  const toggle = () => root.querySelector('[data-inspector-toggle]');
  const lookup = id => root.querySelector('[data-node-id="' + id + '"]');
  const scroll = (el, block) => el?.scrollIntoView({ block, behavior: 'instant' });
  const clear = () => root.querySelectorAll('[data-inspected]').forEach(node => node.removeAttribute('data-inspected'));
  const output = size => readText(wasm, wasm.getInspectorBuffer(), size, wasm.getInspectorCapacity());
  function initialize(size) {
    dom.initialize(output(size));
    if (!panel()) throw new Error('Missing inspector root');
    host.hidden = false;
  }
  try { initialize(wasm.initInspector()); }
  catch { host.hidden = true; }

  function observe(id, node, label = '') {
    const length = node ? writeView(wasm, wasm.getInspectorViewBuffer(), capacity, label + '\t' + describe(node)) : 0;
    if (!uint(id) || !wasm.observeInspectorTarget(id, length)) throw new Error('Invalid inspector target');
  }

  function send(event, button, target) {
    try {
      if (host.hidden || !panel()) initialize(wasm.unavailableInspector());
      const address = wasm.getInspectorViewBuffer();
      const length = writeView(wasm, address, capacity, event);
      const size = wasm.inspectEvent(length, Number(button?.dataset.position ?? 0));
      const view = readView(wasm, address, size, capacity);
      if (view === null && event.startsWith('key.')) return;
      const { open, how, step, status, effect, value, targets } = view;
      if (typeof open !== 'boolean' || typeof how !== 'boolean' || typeof status !== 'string' || status.length > 180 ||
          ![null, 'edit', 'move', 'filter'].includes(step) || !uint(value) || value >= 10000 ||
          (event === 'patch' && effect !== 'none') ||
          !['none', 'heading', 'select', 'edit', 'up', 'down', 'filter', 'guide', 'highlight', 'hidden'].includes(effect) ||
          (targets !== null && (!Array.isArray(targets) || targets.length > 24 || !targets.every(uint))))
        throw new Error('Invalid inspector request');

      if (targets?.length) {
        for (const id of targets) observe(id, lookup(id));
      } else if (targets) {
        for (const el of root.querySelectorAll('[data-inspect-label][data-node-id]'))
          if (!el.closest('tr[data-selected="false"]') && el.checkVisibility())
            observe(Number(el.dataset.nodeId), el, el.dataset.inspectLabel);
      }
      const patch = wasm.renderInspector();
      if (!open && !signal.aborted && host.contains(document.activeElement)) toggle().focus({ preventScroll: true });
      if (patch !== 0) dom.applyPatchStream(output(patch));
      if (!panel() || panel().hidden === open) throw new Error('Inconsistent inspector state');
      if (targets || effect === 'hidden') panel().scrollTop = 0;
      if (effect !== 'hidden') clear();
      if (targets?.length) for (const item of host.querySelectorAll('[data-op]:enabled'))
        lookup(item.dataset.target)?.setAttribute('data-inspected', '');

      // The workspace toolbar, guide and focused row belong to the other root.
      toggle().ariaExpanded = open;
      root.querySelector('[data-how-toggle]').ariaExpanded = how;
      root.querySelector('#how').hidden = !how;
      const message = root.querySelector('[data-guide-status]');
      if (message.textContent !== status) message.textContent = status;
      for (const action of root.querySelectorAll('[data-guide]'))
        action.ariaCurrent = action.dataset.guide === step ? 'step' : null;
      const row = root.querySelector('tr[data-task="' + value + '"]');
      const field = row?.querySelector('.task-title');
      switch (effect) {
        case 'heading': return panel().querySelector('h2').focus({ preventScroll: true });
        case 'guide': return scroll(root.querySelector('#how'), 'nearest');
        case 'select': return field?.click();
        case 'edit':
          scroll(field, 'center');
          field?.focus({ preventScroll: true });
          return field?.select();
        case 'up': case 'down':
          row?.querySelector('[data-move="' + effect + '"]')?.click();
          return step && scroll(field, 'nearest');
        case 'filter':
          root.querySelector('.task-filters [data-value="' + value + '"]')?.click();
          return scroll(root.querySelector('.task-filters'), 'start');
        case 'highlight':
          target.setAttribute('data-inspected', '');
          return scroll(target, 'center');
      }
    } catch {
      // Even a partial diagnostic patch must never resynchronize the workspace.
      clear();
      try {
        initialize(wasm.unavailableInspector());
        toggle().ariaExpanded = !panel().hidden;
      } catch { host.hidden = true; }
    }
  }

  const followLink = () => { if (!signal.aborted && location.hash === '#how') send('link'); };
  queueMicrotask(followLink);
  window.addEventListener('hashchange', followLink, { signal });
  document.addEventListener('keydown', event => {
    if (panel()?.hidden === false && !event.defaultPrevented && !event.isComposing) send('key.' + event.key);
  }, { signal });
  document.addEventListener('click', ({ target }) => {
    const button = target.closest?.('button[data-inspect],button[data-target]');
    if (!button || button.disabled || (!root.contains(button) && !host.contains(button))) return;
    if (button.dataset.inspect) return send(button.dataset.inspect);
    const node = lookup(button.dataset.target);
    if (node?.checkVisibility()) send('locate', button, node);
    else send('hidden');
  }, { signal });
  signal.addEventListener('abort', () => { send('close'); dom.dispose(); }, { once: true });
  return () => { if (host.hidden || !panel()?.hidden || !root.querySelector('#how')?.hidden) send('patch'); };
}
