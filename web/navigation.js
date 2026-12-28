const owners = new WeakSet();
const positionLimit = 128;

function fields(value) {
  return value !== null && typeof value === 'object' &&
    (Object.getPrototypeOf(value) === Object.prototype || Object.getPrototypeOf(value) === null);
}

function stepOf(state) {
  const step = state?.zgNavigation?.step;
  return Number.isSafeInteger(step) && step >= 0 ? step : undefined;
}

// The application owns link admission and rendering. Mount once per window.
export function createNavigation({ root, onRoute, shouldBlock, onBlocked }) {
  const win = root?.ownerDocument?.defaultView;
  if (!win || root.nodeType !== 1 || typeof onRoute !== 'function')
    throw new TypeError('Navigation requires a root element and onRoute');
  if ((shouldBlock !== undefined || onBlocked !== undefined) &&
      (typeof shouldBlock !== 'function' || typeof onBlocked !== 'function'))
    throw new TypeError('Navigation guards require both shouldBlock and onBlocked');
  if (owners.has(win)) throw new Error('Window already has a navigation owner');

  const { history, location } = win;
  const controller = new win.AbortController();
  const { signal } = controller;
  const originalRestoration = history.scrollRestoration;
  const positions = new Map();
  const path = () => location.pathname + location.search;
  const entry = () => win.navigation?.currentEntry;
  const offset = () => Math.max(0, Math.round(win.scrollY));
  let routedPath = path();
  let routedStep = stepOf(history.state);
  let routedEntry = entry();
  let retry = 0;
  let pending = { y: history.state?.zgNavigation?.y, hash: location.hash };
  let frame;

  function remember(step, y) {
    if (step === undefined) return;
    positions.delete(step);
    positions.set(step, y);
    if (positions.size > positionLimit) positions.delete(positions.keys().next().value);
  }

  function cancelPosition() {
    if (frame !== undefined) win.cancelAnimationFrame(frame);
    frame = pending = undefined;
  }

  // Wait for the receiver to commit asynchronous content before scrolling.
  function settle() {
    if (!pending || frame !== undefined) return;
    frame = win.requestAnimationFrame(() => {
      const { y, hash } = pending;
      frame = pending = undefined;
      if (hash !== location.hash || routedPath !== path()) return;
      if (Number.isFinite(y)) {
        win.scrollTo({ top: y, behavior: 'instant' });
      } else if (hash) {
        let id;
        try { id = decodeURIComponent(hash.slice(1)); } catch { return; }
        const target = root.ownerDocument.getElementById(id);
        if (target && root.contains(target)) target.scrollIntoView({ block: 'start', behavior: 'instant' });
      }
    });
  }

  function enter(step, y) {
    cancelPosition();
    routedPath = path();
    routedStep = step;
    routedEntry = entry();
    pending = { y, hash: location.hash };
    win.scrollTo({ top: 0, behavior: 'instant' });
    onRoute(new win.URL(location.href));
  }

  function replaceState(state, url) {
    history.replaceState(state, '', url);
    // Replacing state also replaces the NavigationHistoryEntry object.
    routedEntry = entry();
  }

  function writeHistory(next, data) {
    if (signal.aborted || retry) return false;
    const state = history.state;
    if (state !== null && (!fields(state) || ('zgNavigation' in state && stepOf(state) === undefined)))
      return false;
    const step = routedStep ?? 0;
    if (next && !Number.isSafeInteger(step + 1)) return false;
    const y = offset();
    const restoration = history.scrollRestoration;
    try {
      replaceState({ ...state, zgNavigation: { step, y } });
    } catch { return false; }
    try {
      history.scrollRestoration = 'manual';
      if (next) history.pushState({ ...data, zgNavigation: { step: step + 1 } }, '', next.href);
    } catch {
      // A clone error or browser write limit can reject the second write.
      history.scrollRestoration = restoration;
      try { replaceState(state); } catch { /* Browser denied rollback. */ }
      return false;
    }
    remember(step, y);
    if (next) {
      // A push after Back replaces the old forward branch.
      positions.delete(step + 1);
      enter(step + 1);
    } else {
      routedStep = step;
    }
    return true;
  }

  function push(url, state = {}) {
    if (signal.aborted || retry || !fields(state) || 'zgNavigation' in state) return false;
    if (!(url instanceof win.URL) && (typeof url !== 'string' || !url.trim())) return false;
    let next;
    try { next = new win.URL(url, location.href); } catch { return false; }
    if ((next.protocol !== 'http:' && next.protocol !== 'https:') ||
        next.origin !== location.origin || next.username || next.password) return false;
    if (next.href === location.href) return true;
    return writeHistory(next, state);
  }

  function replaceQuery(search) {
    if (signal.aborted || retry || typeof search !== 'string' ||
        (search && !search.startsWith('?')) || search.includes('#')) return false;
    const next = new win.URL(location.href);
    next.search = search;
    try { replaceState(history.state, next.href); } catch { return false; }
    routedPath = path();
    return true;
  }

  function traverse(delta) {
    if (signal.aborted || !Number.isInteger(delta) || !delta || (delta | 0) !== delta) return false;
    try { history.go(delta); } catch { return false; }
    return true;
  }

  function onPop(event) {
    const current = entry();
    const step = stepOf(event.state);
    if (path() === routedPath) {
      routedEntry = current;
      if (step !== undefined) routedStep = step;
      if (retry) {
        const delta = retry;
        retry = 0;
        onBlocked(delta);
      }
      return;
    }
    // Back/Forward already moved the URL. Return to the editor before
    // asking for confirmation, without truncating the forward history.
    if (routedStep !== undefined && shouldBlock?.()) {
      // Evicting old history can renumber entries after pushState returns.
      // Read both indices now. A discarded entry has index -1.
      const from = routedEntry?.index, to = current?.index;
      const delta = Number.isInteger(from) && from >= 0 && Number.isInteger(to) && to >= 0
        ? to - from : step - routedStep;
      if (traverse(-delta)) {
        retry = delta;
        return;
      }
    }
    retry = 0;
    remember(routedStep, offset());
    enter(step, positions.get(step) ?? event.state?.zgNavigation?.y);
  }

  function dispose() {
    if (signal.aborted) return;
    controller.abort();
    cancelPosition();
    positions.clear();
    routedEntry = undefined;
    owners.delete(win);
    history.scrollRestoration = originalRestoration;
  }

  owners.add(win);
  if (routedStep !== undefined) history.scrollRestoration = 'manual';
  win.addEventListener('popstate', onPop, { signal });
  for (const type of ['pointerdown', 'wheel', 'keydown', 'touchstart'])
    win.addEventListener(type, cancelPosition, { signal, capture: true, passive: true });
  return {
    get managed() { return !signal.aborted && routedStep !== undefined; },
    push, replaceQuery, savePosition: () => writeHistory(), traverse, settle, dispose,
  };
}
