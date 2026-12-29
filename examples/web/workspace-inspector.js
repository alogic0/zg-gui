import { readView, writeView } from './workspace-session.js';

const capacity = 4096;
const uint = n => Number.isInteger(n) && n >= 0 && n <= 0xffffffff;
const text = s => typeof s === 'string' && s.length <= 180;
const labels = ['state', 'pause', 'filter', 'move', 'hint'];

function readPanel(wasm, event, detail) {
  const address = wasm.getInspectorViewBuffer();
  const length = writeView(wasm, address, capacity, event);
  const view = readView(wasm, address, wasm.inspectEvent(length, detail), capacity);
  if (view === null && event.startsWith('key.')) return null;
  const { open, paused, how, canNext, canEdit, canMove, step, controls, report, effect, value } = view;
  if (![open, paused, how, canNext, canEdit, canMove].every(b => typeof b === 'boolean') ||
      !labels.every(key => text(view[key])) || !text(view.status) ||
      !['none', 'shortcuts', 'steps'].includes(controls) ||
      ![null, 'edit', 'move', 'filter'].includes(step) || !uint(value) || value >= 10000 ||
      !['none', 'heading', 'select', 'edit', 'up', 'down', 'filter', 'guide', 'highlight', 'hidden'].includes(effect))
    throw new Error('Invalid inspector view');
  if (!open || paused || effect === 'highlight' || effect === 'hidden') {
    if (report !== null) throw new Error('Unexpected inspection report');
    return view;
  }
  const { mode, bytes, count, commands, summary, heading } = report;
  if (mode !== ['full', 'patch'][wasm.getRenderMode()] || (mode === 'full' && count !== 0) ||
      !uint(bytes) || bytes !== wasm.getRenderLength() || !uint(count) || count > bytes || report.live !== (count === 0) ||
      !text(summary) || !text(heading) || !Array.isArray(commands) || commands.length !== Math.min(count, 24) ||
      !commands.every(c => typeof c.op === 'string' && /^[TVCARHJDMF]$/.test(c.op) && uint(c.node) && text(c.label)))
    throw new Error('Invalid inspection report');
  return view;
}

// Structural selectors only. Never copy text, accessibility labels or field values.
function describe(el) {
  if (el.id) return '#' + el.id;
  if (el.dataset.field) return el.localName + '[data-field="' + el.dataset.field + '"]';
  if (el.dataset.task) return 'tr[data-task="' + el.dataset.task + '"]';
  if (el.classList.length) return '.' + el.classList[0];
  return el.localName;
}

