import { behavior, protocol } from './behavior.js';

const { interactionFlags: flags, interactionEvent, interactionCommand } = protocol;
// Reject an older loader even when it happened to fetch the new Wasm file.
if (!flags || !interactionEvent || !interactionCommand || typeof behavior.api?.interaction !== 'function')
  throw behavior.error || new Error('Incompatible interaction protocol');
const encoder = new TextEncoder();

function decide(event, facts) {
  const command = interactionCommand[behavior.api.interaction(interactionEvent[event], facts)];
  if (!command) throw new Error('Invalid interaction command');
  return command;
}

// Use the same Zig keyboard rules as the mounted DOM host.
function dismissKey(event) {
  const {read, written} = encoder.encodeInto(event.key, behavior.key);
  if (!written || read !== event.key.length) return false;
  const modifiers = +event.ctrlKey | event.metaKey << 1 | event.altKey << 2 |
    event.shiftKey << 3 | event.isComposing << 4 | event.defaultPrevented << 5;
  return protocol.dialogCommand[behavior.api.dialog(protocol.dialogEvent.key,
    protocol.dialogPosition.outside, 0, written, modifiers)] === 'dismiss';
}

export function createInteractions({root, disclosureRoot = root, disclosures = 'details[data-disclosure]',
  closeOnAction, drawerClose = '[data-close-drawer]', dropzone, initialFocus = () => null,
  fallbackFocus = () => null, onDismiss}) {
  if (behavior.error) throw behavior.error;
  if (!root?.ownerDocument || !disclosureRoot.contains(root) || typeof onDismiss !== 'function' ||
      typeof initialFocus !== 'function' || typeof fallbackFocus !== 'function')
    throw new TypeError('Invalid interaction host');
  const document = root.ownerDocument, window = document.defaultView;
  const controller = new window.AbortController(), {signal} = controller;
  const listen = (node, type, fn, capture = false) => node.addEventListener(type, fn, {capture, signal});
  const style = document.documentElement.style, dialogs = root.getElementsByTagName('dialog');
  const layers = new Map();
  let unlocked, drawer, dragging;
  const mounted = node => !signal.aborted && node?.isConnected && root.contains(node);
  const blocked = node => !node?.matches || node.matches(':disabled,[aria-disabled=true]') || node.closest('[inert]');
  const top = () => Array.from(layers.keys()).at(-1);
  const observe = dialog => (mounted(dialog) ? flags.mounted : 0) |
    (layers.has(dialog) ? flags.tracked : 0) | (dialog.open ? flags.open : 0) |
    (dialog === top() ? flags.top : 0) | (dialog === drawer?.dialog ? flags.drawer : 0);
  const focus = node => node?.focus({preventScroll:true});
  function focusLayer(dialog) {
    const control = dialog === drawer?.dialog ? dialog.querySelector(drawerClose) : initialFocus(dialog);
    if (control && dialog.contains(control) && !blocked(control)) focus(control);
    if (!dialog.contains(document.activeElement)) focus(dialog);
  }
  function enter(dialog, opener = document.activeElement) {
    dialog.showModal();
    if (!layers.size) {
      unlocked = {overflow:style.overflow, scrollbarGutter:style.scrollbarGutter};
      Object.assign(style, {overflow:'hidden', scrollbarGutter:'stable'});
    }
    layers.set(dialog, {opener});
    focusLayer(dialog);
  }
  function close(dialog, restore = true) {
    const record = layers.get(dialog);
    if (!record) return;
    const wasTop = dialog === top();
    layers.delete(dialog);
    if (drawer?.dialog === dialog) {
      drawer.details.open = false;
      drawer = undefined;
    }
    if (dialog.open) dialog.close();
    if (!layers.size) Object.assign(style, unlocked);
    if (restore && wasTop) {
      const opener = record.opener, parent = top();
      if (mounted(opener) && !blocked(opener) && opener.checkVisibility() &&
          (!parent || parent.contains(opener))) focus(opener);
      if (parent && !parent.contains(document.activeElement)) focusLayer(parent);
      if (!parent && (document.activeElement !== opener || !mounted(opener))) focus(fallbackFocus());
    }
  }
  function sync() {
    if (signal.aborted) return;
    for (const dialog of layers.keys()) {
      if (decide('sync', observe(dialog)) === 'release' ||
          (drawer?.dialog === dialog && (!mounted(drawer.details) || !dialog.open))) close(dialog, false);
    }
    for (const dialog of dialogs) {
      if (!dialog.hasAttribute('data-open')) continue;
      const state = dialog.dataset.open;
      if (state !== 'false' && state !== 'true') throw new Error('Invalid dialog state');
      const command = decide('sync', observe(dialog) | (state === 'true' ? flags.requested : 0) |
        (dialog.contains(document.activeElement) ? flags.within : 0));
      if (command === 'show') enter(dialog);
      if (command === 'close') close(dialog);
      if (command === 'focus') focusLayer(dialog);
    }
  }
  function dismiss(event) {
    if (!layers.has(event.target)) return;
    event.preventDefault();
    const dialog = event.type === 'dialog-close' ? top() : event.target;
    const record = layers.get(dialog);
    // The DOM trap must finish processing the original key before a patch.
    window.queueMicrotask(() => {
      if (layers.get(dialog) !== record) return;
      const command = decide('dismiss', observe(dialog));
      if (command === 'close') close(dialog);
      if (command === 'request') onDismiss(dialog);
    });
  }
  listen(root, 'dialog-close', dismiss, true);
  listen(root, 'cancel', dismiss, true);
  listen(root, 'toggle', ({target:details}) => {
    if (!details.matches?.('details[data-drawer]')) return;
    const dialog = document.getElementById(details.dataset.drawer);
    if (!(dialog instanceof window.HTMLDialogElement) || !mounted(dialog) || dialog.hasAttribute('data-open')) return;
    const summary = details.querySelector(':scope > summary');
    const command = decide('drawer', observe(dialog) | (details.open ? flags.requested : 0) |
      (blocked(summary) ? flags.disabled : 0));
    if (command === 'conceal' && drawer?.details === details) close(dialog, false);
    if (command === 'show') {
      if (drawer) close(drawer.dialog, false);
      drawer = {details, dialog};
      try { enter(dialog, summary); }
      catch (error) { drawer = undefined; details.open = false; throw error; }
    }
  }, true);

  function collapse(details, restore = true) {
    if (signal.aborted || !(details instanceof window.HTMLDetailsElement) || !disclosureRoot.contains(details)) return;
    if (details === drawer?.details) return close(drawer.dialog, restore);
    details.open = false;
    if (restore) focus(details.querySelector(':scope > summary'));
  }
  listen(disclosureRoot, 'keydown', event => {
    const details = event.target.closest?.(disclosures);
    if (!details?.open || !dismissKey(event)) return;
    event.preventDefault();
    collapse(details);
  });
  listen(disclosureRoot, 'click', event => {
    const target = event.target;
    if (!target.closest) return;
    const owner = target.closest(disclosures);
    if (owner && disclosureRoot.contains(owner)) {
      const summary = target.closest('summary');
      if (summary && decide('summary', flags.mounted | (blocked(summary) ? flags.disabled : 0)) === 'prevent')
        event.preventDefault();
      const action = closeOnAction && target.closest(closeOnAction);
      if (action && decide('activate', flags.mounted | (owner.open ? flags.open : 0) |
          (blocked(action) ? flags.disabled : 0)) === 'collapse') collapse(owner);
    }
    if (drawer?.dialog.contains(target)) {
      const panel = drawer.dialog, rect = panel.getBoundingClientRect();
      const outside = target === panel && (event.clientX < rect.left || event.clientX > rect.right ||
        event.clientY < rect.top || event.clientY > rect.bottom);
      const command = decide('drawer_click', observe(panel) | (outside ? flags.outside : 0) |
        (target.closest(drawerClose) ? flags.exit : 0) | (target.closest('a[href]') ? flags.link : 0));
      if (command === 'close' || command === 'conceal') close(panel, command === 'close');
    }
  }, true);
  // Observe the active layer before an application click can remove the prompt.
  listen(document, 'click', ({target}) => {
    for (const details of disclosureRoot.querySelectorAll(disclosures)) {
      if (!details.open) continue;
      const within = details.contains(target) || (drawer?.details === details && drawer.dialog.contains(target));
      const layer = drawer?.details === details ? observe(drawer.dialog) : flags.mounted | flags.open;
      if (decide('outside', layer | (within ? flags.within : 0)) === 'conceal')
        collapse(details, false);
    }
  }, true);
  function reset() {
    if (drawer) close(drawer.dialog, false);
    for (const details of root.querySelectorAll(disclosures)) if (details.open) collapse(details, false);
    if (dragging) dragging.dataset.dragging = 'false';
    dragging = undefined;
  }

  const picker = input => input instanceof window.HTMLInputElement && input.type === 'file' && mounted(input);
  const pickerFacts = input => (picker(input) ? flags.mounted : 0) | (blocked(input) ? flags.disabled : 0);
  function pick(input) {
    if (decide('pick', pickerFacts(input)) === 'pick') input.click();
  }
  function restore(input, file) {
    if (decide('restore', pickerFacts(input)) !== 'restore') return;
    if (!file) { input.value = ''; return; }
    const transfer = new window.DataTransfer();
    transfer.items.add(file);
    input.files = transfer.files;
  }
  if (dropzone) for (const type of ['dragenter','dragover','dragleave','drop']) listen(root, type, event => {
    const zone = event.target.closest?.(dropzone);
    if (!mounted(zone)) return;
    event.preventDefault();
    const input = zone.querySelector('input[type=file]'), files = event.dataTransfer?.files;
    const command = decide(type, pickerFacts(input) | (files?.length === 1 ? flags.single : 0) |
      (event.relatedTarget instanceof window.Node && zone.contains(event.relatedTarget) ? flags.within : 0));
    if (command === 'ignore') return;
    if (dragging && dragging !== zone) dragging.dataset.dragging = 'false';
    dragging = command === 'highlight' ? zone : undefined;
    zone.dataset.dragging = String(dragging === zone);
    if (command === 'deliver') {
      input.files = files;
      input.dispatchEvent(new window.Event('change', {bubbles:true}));
    }
  });
  function dispose() {
    if (signal.aborted) return;
    reset();
    controller.abort();
    for (const dialog of Array.from(layers.keys()).reverse()) close(dialog, false);
  }
  return {sync, reset, collapse, pick, restore, dispose};
}
