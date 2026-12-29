// The workspace owns the summary. This view resolves its node IDs only in this mount.
const operations = {
  T: 'Set text', V: 'Set value', C: 'Set checked', A: 'Set attribute', R: 'Clear attribute',
  H: 'Replace children', J: 'Append', D: 'Remove', M: 'Move', F: 'Focus',
};
const decoder = new TextDecoder('utf-8', { fatal: true });
const u32 = n => Number.isInteger(n) && n >= 0 && n <= 0xffffffff;

function readReport(wasm) {
  const length = wasm.inspectRender();
  if (!u32(length) || !length || length > 1024) throw new Error('Invalid inspection size');
  const address = wasm.getInspectionBuffer();
  if (!u32(address)) throw new Error('Invalid inspection address');
  const bytes = new Uint8Array(wasm.memory.buffer, address, length);
  const report = JSON.parse(decoder.decode(bytes));
  const { mode, count, commands } = report;
  const renderMode = wasm.getRenderMode();
  const validMode = (mode === 'full' && renderMode === 0 && count === 0) || (mode === 'patch' && renderMode === 1);
  if (!validMode || !u32(report.bytes) || !u32(count) || count > report.bytes ||
      report.bytes !== wasm.getRenderLength() ||
      !Array.isArray(commands) || commands.length !== Math.min(count, 24) ||
      !commands.every(({ op, node }) => typeof op === 'string' && Object.hasOwn(operations, op) && u32(node)))
    throw new Error('Invalid inspection report');
  return report;
}

// Structural names only. Visible text and accessibility labels can contain user input.
function describe(element) {
  if (!element) return 'Unavailable';
  if (element.id) return '#' + element.id;
  if (element.matches('tr[data-task]')) return 'tr[data-task="' + element.dataset.task + '"]';
  if (element.classList.length) return '.' + element.classList[0];
  const parent = element.parentElement?.classList[0];
  return parent ? '.' + parent + ' › ' + element.localName : element.localName;
}

