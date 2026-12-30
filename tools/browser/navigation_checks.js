const {createNavigation, linkCandidate} = await import('/navigation.js');
const frame = () => new Promise(resolve => requestAnimationFrame(resolve));

// A blocked traversal emits a second popstate when the edited entry is restored.
async function travel(action, count = 1) {
    await new Promise((resolve, reject) => {
        const timer = setTimeout(() => {
            window.removeEventListener('popstate', listener);
            reject(new Error('Missing popstate at ' + location.href));
        }, 3000);
        function listener() {
            if (--count) return;
            clearTimeout(timer);
            window.removeEventListener('popstate', listener);
            resolve();
        }
        window.addEventListener('popstate', listener);
        action();
    });
    await frame();
}

history.replaceState({owner: {value: 1}}, '', '/start');
history.scrollRestoration = 'auto';
const root = document.createElement('div');
root.innerHTML = '<header><input value="draft"></header><main></main>';
document.body.replaceChildren(root);
document.documentElement.style.overflowAnchor = 'none';
const header = root.firstElementChild, input = header.firstElementChild, main = root.lastElementChild;
main.style.height = 'calc(100vh + 2400px)';
input.focus();
input.setSelectionRange(1, 3);
function checkShell() {
    assert.equal(root.firstElementChild, header);
    assert.equal(header.firstElementChild, input);
    assert.equal(document.activeElement, input);
    assert.equal(input.value, 'draft');
    assert.equal(input.selectionStart, 1);
    assert.equal(input.selectionEnd, 3);
}

const routes = [], blocked = [];
let edited = false, lastURL, guardChecks = 0;
const nav = createNavigation({
    root,
    onRoute(url) {
        // Capture callback observations, including those made in popstate listeners.
        lastURL = url;
        routes.push([url instanceof URL && url.href === location.href, url.pathname, history.state?.owner?.value]);
        main.textContent = url.pathname;
    },
    shouldBlock() { ++guardChecks; return edited; },
    onBlocked: delta => blocked.push([delta, location.pathname]),
});
let refused = false;
try { createNavigation({root, onRoute() {}}); } catch { refused = true; }
assert.ok(refused, 'a second window owner must be rejected');
assert.equal(nav.managed, false);
assert.deepEqual(history.state.owner, {value: 1});
nav.settle();
await frame();
const length = history.length;

// Click classification must leave default handling, history and focus alone.
const anchor = document.createElement('a'), child = document.createElement('span');
main.append(anchor);
anchor.append(child);
function click(href, options = {}, prevent = false) {
    anchor.href = href;
    const event = new MouseEvent('click', {bubbles:true, cancelable:true, ...options});
    if (prevent) event.preventDefault();
    let result, cancelled;
    anchor.addEventListener('click', e => {
        try {
            result = linkCandidate(e);
            cancelled = e.defaultPrevented;
        } finally { e.preventDefault(); }
    }, {once:true});
    child.dispatchEvent(event);
    assert.equal(cancelled, prevent);
    return result;
}
const linked = click('page?q=1#row');
assert.equal(linked.anchor, anchor);
assert.equal(linked.url.href, location.origin + '/page?q=1#row');
assert.equal(click('?q=2#row').url.search, '?q=2');
assert.equal(click('/start').url.pathname, '/start');
for (const href of ['#row', '#', 'https://example.invalid/', 'http://[', 'javascript:void(0)',
    'mailto:editor@example.invalid', 'http://user@' + location.host, 'blob:' + location.origin + '/id'])
    assert.equal(click(href), null, href);
for (const option of ['metaKey', 'ctrlKey', 'altKey', 'shiftKey'])
    assert.equal(click('/next', {[option]:true}), null);
