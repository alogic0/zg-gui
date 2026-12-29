//! Exercise retained islands and deliberately late browser callbacks.
const std = @import("std");
const Harness = @import("../browser_harness.zig").Harness;

test "browser hydration: island registrations survive rescans and reject late callbacks" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/dom.js");
    try guard.evalCheck(
        \\const { createDomHost } = await import('/dom.js');
        \\const root = document.createElement('main'); document.body.append(root);
        \\const { IntersectionObserver, requestIdleCallback, cancelIdleCallback } = window;
        \\const idle = [], canceled = new Set(), observed = new Map(), events = [];
        \\window.requestIdleCallback = callback => idle.push(callback);
        \\window.cancelIdleCallback = id => canceled.add(id);
        \\window.IntersectionObserver = class {
        \\  constructor(notify) { this.notify = notify; }
        \\  observe(node) { observed.set(node, visible => this.notify([{ target: node, isIntersecting: visible }])); }
        \\  unobserve(node) { observed.delete(node); }
        \\  disconnect() { observed.clear(); }
        \\};
        \\const host = createDomHost({ root });
        \\root.addEventListener('zg:hydrate', event => events.push(event.detail.island));
        \\try {
        \\  host.initialize('<section data-node-id="1" data-hydrate="idle"><input></section>' +
        \\    '<aside data-node-id="2" data-hydrate="visible"></aside>' +
        \\    '<aside data-hydrate="idle" data-hydrated="true"></aside>');
        \\  const [item, other] = root.children, field = item.firstChild;
        \\  field.focus(); field.value = 'draft';
        \\  host.applyPatchStream('A\t1\tdata-hydrate\tidle\n');
        \\  assert.equal(idle.length, 1);
        \\  const notify = observed.get(other);
        \\  notify(false);
        \\  assert.equal(events.length, 0);
        \\  notify(true); notify(true);
        \\  assert.ok(!observed.has(other));
        \\  assert.ok(events.length === 1 && events[0] === other);
        \\  host.applyPatchStream('A\t1\tdata-hydrate\tvisible\n');
        \\  assert.ok(canceled.has(1) && observed.has(item));
        \\  const oldVisible = observed.get(item);
        \\  host.applyPatchStream('A\t1\tdata-hydrate\tidle\n');
        \\  assert.ok(!observed.has(item));
        \\  assert.equal(idle.length, 2);
        \\  oldVisible(true); idle[0]();
        \\  assert.equal(events.length, 1);
        \\  assert.ok(!item.hasAttribute('data-hydrated'));
        \\  idle[1](); idle[1]();
        \\  assert.ok(events.length === 2 && events[1] === item);
        \\  assert.equal(item.dataset.hydrated, 'true');
        \\  assert.ok(document.activeElement === field && field.value === 'draft');
        \\  host.applyPatchStream('A\t1\tdata-hydrate\tvisible\n');
        \\  assert.ok(!observed.has(item));
        \\  host.initialize('<p data-node-id="3" data-hydrate="idle"></p><p data-node-id="4" data-hydrate="visible"></p>');
        \\  const [removed, visible] = root.children;
        \\  const late = observed.get(visible);
        \\  host.applyPatchStream('R\t3\tdata-hydrate\nD\t4\n');
        \\  assert.ok(canceled.has(3) && !observed.has(visible));
        \\  idle[2](); late(true);
        \\  assert.ok(!removed.hasAttribute('data-hydrated') && !visible.hasAttribute('data-hydrated'));
        \\  host.applyPatchStream('A\t3\tdata-hydrate\tidle\n');
        \\  removed.remove();
        \\  idle[3]();
        \\  assert.ok(!removed.hasAttribute('data-hydrated'));
        \\  host.initialize('<div data-hydrate="idle"></div><div data-hydrate="visible"></div>');
        \\  const [last, pending] = root.children;
        \\  const pendingVisible = observed.get(pending);
        \\  host.dispose();
        \\  assert.ok(canceled.has(5) && !observed.size);
        \\  idle[4](); pendingVisible(true);
        \\  assert.ok(!last.hasAttribute('data-hydrated') && !pending.hasAttribute('data-hydrated'));
        \\  assert.equal(events.length, 2);
        \\} finally {
        \\  host.dispose(); root.remove();
        \\  Object.assign(window, { IntersectionObserver, requestIdleCallback, cancelIdleCallback });
        \\}
    );
}

test "browser hydration: without intersection or idle APIs both modes activate on a timer" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/dom.js");
    try guard.evalCheck(
        \\const { createDomHost } = await import('/dom.js');
        \\const root = document.createElement('main'); document.body.append(root);
        \\const { IntersectionObserver, requestIdleCallback, cancelIdleCallback } = window;
        \\window.IntersectionObserver = window.requestIdleCallback = window.cancelIdleCallback = undefined;
        \\const host = createDomHost({ root });
        \\try {
        \\  const events = [];
        \\  const finished = new Promise(resolve => root.addEventListener('zg:hydrate', event => {
        \\    events.push(event.target);
        \\    if (events.length === 2) resolve();
        \\  }));
        \\  host.initialize('<div data-hydrate="idle"></div><div data-hydrate="visible"></div><div data-hydrate="unknown"></div>');
        \\  assert.equal(events.length, 0);
        \\  await Promise.race([finished, new Promise(resolve => setTimeout(resolve, 2000))]);
        \\  const [idle, visible, unknown] = root.children;
        \\  assert.ok(events.includes(idle) && events.includes(visible));
        \\  assert.ok(!unknown.hasAttribute('data-hydrated'));
        \\} finally {
        \\  host.dispose(); root.remove();
        \\  Object.assign(window, { IntersectionObserver, requestIdleCallback, cancelIdleCallback });
        \\}
    );
}
