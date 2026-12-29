import { createNodeRegistry } from './node-registry.js';
import { localDatetime, localTimeLabel, applyInitialTimeFormats, declaredInputValue } from './local-datetime.js';

import { behavior } from './behavior.js';

// Numeric tags mirror gui.browser.Dialog. Each call returns one finite effect.
const dialogEvent = { open: 0, focusIn: 1, key: 2, close: 3 };
const dialogPosition = { outside: 0, first: 1, last: 2, single: 3, inside: 4 };
const dialogCommand = ['native', 'first', 'last', 'container', 'dismiss', 'remember', 'restore', 'forget'];
const encoder = new TextEncoder();
function write(buffer, text) {
  const { read, written } = encoder.encodeInto(text, buffer);
  return read === text.length ? written : -1;
}

function keyFlags(event, editing) {
  return +event.ctrlKey | event.metaKey << 1 | event.altKey << 2 | event.shiftKey << 3 |
    event.isComposing << 4 | event.defaultPrevented << 5 | editing << 6;
}

const decoder = new TextDecoder('utf-8');
function toText(payload) {
  if (typeof payload === 'string') return payload;
  if (payload instanceof Uint8Array) return decoder.decode(payload);
  if (payload instanceof ArrayBuffer) return decoder.decode(new Uint8Array(payload));
  return String(payload);
}

export function calculateWindowSlice({ scrollTop = 0, viewportHeight = 0, itemHeight = 40, totalItems = 0, overscan = 3 } = {}) {
  if (behavior.error) throw behavior.error;
  const uint = n => Number.isInteger(n) && n >= 0 && n <= 0xffffffff;
  if (!uint(totalItems) || !uint(overscan) || ![scrollTop, viewportHeight, itemHeight].every(Number.isFinite))
    return { startIndex: 0, endIndex: 0, topSpacer: 0, bottomSpacer: 0, totalHeight: 0 };
  const { api } = behavior;
  const address = api.windowSlice(scrollTop, viewportHeight, itemHeight, totalItems, overscan);
  const [startIndex, endIndex, topSpacer, bottomSpacer, totalHeight] = new Float64Array(api.memory.buffer, address, 5);
  if (!uint(startIndex) || !uint(endIndex) || startIndex > endIndex || endIndex > totalItems ||
      ![topSpacer, bottomSpacer, totalHeight].every(n => Number.isFinite(n) && n >= 0 && n <= 0xffffffff))
    throw new Error('Invalid window slice');
  return { startIndex, endIndex, topSpacer, bottomSpacer, totalHeight };
}

// Both transports observe the same controls and dispatch the same Zig decisions.
export function bindControls({ root, signal, onError, dispatch, setInput }) {
  function route(event) {
    try {
      const click = event.type === 'click';
      const el = event.target.closest?.(click ? '[data-event]' : '[data-input-kind]');
      if (!el || !root.contains(el)) return;
      const kind = el.tagName === 'SELECT' ? 1 : el.type === 'checkbox' ? 2 : el.type === 'radio' ? 3 : 0;
      const modified = event.metaKey || event.ctrlKey || event.shiftKey || event.altKey;
      const flags = +el.matches(':disabled,[disabled]') | !!el.closest('[inert]') << 1 |
        (event.button === 0) << 2 | modified << 3 | event.defaultPrevented << 4;
      const command = behavior.api.routeEvent(click ? 0 : event.type === 'input' ? 1 : 2, kind, flags);
      if (command === 0) return;
      if (command === 1 && click) {
        event.preventDefault();
        dispatch({ action: Number(el.dataset.event), value: Number(el.dataset.value || 0) });
      } else if (command === 2 && !click) {
        setInput({ kind: Number(el.dataset.inputKind), value: declaredInputValue(el) });
      } else throw new Error('Invalid dispatch command');
    } catch (error) { onError(error); }
  }
  for (const type of ['click', 'input', 'change']) root.addEventListener(type, route, { signal });
}

