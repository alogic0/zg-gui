import { loadWorkspace, readView, writeView } from './workspace-session.js';
import { connectInspector } from './workspace-inspector.js';

const root = document.querySelector('#app');
const navigation = new AbortController();
const reveal = node => node.scrollIntoView({ block: 'nearest', behavior: 'instant' });

function focus(command) {
  const scope = root.querySelector('tr[data-selected=true]') ?? root;
  const node = scope.querySelector('[data-row-focus="' + CSS.escape(command) + '"]');
  if (!node) throw new Error('Unknown row command');
  node.focus({ preventScroll: true });
  if (node.hasAttribute('data-select-all')) node.select();
  reveal(node);
}

function connectRows(app, signal) {
  const original = new WeakMap();
  const { wasm } = app, address = wasm.getRowBuffer();
  const listen = (name, handler) => root.addEventListener(name, handler, { signal });
  function observe(event) {
    const { target, type } = event;
    if (app.isPatching() || (type === 'keydown' && event.defaultPrevented)) return;
    const row = target.closest('tr[data-task]'), menu = target.closest('.task-menu[open]');
    if (!row && !target.closest('[data-add-task]')) return;
    const id = Number(row?.dataset.task ?? 0), kind = Number(target.dataset.editKind ?? 0);
    const action = Number(target.closest('[data-event]')?.dataset.event ?? 0);
    if (type === 'focusin' && kind) original.set(target, target.value);
    function decide(name) {
      const length = writeView(wasm, address, 64, name);
      const size = wasm.rowEvent(length, id, kind, action, target.matches('[data-drag]'), !!menu,
        event.ctrlKey || event.metaKey, event.isComposing, target.value !== original.get(target), target.validity?.valid !== false);
      const command = readView(wasm, address, size, 64);
      if (typeof command !== 'string') throw new Error('Invalid row command');
      return command;
    }
    const command = decide(type === 'keydown' ? 'key:' + event.key.slice(0, 16) : type);
    if (command === 'native') return;
    if (type === 'keydown') event.preventDefault();
    switch (command) {
      case 'select': return app.dispatch({ action: Number(row.closest('#tasks').dataset.selectAction), value: id });
      case 'dismiss':
        menu.open = false;
        return menu.querySelector('summary').focus({ preventScroll: true });
      case 'up': case 'down':
        row.querySelector('[data-move="' + command + '"]').click();
        return reveal(target);
      case 'report': return target.reportValidity();
      case 'blur': return target.blur();
      case 'restore': case 'cancel':
        if (original.has(target)) target.value = original.get(target);
        if (command === 'cancel') target.blur();
        return;
      case 'commit': case 'submit': {
        const focused = target === document.activeElement;
        app.setInput({ kind, value: target.value });
        original.set(target, target.value);
        if (focused && !target.isConnected) return focus(decide('detached'));
        if (command === 'submit') target.blur();
        return;
      }
      default: focus(command);
    }
  }
  for (const name of ['focusin', 'focusout', 'keydown', 'change', 'click']) listen(name, observe);
  for (const name of ['click', 'focusin']) document.addEventListener(name, ({ target }) => {
    for (const menu of root.querySelectorAll('.task-menu[open]')) if (!menu.contains(target)) menu.open = false;
  }, { signal });
  root.addEventListener('toggle', ({ target }) => {
    if (target.matches('.task-menu[open]')) reveal(target.querySelector('div'));
  }, { signal, capture: true });

  let source, destination;
  function mark(row) {
    if (row === destination) return;
    destination?.removeAttribute('data-drop-target');
    destination = row;
    if (destination) destination.dataset.dropTarget = 'true';
  }
  listen('dragstart', event => {
    source = event.target.closest('[data-drag]:enabled')?.closest('tr');
    if (!source) return;
    event.dataTransfer.effectAllowed = 'move';
    event.dataTransfer.setData('text/plain', source.dataset.task);
  });
  listen('dragover', event => {
    if (!source?.isConnected) return;
    const row = event.target.closest('tr[data-task]');
    mark(row === source ? null : row);
    if (!destination) return;
    event.preventDefault();
    event.dataTransfer.dropEffect = 'move';
  });
  function finish() {
    mark(null);
    source = null;
  }
  listen('drop', event => {
    if (!source?.isConnected) return;
    event.preventDefault();
    const row = event.target.closest('tr[data-task]');
    if (row) app.setInput({ kind: Number(source.closest('#tasks').dataset.dropKind), value: source.dataset.task + ':' + row.dataset.task });
    finish();
  });
  listen('dragend', finish);
}

try {
  const app = await loadWorkspace({
    root, url: document.querySelector('[data-workspace-wasm]').dataset.workspaceWasm,
    createPatchListener: (wasm, refresh) => connectInspector({ root, wasm, refresh, signal: navigation.signal }),
  });
  connectRows(app, navigation.signal);
  window.workspace = Object.freeze({ ...app, dispose() {
    navigation.abort();
    app.dispose();
  } });
  root.removeAttribute('aria-busy');
} catch (error) {
  navigation.abort();
  root.textContent = root.dataset.startError;
  root.removeAttribute('aria-busy');
  console.error(error);
}