for (const button of [1, 2]) assert.equal(click('/next', {button}), null);
assert.equal(click('/next', {}, true), null);
for (const [name, value] of [['target','_blank'], ['target','_self'], ['download','']]) {
    anchor.setAttribute(name, value);
    assert.equal(click('/next'), null);
    anchor.removeAttribute(name);
}
const base = document.createElement('base');
base.target = '_blank';
document.head.append(base);
assert.equal(click('/next'), null);
base.remove();
assert.equal(linkCandidate(null), null);
assert.equal(linkCandidate({target:child}), null);
assert.equal(linkCandidate(new MouseEvent('click')), null);
anchor.remove();
checkShell();

// No navigation or notification on invalid URLs and failed browser writes.
for (const url of ['https://example.invalid/', '//example.invalid/path', 'data:,x', 'javascript:void(0)',
    'http://[', 'http://user@' + location.host, '', null]) {
    assert.equal(nav.push(url), false, url);
}
assert.equal(nav.push('/reserved', {zgNavigation: {}}), false);
assert.equal(nav.replaceQuery('?q=x#hash'), false);
for (const delta of [0, 1.5, '1', null, Infinity, NaN, -2147483649, 2147483648])
    assert.equal(nav.traverse(delta), false);
const previous = structuredClone(history.state);
assert.equal(nav.push('/bad', {uncloneable: () => {}}), false);
assert.deepEqual(history.state, previous);
assert.equal(history.scrollRestoration, 'auto');
assert.equal(nav.managed, false);
const original = history.replaceState;
try {
    history.replaceState = () => { throw new DOMException('write denied', 'SecurityError'); };
    assert.equal(nav.replaceQuery('?q=bad'), false);
    assert.equal(nav.savePosition(), false);
} finally {
    history.replaceState = original;
}
assert.equal(location.pathname + location.search, '/start');
assert.equal(history.length, length);
assert.deepEqual(routes, []);

scrollTo(0, 520);
await frame();
assert.equal(nav.savePosition(), true);
const destination = new URL('/next?q=1#section', location.href);
assert.equal(nav.push(destination, {owner: {value: 2}}), true);
assert.equal(nav.managed, true);
assert.equal(history.scrollRestoration, 'manual');
assert.notEqual(lastURL, destination, 'the callback owns a fresh URL');
assert.deepEqual(routes, [[true, '/next', 2]]);
assert.equal(nav.push(destination.href), true);
assert.equal(nav.replaceQuery('?q=2'), true);
assert.equal(location.search + location.hash, '?q=2#section');
assert.deepEqual(history.state.owner, {value: 2});
assert.equal(history.length, length + 1);
assert.equal(routes.length, 1);
checkShell();

// Content can appear after the route callback. Only settle schedules restoration.
const section = document.createElement('div');
section.id = 'section';
section.style.cssText = 'position:absolute;top:1400px;height:1px';
main.append(section);
await frame();
assert.notEqual(scrollY, 1400);
nav.settle();
assert.notEqual(scrollY, 1400);
await frame();
assert.equal(scrollY, 1400);
scrollTo(0, 730);
await frame();
nav.settle();
await frame();
assert.equal(scrollY, 730, 'settle must be one-shot');

await travel(() => history.back());
assert.deepEqual(routes.at(-1), [true, '/start', 1]);
assert.notEqual(scrollY, 520);
nav.settle();
await frame();
assert.equal(scrollY, 520);
await travel(() => history.forward());
assert.deepEqual(routes, [[true, '/next', 2], [true, '/start', 1], [true, '/next', 2]]);
assert.equal(location.search + location.hash, '?q=2#section');
nav.settle();
await frame();
assert.equal(scrollY, 730, 'saved position wins over fragment');
checkShell();

