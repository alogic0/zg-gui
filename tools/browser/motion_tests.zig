const std = @import("std");
const Harness = @import("../browser_harness.zig").Harness;

test "browser motion: reusing an exit keeps the focused draft and rejects stale completions" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/dom.js");
    try guard.evalCheck(
        \\const { createDomHost } = await import('/dom.js');
        \\const root = document.createElement('main'); document.body.append(root);
        \\const { setTimeout, clearTimeout, matchMedia } = window;
        \\const media = {matches: false}, timers = [];
        \\window.matchMedia = () => media;
        \\window.setTimeout = (fn, ms) => timers.push({fn, ms});
        \\window.clearTimeout = id => { timers[id - 1].cleared = true; };
        \\const dom = createDomHost({ root });
        \\try {
        \\  const row = '<div data-node-id="2" data-exit-transition="fade" data-exit-timeout="999999999" aria-hidden="false" style="pointer-events:auto"><input data-node-id="3"></div>';
        \\  const append = 'J\t1\t' + JSON.stringify(row) + '\n';
        \\  dom.initialize('<section data-node-id="1">' + row + '<p>Last</p></section>');
        \\  const input = root.querySelector('input'), el = input.parentElement;
        \\  input.value = 'draft'; input.focus(); input.setSelectionRange(1, 3);
        \\  dom.applyPatchStream('D\t2\n');
        \\  const first = timers.at(-1);
        \\  assert.equal(first.ms, 500);
        \\  input.dispatchEvent(new Event('transitionend', { bubbles: true }));
        \\  assert.ok(el.isConnected && el.classList.contains('fade-exit'));
        \\  dom.applyPatchStream(append);
        \\  assert.ok(first.cleared && el.classList.contains('fade-enter'));
        \\  assert.equal(root.querySelector('section').lastElementChild, el);
        \\  assert.equal(root.querySelector('input'), input);
        \\  assert.equal(document.activeElement, input);
        \\  assert.equal(input.value, 'draft');
        \\  assert.equal(input.selectionStart, 1);
        \\  assert.equal(input.selectionEnd, 3);
        \\  assert.equal(el.getAttribute('aria-hidden'), 'false');
        \\  assert.equal(el.style.pointerEvents, 'auto');
        \\  const entrance = timers.at(-1);
        \\  dom.applyPatchStream('D\t2\n');
        \\  const second = timers.at(-1);
        \\  first.fn(); entrance.fn();
        \\  assert.ok(entrance.cleared && !second.cleared && el.isConnected && el.classList.contains('zg-exit'));
        \\  media.matches = true;
        \\  dom.applyPatchStream(append);
        \\  assert.ok(second.cleared && !el.classList.contains('zg-enter') && !el.classList.contains('zg-exit'));
        \\  dom.applyPatchStream('D\t2\n');
        \\  assert.ok(!el.isConnected);
        \\  media.matches = false;
        \\  dom.applyPatchStream(append + 'D\t2\n');
        \\  const pending = timers.at(-1), next = root.querySelector('input').parentElement;
        \\  dom.dispose();
        \\  pending.fn();
        \\  assert.ok(pending.cleared && next.isConnected && !next.classList.contains('zg-exit'));
        \\  assert.equal(next.style.pointerEvents, 'auto');
        \\} finally {
        \\  dom.dispose(); root.remove();
        \\  Object.assign(window, { setTimeout, clearTimeout, matchMedia });
        \\}
        \\return true;
    );
}

test "browser motion: interrupted layout restores styles and discards old frames" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/dom.js");
    try guard.evalCheck(
        \\const { createDomHost } = await import('/dom.js');
        \\const root = document.createElement('main'); document.body.append(root);
        \\const { requestAnimationFrame, cancelAnimationFrame, matchMedia } = window;
        \\const media = {matches: false}, frames = [];
        \\window.matchMedia = () => media;
        \\window.requestAnimationFrame = fn => frames.push({fn});
        \\window.cancelAnimationFrame = id => { frames[id - 1].canceled = true; };
        \\const dom = createDomHost({ root });
        \\try {
        \\  dom.initialize('<div data-node-id="2" data-layout-id="card" style="transform:scale(1.2);transition:opacity 1s"><input></div><p data-node-id="3">Other</p>');
        \\  const card = root.firstElementChild, draft = card.firstElementChild;
        \\  card.getBoundingClientRect = () => ({ left: 0, top: card.previousElementSibling ? 25.5 : 0 });
        \\  const { transform, transition } = card.style;
        \\  const move = placement => dom.applyPatchStream('M\t2\t3\t' + placement + '\n');
        \\  draft.focus();
        \\  move('after');
        \\  const initial = frames.at(-1);
        \\  assert.ok(card.style.transform.includes('-25.5px'));
        \\  move('before');
        \\  const current = frames.at(-1);
        \\  initial.fn();
        \\  assert.ok(initial.canceled && card.style.transform.includes('25.5px'));
        \\  assert.equal(card.style.transition, 'none');
        \\  current.fn();
        \\  assert.ok(card.style.transition.includes('transform'));
        \\  assert.equal(card.style.transform, transform);
        \\  assert.equal(document.activeElement, draft);
        \\  move('after');
        \\  media.matches = true;
        \\  frames.at(-1).fn();
        \\  assert.equal(card.style.transition, transition);
        \\  assert.equal(card.style.transform, transform);
        \\  const count = frames.length;
        \\  move('before');
        \\  assert.equal(frames.length, count);
        \\  media.matches = false;
        \\  move('after');
        \\  const pending = frames.at(-1);
        \\  dom.dispose();
        \\  pending.fn();
        \\  assert.ok(pending.canceled);
        \\  assert.equal(card.style.transition, transition);
        \\  assert.equal(card.style.transform, transform);
        \\} finally {
        \\  dom.dispose(); root.remove();
        \\  Object.assign(window, { requestAnimationFrame, cancelAnimationFrame, matchMedia });
        \\}
        \\return true;
    );
}