export function connectInspector({ root, wasm, signal }) {
  const panel = document.querySelector('#dom-inspector');
  if (!panel) return;
  const part = name => panel.querySelector('[data-inspector-' + name + ']');
  const toggle = () => root.querySelector('[data-inspector-toggle]');
  const lookup = id => root.querySelector('[data-node-id="' + id + '"]');
  const list = part('commands');
  const shortcuts = panel.querySelector('.inspector-actions');
  const steps = panel.querySelector('[data-guide-controls]');
  const scroll = (el, block) => el?.scrollIntoView({ block, behavior: 'instant' });
  const clear = () => root.querySelectorAll('[data-inspected]').forEach(node => node.removeAttribute('data-inspected'));

  function entry({ op, node, label }, index) {
    const item = panel.querySelector('#inspector-entry').content.firstElementChild.cloneNode(true);
    const button = item.querySelector('button');
    const code = button.querySelector('code');
    const target = op === 'D' ? null : lookup(node);
    button.dataset.target = node;
    if (op) Object.assign(button.dataset, { op, position: index + 1 });
    if (op && target) target.setAttribute('data-inspected', '');
    if (target) code.textContent = describe(target);
    else if (op === 'D') code.textContent = code.dataset.removed;
    button.disabled = !target;
    button.querySelector('strong').textContent = label;
    button.querySelector('small span').textContent = node;
    return item;
  }

  function paint(view) {
    const { open, paused, how, step, report } = view;
    toggle().ariaExpanded = open;
    root.querySelector('[data-how-toggle]').ariaExpanded = how;
    root.querySelector('#how').hidden = !how;
    const status = root.querySelector('[data-guide-status]');
    if (status.textContent !== view.status) status.textContent = view.status;
    for (const button of [...steps.children, ...root.querySelectorAll('[data-guide]')])
      button.ariaCurrent = (button.dataset.step ?? button.dataset.guide) === step ? 'step' : null;
    if (!open && !signal.aborted && panel.contains(document.activeElement)) toggle().focus({ preventScroll: true });
    panel.hidden = !open;
    if (!open || paused || report) clear();
    if (!open) return list.replaceChildren();
    for (const key of labels) part(key).textContent = view[key];
    part('pause').ariaPressed = paused;
    part('next').disabled = !view.canNext;
    part('move').disabled = !view.canMove;
    part('edit').disabled = !view.canEdit;
    shortcuts.hidden = view.controls !== 'shortcuts';
    steps.hidden = view.controls !== 'steps';
    if (paused) for (const button of list.querySelectorAll('button')) {
      button.disabled = true;
      button.removeAttribute('aria-pressed');
    }
    if (!report) return;
    part('summary').textContent = report.summary;
    list.ariaLabel = report.heading;
    const entries = !report.live ? report.commands : [...root.querySelectorAll('[data-inspect-label][data-node-id]')]
      .filter(el => !el.closest('tr[data-selected="false"]') && el.checkVisibility())
      .map(el => ({ node: el.dataset.nodeId, label: el.dataset.inspectLabel }));
    list.replaceChildren(...entries.map(entry));
    panel.scrollTop = 0;
  }

  function send(event, button, target) {
    try {
      const view = readPanel(wasm, event, Number(button?.dataset.position ?? 0));
      if (!view) return;
      paint(view);
      const { effect, value } = view;
      const row = root.querySelector('tr[data-task="' + value + '"]');
      const field = row?.querySelector('.task-title');
      switch (effect) {
        case 'heading': return panel.querySelector('h2').focus({ preventScroll: true });
        case 'guide': return scroll(root.querySelector('#how'), 'nearest');
        case 'select': return field?.click();
        case 'edit':
          scroll(field, 'center');
          field?.focus({ preventScroll: true });
          return field?.select();
        case 'up': case 'down':
          row?.querySelector('[data-move="' + effect + '"]')?.click();
          return view.step && scroll(field, 'nearest');
        case 'filter':
          root.querySelector('.task-filters [data-value="' + value + '"]')?.click();
          return scroll(root.querySelector('.task-filters'), 'start');
        case 'highlight':
          clear();
          list.querySelector('[aria-pressed]')?.removeAttribute('aria-pressed');
          button.ariaPressed = true;
          target.setAttribute('data-inspected', '');
          return scroll(target, 'center');
        case 'hidden': panel.scrollTop = 0; break;
      }
    } catch {
      // A broken diagnostic bridge must never trigger a workspace resync.
      clear();
      list.replaceChildren();
      shortcuts.hidden = steps.hidden = true;
      for (const name of ['summary', 'hint']) part(name).textContent = part(name).dataset.fallback;
      if (event === 'close' || event === 'toggle') panel.hidden = event === 'close';
      toggle()?.setAttribute('aria-expanded', !panel.hidden);
    }
  }

  const followLink = () => { if (!signal.aborted && location.hash === '#how') send('link'); };
  queueMicrotask(followLink);
  window.addEventListener('hashchange', followLink, { signal });
  document.addEventListener('keydown', event => {
    if (!panel.hidden && !event.defaultPrevented && !event.isComposing) send('key.' + event.key);
  }, { signal });
  document.addEventListener('click', ({ target }) => {
    const button = target.closest?.('button[data-inspect],button[data-target]');
    if (!button || button.disabled || (!root.contains(button) && !panel.contains(button))) return;
    if (button.dataset.inspect) return send(button.dataset.inspect);
    const node = lookup(button.dataset.target);
    if (node?.checkVisibility()) send('locate', button, node);
    else send('hidden');
  }, { signal });
  signal.addEventListener('abort', () => send('close'), { once: true });
  return () => { if (!panel.hidden || !root.querySelector('#how')?.hidden) send('patch'); };
}