// Cancel once, then approve the second request only after returning to the editor.
edited = true;
await travel(() => history.back(), 2);
assert.deepEqual(blocked, [[-1, '/next']]);
assert.equal(routes.length, 3);
assert.equal(history.length, length + 1);
checkShell();
await travel(() => history.back(), 2);
assert.deepEqual(blocked, [[-1, '/next'], [-1, '/next']]);
assert.equal(routes.length, 3);
edited = false;
await travel(() => assert.equal(nav.traverse(blocked.at(-1)[0]), true));
assert.equal(routes.length, 4);
assert.deepEqual(routes.at(-1), [true, '/start', 1]);
nav.settle();
await frame();
checkShell();
edited = true;
await travel(() => history.forward(), 2);
assert.deepEqual(blocked.at(-1), [1, '/start']);
assert.equal(blocked.length, 3);
assert.equal(routes.length, 4);

// The browser still owns same-document hash changes, even while editing.
const checks = guardChecks;
await travel(() => { location.hash = 'native'; });
await travel(() => history.back());
assert.equal(location.hash, '');
assert.equal(guardChecks, checks);
assert.equal(routes.length, 4);
assert.equal(blocked.length, 3);
edited = false;

// An entry created after Back must not inherit the old branch's offset.
assert.equal(nav.push('/replacement#section'), true);
main.append(section);
nav.settle();
await frame();
assert.equal(scrollY, 1400);

// The next route, user input and disposal each cancel a pending frame.
assert.equal(nav.push('/brief#section'), true);
main.append(section);
nav.settle();
assert.equal(nav.push('/final'), true);
main.append(section);
await frame();
assert.notEqual(scrollY, 1400, 'stale fragment frame');
nav.settle();
await frame();
assert.equal(nav.push('/interactive#section'), true);
main.append(section);
nav.settle();
input.dispatchEvent(new PointerEvent('pointerdown', {bubbles: true}));
await frame();
assert.notEqual(scrollY, 1400, 'interaction cancelled pending scroll');
assert.equal(nav.push('/dispose#section'), true);
main.append(section);
nav.settle();
nav.dispose();
nav.dispose();
assert.equal(nav.push('/after-dispose'), false);
await frame();
assert.notEqual(scrollY, 1400, 'disposed frame');
assert.equal(history.scrollRestoration, 'auto');
const count = routes.length;
await travel(() => history.back());
assert.equal(routes.length, count);
checkShell();

// A new owner may claim the window and resolve an initial fragment after mount.
history.replaceState({}, '', '/fresh#section');
scrollTo(0, 0);
await frame();
const fresh = createNavigation({root, onRoute() {}});
fresh.settle();
await frame();
assert.equal(scrollY, 1400);
fresh.dispose();

// Fill Chromium's session history. A push can report its index before
// eviction of the oldest entry shifts every surviving index down by one.
for (let i = 0; i < 52; i++) history.pushState({}, '', '/seed/' + i);
await frame();
history.replaceState({}, '', '/list');
routes.length = blocked.length = 0;
const full = createNavigation({
    root,
    onRoute: url => routes.push(url.pathname),
    shouldBlock: () => edited,
    onBlocked: delta => blocked.push([delta, location.pathname + location.search + location.hash]),
});
assert.equal(full.push('/editor'), true);
await frame();
edited = true;
await travel(() => history.back(), 2);
assert.deepEqual(blocked, [[-1, '/editor']]);
assert.deepEqual(routes, ['/editor']);
checkShell();

// A native fragment adds a history entry without advancing the managed step.
await travel(() => { location.hash = 'draft'; });
assert.equal(full.replaceQuery('?rev=2'), true);
await travel(() => history.go(-2), 2);
assert.deepEqual(blocked.at(-1), [-2, '/editor?rev=2#draft']);
edited = false;
await travel(() => full.traverse(blocked.at(-1)[0]));
assert.deepEqual(routes, ['/editor', '/list']);
edited = true;
await travel(() => history.go(2), 2);
assert.deepEqual(blocked, [[-1, '/editor'], [-2, '/editor?rev=2#draft'], [2, '/list']]);
edited = false;
await travel(() => full.traverse(blocked.at(-1)[0]));
assert.deepEqual(routes, ['/editor', '/list', '/editor']);
assert.equal(location.search + location.hash, '?rev=2#draft');
checkShell();
full.dispose();
return true;