export function connectInspector({ root, wasm, signal }) {
  const panel = document.querySelector('#dom-inspector');
  if (!panel) return;
  const summary = panel.querySelector('[data-inspector-summary]');
  const hint = panel.querySelector('[data-inspector-hint]');
  const list = panel.querySelector('[data-inspector-commands]');
  const pause = panel.querySelector('[data-inspector-pause]');
  const actions = panel.querySelector('.inspector-actions');
  const next = panel.querySelector('[data-inspector-next]');
  const move = panel.querySelector('[data-inspector-move]');
  const edit = panel.querySelector('[data-inspector-edit]');
  const toggle = () => root.querySelector('[data-inspector-toggle]');
  const lookup = id => root.querySelector('[data-node-id="' + id + '"]');
  // Follow the rendered order, including filters and sorting. Use the same
  // controls as a visitor so all transitions and their effects stay in Zig.
  const nextTask = () => root.querySelector('[data-selected="true"] + tr .task-title')
    ?? root.querySelector('tr[data-selected="false"] .task-title');
  const moveControl = () => root.querySelector('[data-move]:enabled');
  let paused = false;

  function clearTargets() {
    for (const node of root.querySelectorAll('[data-inspected]')) node.removeAttribute('data-inspected');
  }

  function entry({ op, node }, target) {
    const item = document.createElement('li');
    const button = document.createElement('button');
    button.type = 'button';
    if (op) button.dataset.op = op;
    button.dataset.target = String(node);
    const action = document.createElement('strong');
    action.textContent = op ? operations[op] : target.dataset.inspectLabel;
    const name = document.createElement('code');
    name.textContent = op === 'D' ? 'Removed node' : describe(target);
    const id = document.createElement('small');
    id.textContent = 'Node ' + node;
    button.append(action, name, id);
    item.append(button);
    button.disabled = !target;
    if (op && target) target.setAttribute('data-inspected', '');
    return item;
  }

  function refresh() {
    if (panel.hidden) return;
    // Never let a diagnostic failure reach the host's patch recovery path.
    try {
      // A full resync can also replace the workspace's open button.
      const trigger = toggle();
      if (trigger?.getAttribute('aria-expanded') === 'false') trigger.setAttribute('aria-expanded', 'true');
      if (paused) return;
      clearTargets();
      const { mode, bytes, count, commands } = readReport(wasm);
      const label = mode === 'full' ? 'Full render' : count + (count === 1 ? ' command' : ' commands');
      summary.textContent = label + ' · ' + bytes + ' bytes';
      actions.hidden = false;
      next.disabled = !nextTask();
      const control = moveControl();
      move.disabled = !control || next.disabled || !root.querySelector('tr[data-selected="true"]');
      move.textContent = control?.dataset.move === 'down' ? 'Move down' : 'Move up';
      edit.disabled = !root.querySelector('#task-title')?.checkVisibility();
      if (count) {
        hint.textContent = (count > commands.length ? 'First ' + commands.length + ' shown. ' : '') + 'Select a command to locate its target.';
        list.setAttribute('aria-label', 'Commands in execution order');
        list.replaceChildren(...commands.map(command =>
          entry(command, command.op === 'D' ? null : lookup(command.node))));
      } else {
        hint.textContent = next.disabled ? 'Inspect a live element or change the workspace to see commands.'
          : 'Inspect a live element or try Next task to see Zig’s commands.';
        list.setAttribute('aria-label', 'Live workspace elements');
        const elements = [...root.querySelectorAll('[data-inspect-label][data-node-id]')].filter(el => el.checkVisibility());
        list.replaceChildren(...elements.map(el => entry({ node: el.dataset.nodeId }, el)));
      }
      panel.scrollTop = 0;
    } catch {
      clearTargets();
      list.replaceChildren();
      actions.hidden = true;
      summary.textContent = 'Report unavailable';
      hint.textContent = 'The workspace still works. Try another edit or reload the page.';
    }
  }

  function setPaused(value) {
    paused = value;
    pause.setAttribute('aria-pressed', String(paused));
    pause.textContent = paused ? 'Resume' : 'Pause';
    panel.querySelector('[data-inspector-state]').textContent = paused ? 'Paused' : 'Live';
    if (!paused) return refresh();
    clearTargets();
    actions.hidden = true;
    hint.textContent = 'This update is frozen. Resume to see the latest changes.';
    for (const button of list.querySelectorAll('button')) {
      button.removeAttribute('aria-pressed');
      button.disabled = true;
    }
  }

  function close() {
    const returnFocus = panel.contains(document.activeElement);
    panel.hidden = true;
    toggle()?.setAttribute('aria-expanded', 'false');
    clearTargets();
    list.replaceChildren();
    if (returnFocus && !signal.aborted) toggle()?.focus({ preventScroll: true });
  }

  root.addEventListener('click', event => {
    if (!event.target.closest?.('[data-inspector-toggle]')) return;
    if (!panel.hidden) return close();
    panel.hidden = false;
    setPaused(false);
    panel.querySelector('h2').focus({ preventScroll: true });
  }, { signal });
  pause.addEventListener('click', () => setPaused(!paused), { signal });
  panel.querySelector('[data-inspector-close]').addEventListener('click', close, { signal });
  document.addEventListener('keydown', event => {
    if (event.key === 'Escape' && !panel.hidden && !event.defaultPrevented) close();
  }, { signal });
  next.addEventListener('click', () => nextTask()?.click(), { signal });
  move.addEventListener('click', () => moveControl()?.click(), { signal });
  edit.addEventListener('click', () => {
    const input = root.querySelector('#task-title');
    if (!input) return;
    input.scrollIntoView({ block: 'center', behavior: 'instant' });
    input.focus({ preventScroll: true });
    input.select();
    hint.textContent = 'Type in the selected name to see Zig update the input and row.';
  }, { signal });
  list.addEventListener('click', event => {
    const button = event.target.closest('button[data-target]');
    if (!button || button.disabled || paused) return;
    const target = lookup(button.dataset.target);
    if (!target?.checkVisibility()) {
      hint.textContent = 'This target is hidden in the current layout.';
      panel.scrollTop = 0;
      return;
    }
    clearTargets();
    target.setAttribute('data-inspected', '');
    list.querySelector('[aria-pressed]')?.removeAttribute('aria-pressed');
    button.setAttribute('aria-pressed', 'true');
    hint.textContent = !button.dataset.op ? 'This is a live element. Change the workspace to trace an update.'
      : button.dataset.op === 'M'
      ? 'The same element moved. Its browser state stayed intact.'
      : 'The highlighted element received this command.';
    target.scrollIntoView({ block: 'center', behavior: 'instant' });
  }, { signal });
  signal.addEventListener('abort', close, { once: true });
  return refresh;
}