// Only this module writes the DOM after initialization. Hooks bind host-owned
// capabilities to explicitly introduced subtrees; they do not choose UI state.
export function createDomHost({ root, onStructure = () => {}, onPatch = () => {} }) {
  if (behavior.error) throw behavior.error;
  const { api } = behavior;
  const document = root.ownerDocument;
  const window = document.defaultView;
  let patchTextFocus = null;
  const nodes = createNodeRegistry({ root });
  const patchNode = nodes.get;
  let disposed = false;

  // Attribute names Zig is allowed to set through the A/R operations. Names
  // are Zig literals, so this is defense in depth: an unexpected name fails
  // the stream (and resyncs) instead of reaching setAttribute.
  const attributePattern = /^(?:filter|stdDeviation|marker-start|marker-mid|marker-end|stroke-dasharray|text-anchor|dx|dy|viewBox|d|fill|stroke|stroke-width|x|y|x1|x2|y1|y2|cx|cy|r|rx|ry|width|height|points|transform|id|for|class|lang|dir|hidden|disabled|required|readonly|datetime|draggable|inert|role|title|href|src|alt|type|name|placeholder|autofocus|autocomplete|min|max|step|minlength|maxlength|colspan|rowspan|aria-[a-z]+(?:-[a-z]+)*|data-[a-z]+(?:-[a-z]+)*)$/;

  function scrollPosition(value, target) {
    if (!(target instanceof window.HTMLElement) || !/^(0|[1-9][0-9]*)$/.test(value) || Number(value) > 16777216) {
      throw new Error('Zig scroll position requires an HTML element and bounded nonnegative pixels');
    }
    return Number(value);
  }
  // Custom properties declared in a data-style-vars attribute
  // ("--bar-width:37;--chart-first:12"). Inline style attributes are blocked
  // by the page's style-src policy; CSSOM writes are not, so Zig declares
  // the values and the host applies them. Names and values are bounded.
  function applyDeclaredStyles(scope) {
    const elements = scope.matches?.("[data-style-vars]") ? [scope] : [];
    elements.push(...scope.querySelectorAll("[data-style-vars]"));
    for (const element of elements) {
      for (const declaration of element.getAttribute("data-style-vars").split(";")) {
        const separator = declaration.indexOf(":");
        if (separator <= 0) continue;
        const property = declaration.slice(0, separator).trim();
        const value = declaration.slice(separator + 1).trim();
        if (!/^--[a-z][a-z0-9-]*$/.test(property) || !/^-?[0-9]+(?:\.[0-9]+)?(?:px|%)?$/.test(value)) {
          throw new Error(`Zig declared an unsupported style variable: ${declaration}`);
        }
        element.style.setProperty(property, value);
      }
    }
    const scrollers = scope.matches?.('[data-scroll-top]') ? [scope] : [];
    scrollers.push(...scope.querySelectorAll('[data-scroll-top]'));
    for (const node of scrollers) node.scrollTop = scrollPosition(node.getAttribute('data-scroll-top'), node);
  }

  // Zig declares the controlled value; structural option changes must restore it.
  function applySelectValues(scope) {
    const selector = 'select[data-select-value], select[data-select-values]';
    const nodes = scope.matches?.(selector) ? [scope] : [];
    nodes.push(...scope.querySelectorAll(selector));
    const parent = scope.closest?.(selector);
    if (parent && !nodes.includes(parent)) nodes.push(parent);
    for (const select of nodes) {
      if (select.multiple && select.dataset.selectValues !== undefined) {
        const raw = select.dataset.selectValues;
        const values = new Set(raw ? raw.split('\x1f') : []);
        for (const opt of select.options) {
          opt.selected = values.has(opt.value);
        }
      } else if (select.dataset.selectValue !== undefined) {
        select.value = select.dataset.selectValue;
      }
    }
  }
  function applyDeclaredProviders(scope) { onStructure(scope); }
  function applyWindowScrollers(scope) {
    const scrollers = scope.matches?.('[data-window-item-height]') ? [scope] : [];
    scrollers.push(...scope.querySelectorAll('[data-window-item-height]'));
    for (const container of scrollers) {
      const itemHeight = Number(container.getAttribute('data-window-item-height') || 40);
      const overscan = Number(container.getAttribute('data-window-overscan') || 3);
      container.style.setProperty('--window-item-height', `${itemHeight}px`);
      container.style.setProperty('--window-overscan', `${overscan}`);
    }
  }

  const controlSelector = 'input:not([type=button],[type=submit],[type=reset],[type=image]), textarea, select';
  const formFlags = ['data-pristine', 'data-dirty', 'data-touched'];
  const formEvent = { mount: 0, input: 1, change: 1, blur: 2, reset: 3, canceled: 4 };
  const resets = new Map();

  function updateControl(control, observation) {
    const before = formFlags.reduce((bits, name, i) => bits | (control.getAttribute(name) === 'true') << i, 0);
    const after = api.formState(observation, before);
    if (![1, 2, 5, 6].includes(after)) throw new Error('Invalid form state');
    formFlags.forEach((name, i) => {
      if (after & (1 << i)) {
        if (control.getAttribute(name) !== 'true') control.setAttribute(name, 'true');
      } else if (control.hasAttribute(name)) control.removeAttribute(name);
    });
  }

  function applyFormStates(scope) {
    if (scope.matches?.(controlSelector)) updateControl(scope, formEvent.mount);
    for (const control of scope.querySelectorAll(controlSelector)) updateControl(control, formEvent.mount);
  }

  // Cancellation is only known after dispatch. Flush an accepted reset
  // before an edit in the same task, so the deferred work cannot erase it.
  function finishReset(form) {
    const pending = resets.get(form);
    if (!pending || pending.event.eventPhase !== 0) return;
    resets.delete(form);
    const observation = pending.event.defaultPrevented ? formEvent.canceled : formEvent.reset;
    for (const control of pending.controls)
      if (root.contains(control) && control.form === form) updateControl(control, observation);
  }

  function handleReset(event) {
    const form = event.target;
    if (!(form instanceof window.HTMLFormElement)) return;
    finishReset(form);
    const controls = [...form.elements].filter(el => root.contains(el) && el.matches(controlSelector));
    resets.set(form, { event, controls });
    // A native reset button can run a microtask checkpoint between listeners.
    queueMicrotask(() => event.eventPhase ? window.setTimeout(() => finishReset(form), 0) : finishReset(form));
  }

  function handleControl(event) {
    const control = event.target;
    if (!control.matches?.(controlSelector) || !root.contains(control)) return;
    finishReset(control.form);
    updateControl(control, formEvent[event.type]);
  }

  const observedElements = new Set();
  const pendingSizes = new Map();
  let resizeObserver = null;
  let resizeFrame = null;

  function flushObservedSizes() {
    resizeFrame = null;
    const updates = Array.from(pendingSizes);
    pendingSizes.clear();
    for (const [target, { spec, size }] of updates) {
      if (!target.isConnected || !root.contains(target) || target.getAttribute('data-observe-size') !== spec) continue;
      if (target.getAttribute('data-size') !== size) target.setAttribute('data-size', size);
    }
  }

  function handleResizeEntries(entries) {
    for (const entry of entries) {
      const target = entry.target;
      if (!(target instanceof window.HTMLElement)) continue;
      const spec = target.getAttribute('data-observe-size');
      if (!spec) continue;
      const length = write(behavior.text, spec);
      const n = api.observedSize(length, entry.contentRect.width);
      if (!n || n > behavior.text.length) {
        pendingSizes.delete(target);
        continue;
      }
      pendingSizes.set(target, { spec, size: decoder.decode(behavior.text.subarray(0, n)) });
    }
    if (pendingSizes.size && resizeFrame === null) resizeFrame = window.requestAnimationFrame(flushObservedSizes);
  }

  function applyObservedSizes(scope) {
    if (typeof window.ResizeObserver !== 'function') return;
    if (!resizeObserver) {
      resizeObserver = new window.ResizeObserver(handleResizeEntries);
    }
    const selector = '[data-observe-size]';
    const elements = scope.matches?.(selector) ? [scope] : [];
    elements.push(...scope.querySelectorAll(selector));
    for (const el of elements) {
      if (!observedElements.has(el)) {
        observedElements.add(el);
        resizeObserver.observe(el);
      }
    }
  }

  const hydratedIslands = new WeakSet();
  const registrations = new Map();
  const canObserve = typeof window.IntersectionObserver === 'function';
  const triggers = ['scan', 'intersecting', 'outside', 'idle', 'cancel'];
  const commands = ['ignore', 'observe', 'schedule', 'activate', 'cancel'];

  function islandEvent(island, event, token) {
    const old = registrations.get(island);
    const mode = island.dataset.hydrate === 'visible' ? 1 : island.dataset.hydrate === 'idle' ? 2 : 0;
    const flags = +(island.isConnected && root.contains(island)) |
      (hydratedIslands.has(island) || island.dataset.hydrated === 'true') << 1 |
      disposed << 2 | canObserve << 3 | (token !== undefined && old !== token) << 4;
    const op = commands[api.hydration(triggers.indexOf(event), mode, old?.mode ?? 0, flags)];
    if (!op) throw new Error('Invalid hydration command');
    if (op === 'ignore') return;
    if (old) {
      registrations.delete(island);
      old.cancel();
    }
    if (op === 'cancel') return;
    if (op === 'activate') {
      hydratedIslands.add(island);
      island.dataset.hydrated = 'true';
      island.dispatchEvent(new window.CustomEvent('zg:hydrate', { bubbles: true, detail: { island } }));
      return;
    }
    // Bind callbacks to one registration, including after a same-mode remount.
    const next = { mode };
    const idle = () => islandEvent(island, 'idle', next);
    if (op === 'observe') {
      const observer = new window.IntersectionObserver(entries => {
        for (const entry of entries) islandEvent(island, entry.isIntersecting ? 'intersecting' : 'outside', next);
      }, { rootMargin: '100px' });
      next.cancel = () => observer.unobserve(island);
      observer.observe(island);
    } else if (typeof window.requestIdleCallback === 'function') {
      const id = window.requestIdleCallback(idle);
      next.cancel = () => window.cancelIdleCallback?.(id);
    } else {
      const id = window.setTimeout(idle, 50);
      next.cancel = () => window.clearTimeout(id);
    }
    registrations.set(island, next);
  }

  function releaseIslands(scope, childrenOnly = false) {
    if (childrenOnly && !scope.childElementCount) return;
    for (const island of registrations.keys())
      if (scope === root || (scope.contains(island) && (!childrenOnly || scope !== island))) islandEvent(island, 'cancel');
  }

  function applyIslandHydration(scope) {
    if (scope.matches?.('[data-hydrate]')) islandEvent(scope, 'scan');
    for (const island of scope.querySelectorAll('[data-hydrate]')) islandEvent(island, 'scan');
  }

  const layoutElements = new Set();
  function registerLayoutElements(scope) {
    const selector = '[data-layout-id]';
    const elements = scope.matches?.(selector) ? [scope] : [];
    elements.push(...scope.querySelectorAll(selector));
    for (const el of elements) layoutElements.add(el);
  }

  const flipFirst = new Map();
  const motions = new Map();
  const reduced = window.matchMedia?.('(prefers-reduced-motion: reduce)');
  // Numeric tags mirror gui.browser.Motion.
  const motionEvents = ['layout','frame','remove','reuse','end','cancel','capture'];
  const motionPhases = ['idle','invert','playing','exiting','entering'];
  const motionCommands = ['ignore','invert','play','remove','exit','enter','release'];

  function motion(target, event, token, first, last) {
    const old = motions.get(target);
    const named = event === 'remove' || event === 'reuse';
    const name = named && target.getAttribute('data-exit-transition');
    const timeout = named && target.getAttribute('data-exit-timeout');
    const validName = name && !/[\t\n\f\r ]/.test(name);
    const owned = !disposed && target.isConnected && root.contains(target);
    const stale = token !== undefined && token !== old;
    const flags = +!!reduced?.matches | !!validName << 1 | owned << 2 | stale << 3;
    const pointer = api.motion(motionEvents.indexOf(event), motionPhases.indexOf(old?.phase ?? 'idle'),
      flags, /^\d+$/.test(timeout) ? Number(timeout) : NaN, first?.left, first?.top, last?.left, last?.top);
    const [code, delay, dx, dy] = new Float64Array(api.memory.buffer, pointer, 4);
    const op = motionCommands[code];
    if (!op || !Number.isInteger(delay) || delay < 0 || delay > 0x7fffffff ||
        !Number.isFinite(dx) || !Number.isFinite(dy)) throw new Error('Invalid motion result');
    if (op === 'ignore') return;
    if (op === 'play') {
      old.phase = 'playing';
      old.frame = null;
      target.style.transition = `transform ${delay}ms cubic-bezier(0.2, 0, 0, 1)`;
      target.style.transform = old.transform;
      target.addEventListener('transitionend', old.end);
      return;
    }

    if (old) {
      motions.delete(target);
      window.clearTimeout(old.timer);
      if (old.frame != null) window.cancelAnimationFrame(old.frame);
      target.removeEventListener('transitionend', old.end);
      target.removeEventListener('animationend', old.end);
      old.restore();
    }
    if (op === 'release') return;
    if (op === 'remove') {
      const parent = target.parentElement;
      cancelMotions(target);
      nodes.forget(target);
      target.remove();
      applySelectValues(parent);
      return;
    }

    const record = {};
    record.end = e => {
      if (e && (e.target !== target || (record.phase === 'playing' && e.propertyName !== 'transform'))) return;
      motion(target, 'end', record);
    };
    if (op === 'invert') {
      const { transition, transform } = target.style;
      record.phase = 'invert';
      record.transform = transform;
      record.restore = () => {
        target.style.transition = 'none';
        target.style.transform = transform;
        target.style.transition = transition;
      };
      target.style.transition = 'none';
      target.style.transform = `translate(${dx}px, ${dy}px) ${transform === 'none' ? '' : transform}`;
      record.frame = window.requestAnimationFrame(() => motion(target, 'frame', record));
    } else {
      record.phase = op === 'exit' ? 'exiting' : 'entering';
      const hidden = target.getAttribute('aria-hidden'), pointerEvents = target.style.pointerEvents;
      const classes = [`zg-${op}`, `${name}-${op}`];
      const active = classes.map(c => c + '-active');
      record.restore = () => {
        target.classList.remove(...classes, ...active);
        if (op === 'exit') {
          target.style.pointerEvents = pointerEvents;
          assign(target, 'aria-hidden', hidden);
        }
      };
      if (op === 'exit') {
        target.style.pointerEvents = 'none';
        target.setAttribute('aria-hidden', 'true');
      }
      target.classList.add(...classes);
      void target.offsetWidth;
      target.classList.add(...active);
      target.addEventListener('transitionend', record.end);
      target.addEventListener('animationend', record.end);
    }
    record.timer = window.setTimeout(record.end, delay);
    motions.set(target, record);
  }

  function cancelMotions(scope, childrenOnly = false) {
    for (const el of motions.keys()) {
      if ((!childrenOnly || scope !== el) && (scope === root || scope.contains(el))) motion(el, 'cancel');
    }
    if (scope === root) flipFirst.clear();
  }

  function reuseExiting(parent, child) {
    const id = child.getAttribute('data-node-id');
    if (!id) return false;
    for (const [el, record] of motions) {
      if (record.phase !== 'exiting' || el.getAttribute('data-node-id') !== id ||
          !el.isConnected || !root.contains(el)) continue;
      // Keep the live element at the appended position, including its draft.
      const focused = el.contains(document.activeElement) ? document.activeElement : null;
      if (el.nextElementSibling !== child) {
        if (parent.moveBefore) parent.moveBefore(el, child);
        else child.before(el);
      }
      child.remove();
      motion(el, 'reuse', record);
      applyIslandHydration(el);
      if (focused && document.activeElement !== focused) focused.focus({ preventScroll: true });
      return true;
    }
    return false;
  }

  function captureFlipFirst() {
    flipFirst.clear();
    for (const el of layoutElements) {
      if (!el.isConnected || !root.contains(el)) {
        layoutElements.delete(el);
        continue;
      }
      const id = el.getAttribute('data-layout-id');
      if (id) flipFirst.set(id, el.getBoundingClientRect());
      if (motions.has(el)) motion(el, 'capture');
    }
  }

  function playFlipTransitions() {
    if (flipFirst.size === 0) return;
    for (const el of layoutElements) {
      if (!el.isConnected || !root.contains(el)) {
        layoutElements.delete(el);
        continue;
      }
      const first = flipFirst.get(el.getAttribute('data-layout-id'));
      if (first) motion(el, 'layout', undefined, first, el.getBoundingClientRect());
    }
    flipFirst.clear();
  }

  const optimisticBuffer = new Map();

  const owned = target => !disposed && target?.isConnected && root.contains(target) && target !== root;
  const assign = (el, name, value) => value === null ? el.removeAttribute(name) : el.setAttribute(name, value);

  function clearOptimistic() {
    for (const { target } of optimisticBuffer.values())
      if (target.dataset.optimisticState === 'pending') delete target.dataset.optimisticState;
    optimisticBuffer.clear();
  }

  function applyOptimistic(target, { actionId, updates = {} } = {}) {
    if (!(target instanceof window.HTMLElement) ||
        !(typeof actionId === 'string' && actionId.length || Number.isSafeInteger(actionId) && actionId > 0))
      throw new TypeError('Invalid optimistic target or ID');
    const { textContent, className, attributes = {} } = updates;
    if (typeof updates !== 'object' || Array.isArray(updates) || Object.keys(updates).some(k => !['className','textContent','attributes'].includes(k)) ||
        (textContent !== undefined && (typeof textContent !== 'string' || target.matches('script,style,textarea,input,select,template'))) ||
        (className !== undefined && typeof className !== 'string') ||
        !attributes || typeof attributes !== 'object' || Array.isArray(attributes))
      throw new TypeError('Invalid optimistic fields');
    const fields = Object.entries(attributes);
    for (const [key, value] of fields)
      if (!/^(?:aria-[a-z]+(?:-[a-z]+)*|title|data-active)$/.test(key) || !(value === null || typeof value === 'string'))
        throw new TypeError('Invalid optimistic attribute');
    if (className !== undefined) fields.push(['class', className]);
    const overlap = [...optimisticBuffer.values()].some(p => p.target.contains(target) || target.contains(p.target));
    const flags = +owned(target) | optimisticBuffer.has(actionId) << 1 | overlap << 2 |
      (textContent !== undefined && target.childElementCount > 0) << 3;
    if (api.optimistic(0, optimisticBuffer.size, flags) !== 1) throw new Error('Optimistic update rejected');

    // Retain only the values we own. Rewriting a container's text loses drafts.
    const saved = fields.map(([key, value]) => [key, value, target.getAttribute(key)]);
    const before = textContent === undefined ? undefined : target.textContent;
    optimisticBuffer.set(actionId, { target, saved, before, textContent });
    target.dataset.optimisticState = 'pending';
    if (textContent !== undefined) target.textContent = textContent;
    for (const [key, value] of fields) assign(target, key, value);
  }

  function completeOptimistic(actionId, event) {
    const entry = optimisticBuffer.get(actionId);
    if (!entry) return false;
    const { target, saved, before, textContent } = entry;
    const pending = target.dataset.optimisticState === 'pending';
    const current = pending && saved.every(([key, value]) => target.getAttribute(key) === value) &&
      (textContent === undefined || !target.childElementCount && target.textContent === textContent);
    const command = api.optimistic(event, optimisticBuffer.size, +owned(target) | 2 | current << 4);
    if (command === 4) {
      optimisticBuffer.delete(actionId);
      if (owned(target) && pending) delete target.dataset.optimisticState;
      return false;
    }
    if (command !== event + 1) throw new Error('Invalid optimistic result');
    optimisticBuffer.delete(actionId);
    if (command === 3) {
      for (const [key, , old] of saved) assign(target, key, old);
      if (before !== undefined) target.textContent = before;
    }
    target.dataset.optimisticState = command === 3 ? 'reverted' : 'confirmed';
    return true;
  }

  // Dialog decisions never store browser handles. Nested traps have separate openers.
  const openers = new WeakMap();
  const trapSelector = '[data-trap-focus="true"], dialog[open]';

  function eligible(el) {
    return el instanceof window.HTMLElement && !el.matches(':disabled,[disabled],[aria-disabled=true]') &&
      !el.closest('[hidden],[inert]') && el.checkVisibility({ visibilityProperty: true });
  }

  function remember(trap, related) {
    const outside = related instanceof window.HTMLElement && root.contains(related) && !trap.contains(related);
    const facts = openers.has(trap) << 1 | outside << 3;
    if (dialogCommand[api.dialog(dialogEvent.focusIn, 0, facts, 0, 0)] === 'remember') openers.set(trap, related);
  }

  function release(trap) {
    const opener = openers.get(trap);
    const available = opener?.isConnected && root.contains(opener) && eligible(opener);
    const decision = api.dialog(dialogEvent.close, 0, openers.has(trap) << 1 | available << 2, 0, 0);
    openers.delete(trap);
    if (dialogCommand[decision] === 'restore' && available) opener.focus({ preventScroll: true });
  }

  function focusTrap(trap, event, length = 0, flags = 0) {
    const focusable = 'a[href], button, input, select, textarea, [tabindex], [contenteditable=true]';
    const items = [...trap.querySelectorAll(focusable)].filter(el => el.tabIndex >= 0 && eligible(el));
    const active = document.activeElement;
    const pos = dialogPosition;
    const position = active === items[0] ? (items.length === 1 ? pos.single : pos.first) :
      active === items.at(-1) ? pos.last : items.includes(active) ? pos.inside : pos.outside;
    const kind = event ? dialogEvent.key : dialogEvent.open;
    const decision = dialogCommand[api.dialog(kind, position, Number(items.length > 0), length, flags)];
    if (!['first', 'last', 'container', 'dismiss'].includes(decision)) return false;
    event?.preventDefault();
    if (!event) remember(trap, active);
    if (decision === 'dismiss') {
      const close = [...trap.querySelectorAll('[data-close-dialog], button[aria-label*="close" i], button.close')]
        .find(el => el.closest(trapSelector) === trap && eligible(el));
      if (close) close.click();
      else trap.dispatchEvent(new window.CustomEvent('dialog-close', { bubbles: true }));
      if (!trap.isConnected || !trap.matches(trapSelector) || !eligible(trap)) release(trap);
    } else if (decision === 'container') {
      if (!trap.hasAttribute('tabindex')) trap.tabIndex = -1;
      trap.focus({ preventScroll: true });
    } else {
      (decision === 'first' ? items[0] : items.at(-1))?.focus({ preventScroll: true });
    }
    return true;
  }

  function handleKeyDown(event) {
    if (!event.key) return;
    const target = root.contains(document.activeElement) ? document.activeElement : event.target;
    const editing = el => el instanceof window.HTMLElement &&
      (el.isContentEditable || el.matches('textarea, select, input:not([type=button],[type=submit],[type=reset],[type=checkbox],[type=radio])'));
    const flags = keyFlags(event, editing(target) || editing(event.target));
    const length = write(behavior.key, event.key);
    if (length <= 0) return;
    const nearest = target?.closest?.(trapSelector);
    const trap = nearest && root.contains(nearest) && eligible(nearest) ? nearest :
      [...root.querySelectorAll(trapSelector)].findLast(eligible);
    if (trap && focusTrap(trap, event, length, flags)) return;
    const group = target?.closest?.('[data-roving-tabindex]');
    if (group && root.contains(group)) {
      const items = [...group.querySelectorAll('[role="tab"], [role="menuitem"], button, [data-roving-item]')]
        .filter(item => eligible(item) && item.closest('[data-roving-tabindex]') === group);
      const size = write(behavior.text, group.dataset.rovingTabindex);
      const index = api.rove(length, flags, size, items.length, items.indexOf(document.activeElement));
      if (index >= 0 && index < items.length) {
        event.preventDefault();
        for (const item of items) item.tabIndex = item === items[index] ? 0 : -1;
        items[index].focus({ preventScroll: true });
        return;
      }
    }
    for (const candidate of (trap ?? root).querySelectorAll('[data-hotkey]')) {
      const size = write(behavior.text, candidate.dataset.hotkey);
      if (api.matches(length, flags, size) !== 1 || !eligible(candidate)) continue;
      event.preventDefault();
      candidate.click();
      return;
    }
  }

  function handleFocusIn(event) {
    const trap = event.target.closest?.(trapSelector);
    if (trap && root.contains(trap)) remember(trap, event.relatedTarget);
  }

  for (const name of ['input', 'change', 'blur']) root.addEventListener(name, handleControl, { capture: true });
  root.addEventListener('reset', handleReset, { capture: true });
  root.addEventListener('keydown', handleKeyDown, { capture: true });
  root.addEventListener('focusin', handleFocusIn, { capture: true });

  function hydrate(html) {
    clearOptimistic();
    cancelMotions(root);
    const hasExistingNodes = root.firstElementChild && root.querySelector('[data-node-id]');
    if (!hasExistingNodes) {
      return initialize(html);
    }
    try {
      nodes.rebuild();
      const active = document.activeElement;
      const activeInRoot = active instanceof window.HTMLElement && root.contains(active);
      const activeIsText = active instanceof window.HTMLInputElement || active instanceof window.HTMLTextAreaElement;
      const draftValue = activeIsText ? active.value : null;

      applySelectValues(root);
      applyDeclaredStyles(root);
      applyInitialTimeFormats(root);
      applyWindowScrollers(root);
      applyFormStates(root);
      applyObservedSizes(root);
      applyIslandHydration(root);
      layoutElements.clear();
      registerLayoutElements(root);
      onStructure(root);

      if (activeInRoot && activeIsText && draftValue !== null && active.value !== draftValue) {
        active.value = draftValue;
      }
      onPatch(root, applyPresentation);
    } catch (err) {
      initialize(html);
      throw err;
    }
  }

  function initialize(html, { hydrate: shouldHydrate = false } = {}) {
    if (shouldHydrate) {
      return hydrate(html);
    }
    clearOptimistic();
    cancelMotions(root);
    releaseIslands(root);
    root.innerHTML = toText(html);
    nodes.rebuild();
    applySelectValues(root);
    applyDeclaredStyles(root);
    applyInitialTimeFormats(root);
    applyWindowScrollers(root);
    applyFormStates(root);
    applyObservedSizes(root);
    applyIslandHydration(root);
    layoutElements.clear();
    registerLayoutElements(root);
    onStructure(root);
    onPatch(root, applyPresentation);
  }

  // A secondary projection can publish status and visibility after a commit.
  // Validate the whole batch before writing, without entering onPatch again.
  function applyPresentation(stream) {
    if (disposed || typeof stream !== 'string') throw new Error('Invalid presentation stream');
    const writes = [];
    for (const line of stream.split('\n')) {
      if (!line) continue;
      const fields = line.split('\t');
      const [op, id, name, value] = fields;
      const target = patchNode(id);
      if (op === 'T' && fields.length === 3 && !target.childElementCount && target.matches('p,span,div,small,strong,em')) {
        const label = JSON.parse(name);
        if (typeof label !== 'string') throw new Error('Invalid presentation text');
        writes.push(() => { if (target.textContent !== label) target.textContent = label; });
        continue;
      }
      const allowed = name === 'hidden' ? !target.matches(trapSelector) : /^aria-[a-z]+(?:-[a-z]+)*$/.test(name);
      if (!allowed) throw new Error('Invalid presentation attribute');
      if (op === 'A' && fields.length === 4 && (name !== 'hidden' || value === ''))
        writes.push(() => target.setAttribute(name, value));
      else if (op === 'R' && fields.length === 3) writes.push(() => target.removeAttribute(name));
      else throw new Error('Invalid presentation patch');
    }
    for (const write of writes) write();
  }

  function applyPatchStream(stream) {
    captureFlipFirst();
    patchTextFocus = null;
    const text = toText(stream);
    for (const line of text.split("\n")) {
      if (!line) continue;
      const fields = line.split("\t");
      const operation = fields[0];
      const target = patchNode(fields[1] || "");
      if (operation === "F" && fields.length === 3 && fields[2] === "nearest") {
        if (!(target instanceof window.HTMLElement)) throw new Error("Zig visible focus patch needs an HTML element");
        target.focus({ preventScroll: true });
        target.scrollIntoView({ block: "nearest", inline: "nearest", behavior: "instant" });
        continue;
      }
      if (operation === "F" && fields.length === 3 && fields[2] === "end") {
        if (!(target instanceof window.HTMLTextAreaElement)
          && !(target instanceof window.HTMLInputElement && ["text", "search", "tel", "url", "password"].includes(target.type))) {
          throw new Error("Zig text-end focus patch needs a text control");
        }
        patchTextFocus = target;
        continue;
      }
      if (operation === "F" && fields.length === 2) {
        if (!(target instanceof window.HTMLElement)) throw new Error("Zig focus patch needs an HTML element");
        target.focus({ preventScroll: true });
        continue;
      }
      if (operation === "D" && fields.length === 2) {
        if (target === root || !target.parentElement) throw new Error("Zig remove patch needs an owned child subtree");
        releaseIslands(target);
        motion(target, 'remove');
        continue;
      }
      if (operation === "C" && fields.length === 3) {
        if (!(target instanceof window.HTMLInputElement)
          || !["checkbox", "radio"].includes(target.type)
          || !["true", "false"].includes(fields[2])) {
          throw new Error(`Zig checked patch node ${fields[1]} requires a checkbox or radio and Boolean payload`);
        }
        target.checked = fields[2] === "true";
        continue;
      }
      if ((operation === "H" || operation === "J" || operation === "T" || operation === "V") && fields.length === 3) {
        const fragment = JSON.parse(fields[2]);
        if (typeof fragment !== "string") {
          throw new Error(`Zig ${operation} patch payload must be a string`);
        }
        if (operation === "V") {
          if (!(target instanceof window.HTMLInputElement)
            && !(target instanceof window.HTMLTextAreaElement)
            && !(target instanceof window.HTMLSelectElement)) {
            throw new Error(`Zig value patch node ${fields[1]} is not a form control`);
          }
          const formatted = target.dataset.valueFormat === 'instant-local' ? localDatetime(fragment) : fragment;
          if (target.value !== formatted) {
            target.value = formatted;
          }
          continue;
        }
        if (operation === "T") {
          if (target.childElementCount) cancelMotions(target, true);
          releaseIslands(target, true);
          nodes.forgetChildren(target);
          target.textContent = localTimeLabel(fragment, { format: target.dataset.textFormat || 'plain' });
          if (target instanceof window.HTMLOptionElement) applySelectValues(target);
          continue;
        }
        if (operation === "J") {
          if (!(target instanceof window.HTMLElement) && !(target instanceof window.SVGElement)) throw new Error("Zig append patch needs an HTML or SVG element");
          const last = target.lastElementChild;
          target.insertAdjacentHTML("beforeend", fragment);
          applySelectValues(target);
          let child = last ? last.nextElementSibling : target.firstElementChild;
          while (child) {
            const nextChild = child.nextElementSibling;
            if (reuseExiting(target, child)) {
              child = nextChild;
              continue;
            }
            nodes.add(child);
            applyDeclaredStyles(child);
            applyDeclaredProviders(child);
            applyInitialTimeFormats(child);
            applyWindowScrollers(child);
            applyFormStates(child);
            applyObservedSizes(child);
            applyIslandHydration(child);
            registerLayoutElements(child);
            child = nextChild;
          }
          continue;
        }
        const active = document.activeElement;
        const activeInside = active instanceof window.HTMLElement && target.contains(active);
        const activeId = activeInside ? active.id : "";
        const activeTestId = activeInside ? active.getAttribute("data-testid") || "" : "";
        const activeIsTextControl = active instanceof window.HTMLInputElement
          || active instanceof window.HTMLTextAreaElement;
        const selectionStart = activeIsTextControl ? active.selectionStart : null;
        const selectionEnd = activeIsTextControl ? active.selectionEnd : null;
        cancelMotions(target, true);
        releaseIslands(target, true);
        nodes.forgetChildren(target);
        target.innerHTML = fragment;
        for (const child of target.children) nodes.add(child);
        applySelectValues(target);
        applyDeclaredStyles(target);
        applyDeclaredProviders(target);
        applyInitialTimeFormats(target);
        applyWindowScrollers(target);
        applyFormStates(target);
        applyObservedSizes(target);
        applyIslandHydration(target);
        registerLayoutElements(target);
        if (activeId || activeTestId) {
          const replacement = activeId
            ? document.getElementById(activeId)
            : Array.from(target.querySelectorAll("[data-testid]")).find(
              (element) => element.getAttribute("data-testid") === activeTestId,
            );
          if (replacement instanceof window.HTMLElement && target.contains(replacement)) {
            replacement.focus({ preventScroll: true });
            if ((replacement instanceof window.HTMLInputElement
                || replacement instanceof window.HTMLTextAreaElement)
              && selectionStart !== null && selectionEnd !== null) {
              replacement.setSelectionRange(selectionStart, selectionEnd);
            }
          }
        }
        continue;
      }
      if (operation === "M" && fields.length === 4) {
        const sibling = patchNode(fields[2] || "");
        if (sibling.parentElement !== target.parentElement) {
          throw new Error(`Zig move patch nodes ${fields[1]} and ${fields[2]} are not siblings`);
        }
        if (fields[3] !== "before" && fields[3] !== "after") {
          throw new Error(`Zig move patch placement must be before or after: ${fields[3]}`);
        }
        if (target === sibling) throw new Error("Cannot move a node relative to itself");
        if (fields[3] === "after" ? sibling.nextElementSibling === target : sibling.previousElementSibling === target) continue;
        const active = document.activeElement;
        const focused = active instanceof window.HTMLElement && target.contains(active) ? active : null;
        if (fields[3] === "after") sibling.after(target);
        else sibling.before(target);
        applySelectValues(target.parentElement);
        if (focused && focused.isConnected) focused.focus({ preventScroll: true });
        continue;
      }
      const attribute = fields[2] || "";
      if (!attribute) throw new Error("Zig patch omitted an attribute name");
      if (attribute === "value") {
        if (!(target instanceof window.HTMLOptionElement) && (operation !== "A" || !(target instanceof window.HTMLMeterElement || target instanceof window.HTMLProgressElement)
          || !/^[0-9]+(?:\.[0-9]+)?$/.test(fields[3])
          || !Number.isFinite(Number(fields[3]))
          || Number(fields[3]) < (target instanceof window.HTMLProgressElement ? 0 : target.min) || Number(fields[3]) > target.max)) {
          throw new Error("Zig meter/progress value patch requires a finite value within its declared range");
        }
      } else if (attribute === "tabindex") {
        if (operation === "A" && fields[3] !== "-1" && fields[3] !== "0") {
          throw new Error("Zig tabindex patch requires -1 or 0");
        }
      } else if (!attributePattern.test(attribute)) {
        throw new Error(`Zig patch names an attribute outside the allowlist: ${attribute}`);
      }
      if (operation === "A" && fields.length === 4) {
        if (['marker-start', 'marker-mid', 'marker-end', 'filter'].includes(attribute)) {
          if (!(target instanceof window.SVGElement) || !/^(?:none|url\(#[A-Za-z0-9_-]+\))$/.test(fields[3])) {
            throw new Error('Zig SVG reference requires a document-local fragment');
          }
        }
        if (attribute === 'stdDeviation' && (target.namespaceURI !== 'http://www.w3.org/2000/svg'
          || target.localName !== 'feGaussianBlur' || !/^(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?$/i.test(fields[3])
          || !Number.isFinite(Number(fields[3])) || Number(fields[3]) < 0)) {
          throw new Error('Zig SVG blur requires a finite nonnegative scalar');
        }
        if (attribute === 'href') {
          const url = new URL(fields[3], document.baseURI);
          if (!['http:', 'https:', 'mailto:', 'tel:'].includes(url.protocol) || url.username || url.password)
            throw new Error('Unsupported link URL');
        }
        if (attribute === 'data-scroll-top') {
          const position = scrollPosition(fields[3], target);
          target.setAttribute(attribute, fields[3]);
          target.scrollTop = position;
          continue;
        }
        if (attribute === "src") {
          const url = new URL(fields[3], document.baseURI);
          const frame = target instanceof window.HTMLIFrameElement;
          const allowed = frame
            ? target.hasAttribute('sandbox') && (fields[3] === 'about:blank'
              || (url.origin === window.location.origin && ['http:', 'https:'].includes(url.protocol))
              || (target.getAttribute('data-external-frame') === 'true' && url.protocol === 'https:'))
            : target instanceof window.HTMLImageElement && (
                (['http:', 'https:'].includes(url.protocol)
                  && (url.origin === window.location.origin || target.getAttribute('data-external-image') === 'true'))
                || (url.protocol === 'blob:' && url.origin === window.location.origin && target.getAttribute('data-object-image') === 'true'));
          if (!allowed || url.username || url.password) {
            throw new Error("Zig source patch requires an explicitly permitted image or sandboxed frame");
          }
        }
        target.setAttribute(attribute, fields[3]);
        if (attribute === "data-select-value" || attribute === "data-select-values" || (attribute === "value" && target instanceof window.HTMLOptionElement)) applySelectValues(target);
        if (attribute === "data-style-vars") applyDeclaredStyles(target);
        if (attribute === "data-observe-size") applyObservedSizes(target);
      } else if (operation === "R" && fields.length === 3) {
        if (attribute === "data-style-vars") {
          for (const declaration of (target.getAttribute(attribute) || '').split(';')) {
            const separator = declaration.indexOf(':');
            if (separator <= 0) continue;
            const property = declaration.slice(0, separator).trim();
            if (/^--[a-z][a-z0-9-]*$/.test(property)) target.style.removeProperty(property);
          }
        }
        target.removeAttribute(attribute);
        if (attribute === "value" && target instanceof window.HTMLOptionElement) applySelectValues(target);
      } else {
        throw new Error(`Unknown or malformed Zig patch operation: ${line}`);
      }
      if (attribute === 'data-hydrate' || attribute === 'data-hydrated') islandEvent(target, 'scan');
      if (attribute === 'data-trap-focus' || attribute === 'hidden') {
        if (!target.matches(trapSelector) || !eligible(target)) {
          if (openers.has(target)) release(target);
        } else if (!openers.has(target)) focusTrap(target);
      }
    }
    if (patchTextFocus?.isConnected && !patchTextFocus.closest('[hidden]')) {
      patchTextFocus.focus({ preventScroll: true });
      patchTextFocus.setSelectionRange(patchTextFocus.value.length, patchTextFocus.value.length);
    }
    patchTextFocus = null;
    playFlipTransitions();
    onPatch(root, applyPresentation);
  }

  function dispose() {
    disposed = true;
    for (const name of ['input', 'change', 'blur']) root.removeEventListener(name, handleControl, { capture: true });
    root.removeEventListener('reset', handleReset, { capture: true });
    resets.clear();
    root.removeEventListener('keydown', handleKeyDown, { capture: true });
    root.removeEventListener('focusin', handleFocusIn, { capture: true });
    if (resizeFrame !== null) window.cancelAnimationFrame(resizeFrame);
    resizeFrame = null;
    pendingSizes.clear();
    if (resizeObserver) {
      resizeObserver.disconnect();
      resizeObserver = null;
      observedElements.clear();
    }
    releaseIslands(root);
    layoutElements.clear();
    clearOptimistic();
    cancelMotions(root);
    nodes.dispose();
  }

  return Object.freeze({
    initialize,
    hydrate,
    applyPatchStream,
    dispose,
    applyOptimistic,
    confirmOptimistic: id => completeOptimistic(id, 1),
    rollbackOptimistic: id => completeOptimistic(id, 2),
    animateLayout: playFlipTransitions,
  });
}

export function createFrameSyncHost({ root, origin: expectedOrigin = '*', port = null } = {}) {
  const dom = createDomHost({ root });
  const window = root.ownerDocument?.defaultView || globalThis.window;

  function handleMessage(event) {
    if (expectedOrigin && expectedOrigin !== '*' && event.origin !== expectedOrigin) {
      return;
    }
    const data = event.data;
    if (!data || typeof data !== 'object') return;
    if (data.type === 'zg:patch-stream') {
      const buffer = data.buffer;
      if (buffer instanceof ArrayBuffer || ArrayBuffer.isView(buffer) || typeof buffer === 'string') {
        dom.applyPatchStream(buffer);
      }
    } else if (data.type === 'zg:initialize') {
      dom.initialize(data.html, data.options);
    }
  }

  if (port) {
    port.onmessage = handleMessage;
    if (typeof port.start === 'function') port.start();
  } else if (window && typeof window.addEventListener === 'function') {
    window.addEventListener('message', handleMessage);
  }

  function dispose() {
    if (port) {
      port.onmessage = null;
      if (typeof port.close === 'function') port.close();
    } else if (window && typeof window.removeEventListener === 'function') {
      window.removeEventListener('message', handleMessage);
    }
    dom.dispose();
  }

  return Object.freeze({ dom, dispose });
}

if (typeof globalThis.window !== 'undefined' && typeof globalThis.window.customElements !== 'undefined' && !globalThis.window.customElements.get('zg-view')) {
  globalThis.window.customElements.define('zg-view', class ZgView extends globalThis.window.HTMLElement {
    constructor() {
      super();
      this._dom = null;
      this._shadowRoot = null;
    }

    connectedCallback() {
      const shadowAttr = this.getAttribute('shadow');
      const useShadow = shadowAttr === 'open' || shadowAttr === 'closed';
      const container = useShadow
        ? (this._shadowRoot || this.attachShadow({ mode: shadowAttr }))
        : this;
      this._shadowRoot = useShadow ? container : null;
      this._dom = createDomHost({ root: container });
      const initialHtml = this.getAttribute('data-html');
      if (initialHtml) {
        this._dom.initialize(initialHtml);
      }
    }

    disconnectedCallback() {
      this._dom?.dispose();
      this._dom = null;
    }

    initialize(html, options) {
      if (!this._dom) {
        this.connectedCallback();
      }
      return this._dom.initialize(html, options);
    }

    hydrate(html) {
      if (!this._dom) {
        this.connectedCallback();
      }
      return this._dom.hydrate(html);
    }

    applyPatchStream(stream) {
      return this._dom?.applyPatchStream(stream);
    }

    applyOptimistic(target, options) {
      return this._dom?.applyOptimistic(target, options);
    }

    confirmOptimistic(actionId) {
      return this._dom?.confirmOptimistic(actionId);
    }

    rollbackOptimistic(actionId) {
      return this._dom?.rollbackOptimistic(actionId);
    }

    animateLayout() {
      return this._dom?.animateLayout();
    }

    dispose() {
      this._dom?.dispose();
      this._dom = null;
    }
  });
}

