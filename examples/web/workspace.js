import { loadWorkspace } from './workspace-session.js';
import { connectInspector } from './workspace-inspector.js';

const root = document.querySelector('#app');
const navigation = new AbortController();

function connectRows(app, signal) {
  const original = new WeakMap();
  const textField = 'input[data-edit-kind], textarea[data-edit-kind]';
  const selected = () => root.querySelector('tr[data-selected="true"]');
  const listen = (type, handler) => root.addEventListener(type, handler, { signal });

  function select(row) {
    if (!row?.isConnected || row.dataset.selected === 'true') return;
    const action = Number(row.closest('#tasks').dataset.selectAction);
    app.dispatch({ action, value: Number(row.dataset.task) });
  }

  function focusNeighbor(selector) {
    const control = selected()?.querySelector(selector)
      ?? root.querySelector('[data-add-task]:enabled') ?? root.querySelector('.empty-state button');
    control?.focus({ preventScroll: true });
    control?.scrollIntoView({ block: 'nearest', behavior: 'instant' });
  }

  function commit(field) {
    if (app.isPatching() || !field.isConnected || field.value === original.get(field)) return;
    const focused = field === document.activeElement;
    app.setInput({ kind: Number(field.dataset.editKind), value: field.value });
    if (focused && !field.isConnected) focusNeighbor('[data-field="' + field.dataset.field + '"]');
    if (!field.validity.valid && original.has(field)) field.value = original.get(field);
    if (field.matches(textField)) original.set(field, field.value);
  }

  listen('focusin', ({ target }) => {
    if (app.isPatching()) return;
    select(target.closest('tr[data-task]'));
    if (target.matches(textField)) original.set(target, target.value);
  });
  listen('change', ({ target }) => {
    if (target.matches('[data-edit-kind]')) commit(target);
  });
  listen('focusout', ({ target }) => {
    // After a DOM move the browser may already have sent its change event.
    if (target.matches(textField)) commit(target);
  });

  // Keep keyboard navigation native, including Tab and multiline editing.
  listen('keydown', event => {
    if (event.isComposing || event.defaultPrevented) return;
    const { target, key } = event;
    const menu = target.closest('.task-menu[open]');
    if (key === 'Escape' && menu) {
      event.preventDefault();
      menu.open = false;
      menu.querySelector('summary').focus({ preventScroll: true });
    } else if (target.matches(textField)) {
      if (key === 'Escape') {
        event.preventDefault();
        if (original.has(target)) target.value = original.get(target);
        target.blur();
      } else if (key === 'Enter' && (target.tagName === 'INPUT' || event.ctrlKey || event.metaKey)) {
        event.preventDefault();
        if (!target.reportValidity()) return;
        commit(target);
        target.blur();
      }
    } else if (target.matches('[data-drag]') && (key === 'ArrowUp' || key === 'ArrowDown')) {
      event.preventDefault();
      const direction = key === 'ArrowUp' ? 'up' : 'down';
      target.closest('tr').querySelector('[data-move="' + direction + '"]').click();
      target.scrollIntoView({ block: 'nearest', behavior: 'instant' });
    }
  });

  function closeOtherMenus({ target }) {
    for (const menu of root.querySelectorAll('.task-menu[open]')) {
      if (!menu.contains(target)) menu.open = false;
    }
  }
  document.addEventListener('click', closeOtherMenus, { signal });
  document.addEventListener('focusin', closeOtherMenus, { signal });
  root.addEventListener('toggle', ({ target }) => {
    if (target.matches('.task-menu[open]')) {
      target.querySelector('div').scrollIntoView({ block: 'nearest', behavior: 'instant' });
    }
  }, { signal, capture: true });
  listen('click', ({ target }) => {
    const row = target.closest('tr[data-task]');
    if (target.closest('[data-add-task]')) {
      const input = selected()?.querySelector('.task-title');
      input?.focus();
      input?.select();
    } else if (target.closest('[data-delete]')) {
      focusNeighbor('.task-menu summary');
    } else if (target.closest('.task-check') && !row.isConnected) {
      focusNeighbor('.task-check');
    } else if (target.closest('[data-move]')) {
      const menu = target.closest('.task-menu');
      if (!menu.open) return; // Keyboard and inspector shortcuts use the same buttons.
      menu.open = false;
      menu.querySelector('summary').focus();
    } else if (row && !target.closest('[data-event]')) {
      select(row);
      const toggle = target.closest('[data-notes-toggle]');
      if (!toggle) return;
      const cell = row.querySelector('.notes-cell');
      cell.hidden = !cell.hidden;
      row.dataset.notesOpen = String(!cell.hidden);
      toggle.setAttribute('aria-expanded', String(!cell.hidden));
      if (!cell.hidden) {
        const notes = cell.querySelector('textarea');
        notes.focus({ preventScroll: true });
        notes.scrollIntoView({ block: 'nearest', behavior: 'instant' });
      }
    }
  });

  // Only drags that started on an enabled grip in this mount can move a row.
  let source, destination;
  function mark(row) {
    if (row === destination) return;
    destination?.removeAttribute('data-drop-target');
    destination = row;
    if (destination) destination.dataset.dropTarget = 'true';
  }
  listen('dragstart', event => {
    const grip = event.target.closest('[data-drag]:enabled');
    if (!grip) return;
    source = grip.closest('tr');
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
  listen('drop', event => {
    if (!source) return;
    event.preventDefault();
    const row = event.target.closest('tr[data-task]');
    if (source.isConnected && row && row !== source) {
      const kind = Number(source.closest('#tasks').dataset.dropKind);
      app.setInput({ kind, value: source.dataset.task + ':' + row.dataset.task });
    }
    mark(null);
    source = null;
  });
  listen('dragend', () => {
    mark(null);
    source = null;
  });
}

try {
  const app = await loadWorkspace({
    root, url: './workspace.wasm',
    createPatchListener: wasm => connectInspector({ root, wasm, signal: navigation.signal }),
  });
  connectRows(app, navigation.signal);
  // Example-only handle for reproducible interaction and retention tests.
  window.workspace = Object.freeze({ ...app, dispose() {
    navigation.abort();
    app.dispose();
  } });
  root.removeAttribute('aria-busy');
} catch (error) {
  navigation.abort();
  root.textContent = 'The workspace could not start. Reload to try again, or check that WebAssembly is enabled.';
  root.removeAttribute('aria-busy');
  console.error(error);
}
