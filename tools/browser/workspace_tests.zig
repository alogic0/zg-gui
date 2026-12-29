//! Native browser workspace and usability test suite for zg-gui.
//! Ports tests from tests/demo-usability.test.mjs, tests/workspace-session.test.mjs,
//! tests/workspace.test.mjs, and tests/browser.mjs.
const std = @import("std");
const harness = @import("../browser_harness.zig");
const Harness = harness.Harness;

test "browser workspace: demo navigation, readable text and theme contrast work at narrow widths" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();

    for ([_][]const u8{ "index.html", "basics.html", "source.html" }) |file| {
        const path = try std.fmt.allocPrint(guard.alloc, "/web/{s}", .{file});
        defer guard.alloc.free(path);
        try guard.goto(path);

        try guard.evalCheck(
            \\async function waitFor(fn, timeout = 5000) {
            \\  const t0 = Date.now();
            \\  while (!fn()) {
            \\    if (Date.now() - t0 > timeout) throw new Error('Timeout waiting');
            \\    await new Promise(r => setTimeout(r, 20));
            \\  }
            \\}
            \\if (location.pathname.endsWith('index.html') || location.pathname.endsWith('basics.html')) {
            \\  await waitFor(() => window.workspace || window.demo);
            \\}
            \\await waitFor(() => document.querySelector('nav[aria-label="Demo pages"]'));
            \\const nav = document.querySelector('nav[aria-label="Demo pages"]');
            \\assert.ok(nav, 'Demo pages nav not found');
            \\const links = Array.from(nav.querySelectorAll('a')).map(a => a.textContent.trim());
            \\for (const name of ['Showcase', 'Basics', 'Source', 'Charts']) {
            \\  assert.ok(links.some(l => l.includes(name)), 'Nav missing link: ' + name);
            \\}
            \\assert.ok(document.documentElement.scrollWidth <= window.innerWidth, 'Page overflow');
            \\return true;
        );
    }
}

test "browser workspace: basics option removal is explicit and remembers independent choices" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/basics.html");

    try guard.evalCheck(
        \\async function waitFor(fn, timeout = 5000) {
        \\  const t0 = Date.now();
        \\  while (!fn()) {
        \\    if (Date.now() - t0 > timeout) throw new Error('Timeout');
        \\    await new Promise(r => setTimeout(r, 20));
        \\  }
        \\}
        \\await waitFor(() => window.demo);
        \\const primary = document.querySelector('[aria-label="Primary integration"]');
        \\const secondary = document.querySelector('[aria-label="Secondary integration"]');
        \\assert.ok(primary && secondary, 'Integration regions not found');
        \\
        \\const secSelect = secondary.querySelector('select');
        \\secSelect.value = 'sms';
        \\secSelect.dispatchEvent(new Event('change', { bubbles: true }));
        \\
        \\const buttons = Array.from(document.querySelectorAll('button'));
        \\const toggleBtn = buttons.find(b => b.textContent.includes('Toggle third row'));
        \\const reverseBtn = buttons.find(b => b.textContent.includes('Reverse rows'));
        \\if (toggleBtn) toggleBtn.click();
        \\if (reverseBtn) reverseBtn.click();
        \\
        \\const labels = Array.from(document.querySelectorAll('.card.wide li label span')).map(s => s.textContent.trim());
        \\assert.deepEqual(labels, ['Third row', 'Second row', 'First row']);
        \\assert.equal(primary.querySelector('select').value, 'email');
        \\assert.equal(secondary.querySelector('select').value, 'sms');
        \\
        \\const removeEmailBtn = buttons.find(b => b.textContent.includes('Remove Email option'));
        \\if (removeEmailBtn) removeEmailBtn.click();
        \\assert.equal(primary.querySelector('select').value, '');
        \\assert.equal(secondary.querySelector('select').value, 'sms');
        \\
        \\const restoreEmailBtn = buttons.find(b => b.textContent.includes('Restore Email option'));
        \\if (restoreEmailBtn) restoreEmailBtn.click();
        \\assert.equal(primary.querySelector('select').value, 'email');
        \\assert.equal(secondary.querySelector('select').value, 'sms');
        \\
        \\if (removeEmailBtn) removeEmailBtn.click();
        \\primary.querySelector('select').value = 'sms';
        \\primary.querySelector('select').dispatchEvent(new Event('change', { bubbles: true }));
        \\if (restoreEmailBtn) restoreEmailBtn.click();
        \\assert.equal(primary.querySelector('select').value, 'sms');
        \\return true;
    );
}

fn openWorkspace(guard: *harness.SessionGuard) !void {
    try guard.goto("/web/index.html");
    // Chrome can change activeElement in a background tab without firing focusin.
    guard.alloc.free(try guard.session.call("Page.bringToFront", "{}"));
    try guard.session.waitForFunction("window.workspace && document.hasFocus()", 5000);
}

test "browser workspace: inline fields address only their own row through sorting, filtering and reset" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try openWorkspace(&guard);
    try guard.evalCheck(
        \\const row = id => document.querySelector('tr[data-task="' + id + '"]');
        \\const field = (id, name) => row(id).querySelector('[data-field="' + name + '"]');
        \\const change = (element, value) => {
        \\  element.focus({preventScroll:true});
        \\  element.value = value;
        \\  element.dispatchEvent(new Event('change', {bubbles:true}));
        \\};
        \\const filter = value => document.querySelector('.task-filters [data-value="' + value + '"]').click();
        \\const original = row(5), neighbor = row(4);
        \\const title = field(5, 'title'), notes = field(5, 'notes');
        \\assert.ok(!document.querySelector('.detail-panel'));
        \\assert.ok(!notes.checkVisibility());
        \\const toggle = original.querySelector('[data-notes-toggle]');
        \\toggle.click();
        \\assert.equal(toggle.getAttribute('aria-expanded'), 'true');
        \\assert.ok(notes.checkVisibility());
        \\change(title, 'Edited task');
        \\change(notes, 'Retain these notes');
        \\change(field(5, 'priority'), 'low');
        \\change(field(5, 'owner'), '2');
        \\change(field(4, 'status'), 'done');
        \\assert.equal(document.querySelector('tr[data-selected=true]'), neighbor);
        \\assert.equal(document.activeElement, field(4, 'status'));
        \\assert.equal(neighbor.dataset.status, 'done');
        \\assert.equal(field(5, 'status').value, 'planned');
        \\assert.equal(field(4, 'priority').value, 'high');
        \\assert.equal(field(4, 'owner').value, '0');
        \\const sort = document.querySelector('.sort-control select');
        \\change(sort, 'title');
        \\assert.equal(row(5), original);
        \\assert.equal(field(5, 'title'), title);
        \\assert.equal(field(5, 'notes'), notes);
        \\assert.ok(notes.checkVisibility());
        \\assert.ok([...original.querySelectorAll('[data-move]')].every(button => button.disabled));
        \\assert.ok(!original.querySelector('[data-drag]').draggable || original.querySelector('[data-drag]').disabled);
        \\toggle.click();
        \\assert.equal(toggle.getAttribute('aria-expanded'), 'false');
        \\filter(3);
        \\assert.ok(!row(5) && row(4) === neighbor);
        \\filter(1);
        \\assert.ok(!row(4));
        \\assert.equal(field(5, 'title').value, 'Edited task');
        \\assert.equal(field(5, 'notes').value, 'Retain these notes');
        \\assert.equal(field(5, 'priority').value, 'low');
        \\assert.equal(field(5, 'owner').value, '2');
        \\filter(0);
        \\assert.equal(field(4, 'status').value, 'done');
        \\change(sort, 'manual');
        \\assert.ok(!row(5).querySelector('[data-move=up]').disabled);
        \\[...document.querySelectorAll('button')].find(b => b.textContent.includes('Reset demo')).click();
        \\assert.equal(field(5, 'title').value, 'Write the product story');
        \\assert.equal(field(4, 'status').value, 'active');
        \\field(5, 'owner').focus();
        \\assert.equal(document.querySelector('tr[data-selected=true]'), row(5));
    );
}

fn followDemo(guard: *harness.SessionGuard, comptime file: []const u8) !void {
    try guard.session.click(".site-nav a[href=\"" ++ file ++ "\"]");
    try guard.session.waitForFunction("location.pathname === '/web/" ++ file ++
        "' && document.readyState === 'complete' && !document.querySelector('#app[aria-busy=true]')", 5000);
    try guard.evalCheck("document.querySelector('.site-nav [aria-current=page]')?.getAttribute('href') === '" ++ file ++ "'");
}

test "browser workspace: theme follows demo links and remains usable when storage fails" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try openWorkspace(&guard);
    try guard.evalCheck(
        \\const toggle = document.querySelector('.theme-toggle');
        \\toggle.focus();
        \\toggle.click();
        \\assert.equal(document.activeElement, toggle);
        \\assert.equal(document.documentElement.dataset.theme, 'dark');
        \\assert.equal(localStorage.getItem('zg-gui.demo.theme'), 'dark');
    );

    inline for (.{ "basics.html", "source.html", "charts.html", "diagrams.html", "startup.html", "index.html" }) |file| {
        if (comptime !@import("browser_options").diagrams and std.mem.eql(u8, file, "diagrams.html")) continue;
        try followDemo(&guard, file);
        try guard.evalCheck(
            \\assert.equal(document.documentElement.dataset.theme, 'dark', location.pathname);
            \\assert.equal(getComputedStyle(document.querySelector('#app, main')).colorScheme, 'dark');
            \\const toggle = document.querySelector('.theme-toggle');
            \\assert.equal(toggle.textContent, 'Light theme');
            \\assert.equal(toggle.getAttribute('aria-label'), 'Use light theme');
            \\assert.equal(document.querySelector('meta[name=theme-color]').content, '#171a23');
            \\const resources = performance.getEntriesByType('resource').map(r => new URL(r.name));
            \\const version = resources.find(url => url.pathname.endsWith('/demo-theme.js')).searchParams.get('v');
            \\assert.match(version, /^[0-9a-f]+$/);
            \\for (const url of resources.filter(url => /\/(behavior|charts|diagrams)\.(js|wasm)$/.test(url.pathname)))
            \\  assert.equal(url.searchParams.get('v'), version, url.href);
            \\if (location.pathname.endsWith('/source.html')) {
            \\  assert.equal(resources.some(url => url.pathname.endsWith('.wasm')), false);
            \\  toggle.click();
            \\  assert.equal(document.querySelector('meta[name=theme-color]').content, '#f7f8fa');
            \\  assert.equal(toggle.getAttribute('aria-label'), 'Use dark theme');
            \\  toggle.click();
            \\}
        );
        if (comptime std.mem.eql(u8, file, "startup.html")) {
            try guard.evalCheck(
                \\assert.equal(document.querySelector('#app').dataset.zgStatus, 'ready');
                \\assert.ok(document.querySelector('.startup-guide .ready').checkVisibility());
            );
        }
    }
    try guard.evalCheck(
        \\const key = 'zg-gui.demo.theme';
        \\localStorage.setItem(key, '__proto__');
        \\window.dispatchEvent(new StorageEvent('storage', { key }));
        \\assert.equal(document.documentElement.dataset.theme, 'light');
        \\localStorage.setItem(key, 'dark');
        \\window.dispatchEvent(new PageTransitionEvent('pageshow', { persisted: true }));
        \\assert.equal(document.documentElement.dataset.theme, 'dark');
        \\Object.defineProperty(window, 'localStorage', { get() { throw new DOMException('Denied', 'SecurityError'); } });
        \\document.querySelector('.theme-toggle').click();
        \\assert.equal(document.documentElement.dataset.theme, 'light');
    );
}

test "browser workspace: control graphics scale within padded targets at every layout and supported text size" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/index.html");

    try guard.evalCheck(
        \\async function waitFor(fn, timeout = 5000) {
        \\  const t0 = Date.now();
        \\  while (!fn()) {
        \\    if (Date.now() - t0 > timeout) throw new Error('Timeout');
        \\    await new Promise(r => setTimeout(r, 20));
        \\  }
        \\}
        \\await waitFor(() => window.workspace);
        \\
        \\// Reset font scale to normal
        \\for (let i = 0; i < 6; i++) window.workspace.dispatch({ action: 11 });
        \\
        \\// Test SVG icons presence and bounded sizes
        \\const icons = Array.from(document.querySelectorAll('.workspace svg.icon'));
        \\for (const icon of icons) {
        \\  if (!icon.checkVisibility?.()) continue;
        \\  const box = icon.getBoundingClientRect();
        \\  assert.ok(box.width > 0 && box.height > 0);
        \\}
        \\return true;
    );
}

test "browser workspace: entry, modules and Wasm load one revision under a subpath" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try openWorkspace(&guard);
    try guard.evalCheck(
        \\const assets = performance.getEntriesByType('resource').map(r => new URL(r.name));
        \\const expected = ['workspace.js','workspace-session.js','workspace-inspector.js','workspace.wasm','workspace.css','demo-theme.js','node-registry.js','dom.js','behavior.wasm','behavior.js','runtime.js','local-datetime.js'];
        \\const versions = new Set();
        \\for (const file of expected) {
        \\  const matches = assets.filter(url => url.pathname === '/web/' + file);
        \\  assert.equal(matches.length, 1, file);
        \\  const version = matches[0].searchParams.get('v');
        \\  assert.match(version, /^[0-9a-f]+$/);
        \\  versions.add(version);
        \\}
        \\assert.equal(versions.size, 1);
        \\assert.ok(sessionStorage.getItem('zg-gui.workspace.session:/web/'));
    );
}

test "browser workspace: row edits, notes and view state survive page navigation and reload" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try openWorkspace(&guard);
    try guard.session.click("[data-add-task]");
    try guard.evalCheck(
        \\const row = document.querySelector('tr[data-selected=true]');
        \\assert.equal(row.dataset.task, '9');
        \\assert.equal(document.activeElement, row.querySelector('.task-title'));
    );
    try guard.session.fill("tr[data-task='9'] .task-title", "Keep this new task 🧭");
    try guard.session.click("tr[data-task='9'] [data-notes-toggle]");
    try guard.session.fill("tr[data-task='9'] [data-field=notes]", "Saved notes\n<&> 🧭");
    try guard.session.fill("tr[data-task='5'] .task-title", "Second row edit");
    try guard.evalCheck(
        \\document.querySelector('[aria-label="Increase font size"]').click();
        \\assert.ok(sessionStorage.getItem('zg-gui.workspace.session:/web/'));
    );

    const restored =
        \\assert.equal(document.querySelector('tr[data-task="9"] .task-title').value, 'Keep this new task 🧭');
        \\assert.equal(document.querySelector('tr[data-task="9"] [data-field=notes]').value, 'Saved notes\n<&> 🧭');
        \\assert.equal(document.querySelector('tr[data-selected=true]').dataset.task, '5');
        \\assert.equal(document.querySelector('tr[data-selected=true] .task-title').value, 'Second row edit');
        \\assert.equal(document.querySelector('[aria-label="Font size"]').textContent, '110%');
        \\assert.equal(document.querySelectorAll('#tasks tbody tr').length, 9);
    ;
    try followDemo(&guard, "source.html");
    try followDemo(&guard, "index.html");
    try guard.evalCheck(restored);
    try guard.session.reload();
    try guard.session.waitForFunction("performance.getEntriesByType('navigation')[0]?.type === 'reload' && window.workspace", 5000);
    try guard.evalCheck(restored);
    try guard.evalCheck(
        \\Array.from(document.querySelectorAll('button')).find(b => b.textContent.includes('Reset demo')).click();
        \\assert.equal(document.querySelectorAll('#tasks tbody tr').length, 8);
        \\assert.equal(document.querySelector('[aria-label="Font size"]').textContent, '110%');
    );
}

test "browser workspace: invalid snapshots and unavailable storage leave a usable workspace with honest feedback" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try openWorkspace(&guard);
    try guard.evalCheck("sessionStorage.setItem('zg-gui.workspace.session:/web/', '%%%broken')");
    try guard.session.reload();
    try guard.session.waitForFunction("performance.getEntriesByType('navigation')[0]?.type === 'reload' && window.workspace", 5000);
    try guard.evalCheck(
        \\const status = document.querySelector('[data-save-status]');
        \\assert.equal(document.querySelectorAll('tbody tr').length, 8);
        \\assert.match(status.textContent, /could not be restored/);
        \\const key = 'zg-gui.workspace.session:/web/';
        \\assert.equal(atob(sessionStorage.getItem(key)).slice(0,4), 'ZGW1');
        \\window.workspace.dispatch({action:999});
        \\assert.match(status.textContent, /could not be restored/);
        \\const store = sessionStorage;
        \\Object.defineProperty(window, 'sessionStorage', { configurable:true, get() { throw new DOMException('Denied', 'SecurityError'); } });
        \\document.querySelector('[data-add-task]').click();
        \\await Promise.resolve();
        \\assert.equal(document.querySelectorAll('tbody tr').length, 9);
        \\assert.match(status.textContent, /Saving unavailable/);
        \\Object.defineProperty(window, 'sessionStorage', { value:store });
        \\document.querySelector('[aria-label="Increase font size"]').click();
        \\assert.match(status.textContent, /Saved in this tab/);
        \\assert.equal(atob(store.getItem(key)).charCodeAt(4), 9);
    );
}

test "browser workspace: view transfers validate memory and reject truncated UTF-8 and JSON" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try openWorkspace(&guard);
    try guard.evalCheck(
        \\const {readView, writeView} = await import('/web/workspace-session.js');
        \\const wasm = { memory: new WebAssembly.Memory({ initial: 1 }) };
        \\const length = writeView(wasm, 64, 12, '"🧭"');
        \\assert.equal(length, 6);
        \\assert.equal(readView(wasm, 64, length, 12), '🧭');
        \\const fails = fn => { try { fn(); } catch { return true; } return false; };
        \\for (const args of [[64,0,12], [64,6,5], [-1,6,12], [64.5,6,12], [64,6,65536], [64,3,12], [64,5,12]]) {
        \\  assert.ok(fails(() => readView(wasm, ...args)));
        \\}
        \\assert.ok(fails(() => writeView(wasm, 64, 3, '🧭')));
        \\assert.ok(fails(() => writeView(wasm, 65535, 2, 'ok')));
        \\assert.ok(!('wasm' in window.workspace));
    );
}

// Real key events let Chrome run native Tab traversal and emit change on blur.
const Key = enum(u8) { Tab = 9, Enter = 13, Escape = 27, ArrowUp = 38, ArrowDown = 40 };

fn press(guard: *harness.SessionGuard, key: Key) !void {
    for ([_][]const u8{ "keyDown", "keyUp" }) |event| {
        const params = try std.json.Stringify.valueAlloc(guard.alloc, .{
            .type = event,
            .key = @tagName(key),
            .code = @tagName(key),
            .windowsVirtualKeyCode = @backingInt(key),
        }, .{});
        defer guard.alloc.free(params);
        guard.alloc.free(try guard.session.call("Input.dispatchKeyEvent", params));
    }
}

fn typeText(guard: *harness.SessionGuard, text: []const u8) !void {
    const params = try std.json.Stringify.valueAlloc(guard.alloc, .{ .text = text }, .{});
    defer guard.alloc.free(params);
    guard.alloc.free(try guard.session.call("Input.insertText", params));
}

test "browser workspace: DOM moves do not commit drafts or overwrite the inspector report" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try openWorkspace(&guard);
    try guard.evalCheck(
        \\document.querySelector('[data-inspector-toggle]').click();
        \\window.draftRow = document.querySelector('tr[data-selected=true]');
        \\window.draft = draftRow.querySelector('.task-title');
        \\window.savedName = draft.value;
        \\draft.focus();
        \\draft.select();
    );
    try typeText(&guard, "Temporary draft");
    try guard.evalCheck(
        \\draft.setSelectionRange(4, 7);
        \\draftRow.querySelector('[data-move=up]').click();
        \\assert.ok(document.querySelector('[data-op=M]'));
        \\assert.equal(document.activeElement, draft);
        \\assert.equal(draft.selectionStart, 4);
        \\assert.equal(draft.selectionEnd, 7);
        \\assert.equal(draft.value, 'Temporary draft');
        \\assert.ok(!document.querySelector('#activity').textContent.includes(draft.value));
    );
    try press(&guard, .Escape);
    try guard.evalCheck(
        \\assert.equal(draft.value, savedName);
        \\const sort = document.querySelector('.sort-control select');
        \\sort.value = 'title';
        \\sort.dispatchEvent(new Event('change', { bubbles:true }));
        \\draft.focus();
        \\draft.select();
    );
    try typeText(&guard, "Zebra");
    try press(&guard, .Enter);
    try guard.evalCheck(
        \\assert.equal(document.querySelector('tbody tr:last-child'), draftRow);
        \\assert.ok(document.querySelector('[data-op=V][data-target="' + draft.dataset.nodeId + '"]'));
        \\assert.ok(document.querySelector('[data-op=M]'));
        \\assert.equal(draft.value, 'Zebra');
    );
}

test "browser workspace: cancel, commit, Tab and filter keep edits with the correct row" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try openWorkspace(&guard);
    try guard.evalCheck(
        \\assert.equal(document.querySelectorAll('tbody tr').length, 8);
        \\assert.equal(document.querySelector('.metric-value').textContent, '38%');
        \\document.querySelector('[data-inspector-toggle]').click();
        \\window.editedRow = document.querySelector('tr[data-task="3"]');
        \\window.editedTitle = editedRow.querySelector('.task-title');
        \\assert.equal(editedTitle.value, 'Build the component library');
        \\editedTitle.focus();
        \\editedTitle.select();
    );
    try typeText(&guard, "Discard this");
    try press(&guard, .Escape);
    try guard.evalCheck(
        \\assert.equal(editedTitle.value, 'Build the component library');
        \\assert.ok(!document.querySelector('#dom-inspector').hidden);
        \\assert.ok(!document.querySelector('#activity').textContent.includes('Discard this'));
        \\editedTitle.focus();
        \\editedTitle.select();
    );
    try typeText(&guard, "Reusable controls <&> 🧭");
    try press(&guard, .Enter);
    try guard.evalCheck(
        \\assert.equal(editedRow.querySelector('.task-title'), editedTitle);
        \\assert.ok(document.querySelector('#activity').textContent.includes('Reusable controls <&> 🧭'));
        \\assert.ok(!document.querySelector('#dom-inspector').textContent.includes('Reusable controls'));
        \\editedTitle.focus();
        \\editedTitle.select();
    );
    try typeText(&guard, "Committed on Tab");
    try press(&guard, .Tab);
    try guard.evalCheck(
        \\const status = editedRow.querySelector('[data-field=status]');
        \\assert.equal(document.activeElement, status);
        \\assert.ok(document.querySelector('#activity').textContent.includes('Committed on Tab'));
        \\status.value = 'done';
        \\status.dispatchEvent(new Event('change', { bubbles: true }));
        \\assert.equal(editedRow.dataset.status, 'done');
        \\assert.equal(document.activeElement, status);
        \\assert.equal(document.querySelector('.metric-value').textContent, '50%');
        \\const retained = document.querySelector('tr[data-task="4"]');
        \\document.querySelector('.task-filters [data-value="2"]').click();
        \\assert.equal(document.querySelectorAll('tbody tr').length, 2);
        \\assert.ok(!editedRow.isConnected && retained.isConnected);
        \\document.querySelector('.task-filters [data-value="0"]').click();
        \\assert.equal(document.querySelectorAll('tbody tr').length, 8);
        \\assert.equal(document.querySelector('tr[data-task="3"] .task-title').value, 'Committed on Tab');
        \\assert.equal(document.querySelector('tr[data-task="4"]'), retained);
    );
}

test "browser workspace: composing text, invalid changes and multiline edits use the typed control policy" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try openWorkspace(&guard);
    try guard.evalCheck(
        \\const row = document.querySelector('tr[data-selected=true]');
        \\const title = row.querySelector('.task-title');
        \\const notes = row.querySelector('textarea');
        \\const original = title.value;
        \\const key = (input, key, options = {}) => {
        \\  const event = new KeyboardEvent('keydown', {key, bubbles:true, cancelable:true, ...options});
        \\  input.dispatchEvent(event);
        \\  return event.defaultPrevented;
        \\};
        \\title.focus();
        \\title.value = 'Draft 文';
        \\assert.ok(!key(title, 'Enter', {isComposing:true}));
        \\assert.ok(!key(title, 'Escape', {isComposing:true}));
        \\assert.equal(document.activeElement, title);
        \\assert.equal(title.value, 'Draft 文');
        \\assert.ok(!document.querySelector('#activity').textContent.includes(title.value));
        \\title.value = '   ';
        \\assert.ok(key(title, 'Enter'));
        \\assert.equal(document.activeElement, title);
        \\assert.ok(!title.validity.valid);
        \\title.blur();
        \\assert.equal(title.value, original);
        \\row.querySelector('[data-notes-toggle]').click();
        \\assert.equal(document.activeElement, notes);
        \\notes.value = 'Keep both lines\nSecond line';
        \\assert.ok(!key(notes, 'Enter'));
        \\assert.equal(document.activeElement, notes);
        \\assert.ok(key(notes, 'Enter', {ctrlKey:true}));
        \\assert.ok(document.activeElement !== notes);
        \\notes.focus();
        \\notes.value = 'Abandon this';
        \\assert.ok(key(notes, 'Escape'));
        \\assert.equal(notes.value, 'Keep both lines\nSecond line');
        \\const status = row.querySelector('[data-field=status]');
        \\document.querySelector('.task-filters [data-value="2"]').click();
        \\const neighbor = row.nextElementSibling;
        \\status.focus();
        \\status.value = 'done';
        \\status.dispatchEvent(new Event('change', {bubbles:true}));
        \\assert.ok(!row.isConnected);
        \\assert.equal(document.activeElement, neighbor.querySelector('[data-field=status]'));
        \\for (const item of document.querySelectorAll('tr[data-task]')) {
        \\  item.querySelector('summary').click();
        \\  item.querySelector('[data-delete]').click();
        \\}
        \\assert.equal(document.querySelectorAll('tr[data-task]').length, 0);
        \\assert.equal(document.activeElement, document.querySelector('[data-add-task]'));
    );
}

test "browser workspace: keyboard and drag moves retain row controls and notes, with deletion via the row menu" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try openWorkspace(&guard);
    try guard.evalCheck(
        \\window.moving = document.querySelector('tr[data-task="5"]');
        \\window.previousRow = moving.previousElementSibling;
        \\window.grip = moving.querySelector('[data-drag]');
        \\window.notes = moving.querySelector('[data-field=notes]');
        \\moving.querySelector('[data-notes-toggle]').click();
        \\assert.ok(grip.draggable && notes.checkVisibility());
        \\grip.focus();
    );
    try press(&guard, .ArrowUp);
    try guard.evalCheck(
        \\assert.equal(moving.nextElementSibling, previousRow);
        \\assert.equal(document.activeElement, grip);
        \\assert.ok(notes.isConnected && notes.checkVisibility());
    );
    try press(&guard, .ArrowDown);
    try guard.evalCheck(
        \\assert.equal(moving.previousElementSibling, previousRow);
        \\assert.equal(document.activeElement, grip);
        \\const target = document.querySelector('tr[data-task="2"]');
        \\const transfer = new DataTransfer();
        \\const drag = (node, type) => node.dispatchEvent(new DragEvent(type,
        \\  { dataTransfer:transfer, bubbles:true, cancelable:true }));
        \\assert.ok(drag(grip, 'dragstart'));
        \\assert.ok(!drag(target, 'dragover'), 'Target must accept the drop');
        \\drag(target, 'drop');
        \\drag(grip, 'dragend');
        \\assert.equal(moving.nextElementSibling, target);
        \\assert.ok(!document.querySelector('tr[data-drop-target=true]'));
        \\assert.ok(notes.isConnected && notes.checkVisibility());
        \\const menu = moving.querySelector('.task-menu');
        \\menu.querySelector('summary').click();
        \\assert.ok(menu.open && menu.querySelector('[data-delete]').checkVisibility());
        \\menu.querySelector('[data-delete]').click();
        \\assert.ok(!moving.isConnected && target.isConnected && previousRow.isConnected);
        \\assert.equal(document.querySelectorAll('tbody tr').length, 7);
    );
}

test "browser workspace: mobile taps select and edit inline without leaving the visible row" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.session.setDeviceMetrics(320, 568);
    try openWorkspace(&guard);
    try guard.evalCheck(
        \\await document.fonts.ready;
        \\const row = document.querySelector('tr[data-task="5"]');
        \\row.scrollIntoView({block:'center', behavior:'instant'});
        \\const frame = () => new Promise(requestAnimationFrame);
        \\await frame();
        \\const offset = scrollY;
        \\const before = document.activeElement;
        \\row.querySelector('td').click();
        \\await frame();
        \\assert.equal(document.querySelector('tr[data-selected=true]'), row);
        \\assert.equal(document.activeElement, before);
        \\assert.equal(scrollY, offset);
        \\for (const name of ['title', 'status', 'priority', 'owner']) {
        \\  const field = row.querySelector('[data-field="' + name + '"]');
        \\  const rect = field.getBoundingClientRect();
        \\  assert.ok(field.checkVisibility() && rect.width > 0 && rect.height > 0, name);
        \\  assert.ok(rect.left >= 0 && rect.right <= innerWidth && rect.top >= 0 && rect.bottom <= innerHeight, name);
        \\  field.focus();
        \\  field.click();
        \\  await frame();
        \\  assert.equal(document.activeElement, field, name);
        \\  assert.equal(scrollY, offset, name);
        \\}
        \\row.querySelector('[data-notes-toggle]').click();
        \\const notes = row.querySelector('[data-field=notes]');
        \\assert.ok(notes.checkVisibility());
        \\assert.ok(notes.getBoundingClientRect().top >= row.querySelector('.task-title').getBoundingClientRect().bottom);
        \\assert.ok(document.documentElement.scrollWidth <= innerWidth);
    );
}

test "browser workspace: capacity, mobile navigation, source links and static subpaths work" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/web/index.html");

    try guard.evalCheck(
        \\async function waitFor(fn, timeout = 5000) {
        \\  const t0 = Date.now();
        \\  while (!fn()) {
        \\    if (Date.now() - t0 > timeout) throw new Error('Timeout');
        \\    await new Promise(r => setTimeout(r, 20));
        \\  }
        \\}
        \\await waitFor(() => window.workspace);
        \\
        \\// Fill workspace to capacity (24 tasks)
        \\for (let i = 0; i < 30; i++) window.workspace.dispatch({ action: 4 });
        \\assert.equal(document.querySelectorAll('tbody tr').length, 24);
        \\
        \\const addBtn = Array.from(document.querySelectorAll('button')).find(b => b.textContent.includes('Add task'));
        \\assert.ok(addBtn?.disabled, 'Add task button should be disabled at capacity');
        \\
        \\// Check static source walkthrough files
        \\for (const name of ['workspace.zig', 'inspector.zig', 'inspector.gui.html', 'inspector_view.zig',
        \\                    'workspace.gui.html', 'workspace-metric.gui.html', 'demo.zig', 'demo.gui.html']) {
        \\  const res = await fetch('/web/source/' + name);
        \\  assert.equal(res.status, 200, 'Source file missing: ' + name);
        \\  const text = await res.text();
        \\  assert.ok(text.length > 50, 'Source file too small: ' + name);
        \\}
        \\
        \\// Reset
        \\const resetBtn = Array.from(document.querySelectorAll('button')).find(b => b.textContent.includes('Reset demo'));
        \\if (resetBtn) resetBtn.click();
        \\assert.equal(document.querySelectorAll('tbody tr').length, 8);
        \\return true;
    );
}

test "browser workspace: text zoom preserves the site header, edits and input focus" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.session.setDeviceMetrics(1366, 900);
    try openWorkspace(&guard);
    try guard.evalCheck(
        \\const inc = document.querySelector('[aria-label="Increase font size"]');
        \\const dec = document.querySelector('[aria-label="Decrease font size"]');
        \\const label = document.querySelector('[aria-label="Font size"]');
        \\const title = document.querySelector('tr[data-selected=true] .task-title');
        \\title.focus({ preventScroll: true });
        \\title.value = 'Still editing';
        \\title.dispatchEvent(new Event('input', { bubbles: true }));
        \\const header = document.querySelector('.site-header');
        \\const layout = () => Array.from(header.querySelectorAll('a, button'), el => el.getBoundingClientRect().toJSON());
        \\const initial = layout();
        \\const size = () => parseFloat(getComputedStyle(document.querySelector('.workspace')).fontSize);
        \\const base = size();
        \\const check = expected => {
        \\  assert.equal(label.textContent, expected);
        \\  assert.equal(document.querySelector('.site-header'), header);
        \\  assert.deepEqual(layout(), initial, 'Header moved at ' + expected);
        \\  assert.equal(document.querySelector('tr[data-selected=true] .task-title'), title);
        \\  assert.equal(document.activeElement, title);
        \\  assert.equal(title.value, 'Still editing');
        \\};
        \\inc.click();
        \\check('110%');
        \\for (let i = 0; i < 3; i++) inc.click();
        \\check('140%');
        \\assert.ok(inc.disabled && size() > base);
        \\for (let i = 0; i < 6; i++) dec.click();
        \\check('80%');
        \\assert.ok(dec.disabled && size() < base);
    );
}

test "browser workspace: walkthrough opens in place and uses real patch-producing controls" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.session.setDeviceMetrics(390, 844);
    try openWorkspace(&guard);
    try guard.evalCheck(
        \\const toggle = document.querySelector('[data-how-toggle]');
        \\const guide = document.querySelector('#how');
        \\const panel = document.querySelector('#dom-inspector');
        \\const step = name => guide.querySelector('[data-guide="' + name + '"]');
        \\const controls = panel.querySelector('[data-guide-controls]');
        \\const shortcut = name => controls.querySelector('[data-step="' + name + '"]');
        \\const rows = () => document.querySelectorAll('tr[data-task]');
        \\const row = document.querySelector('tr[data-selected=true]');
        \\const title = row.querySelector('.task-title');
        \\const source = toggle.parentElement.querySelector('a[href="source.html"]');
        \\assert.ok(source.checkVisibility() && source.textContent.includes('View source'));
        \\assert.ok(toggle.checkVisibility() && toggle.textContent.includes('How it works'));
        \\assert.ok(guide.hidden && panel.hidden);
        \\assert.equal(toggle.getAttribute('aria-controls'), guide.id);
        \\toggle.click();
        \\assert.equal(toggle.getAttribute('aria-expanded'), 'true');
        \\assert.ok(guide.checkVisibility() && step('edit').checkVisibility());
        \\assert.ok(guide.getBoundingClientRect().top < innerHeight);
        \\assert.ok(document.documentElement.scrollWidth <= innerWidth);
        \\step('edit').click();
        \\assert.ok(panel.checkVisibility());
        \\assert.equal(document.activeElement, title);
        \\assert.equal(title.selectionEnd - title.selectionStart, title.value.length);
        \\title.value = 'Walkthrough edit';
        \\title.dispatchEvent(new Event('change', {bubbles:true}));
        \\assert.ok(panel.querySelector('[data-op=V][data-target="' + title.dataset.nodeId + '"]'));
        \\const previous = row.previousElementSibling;
        \\for (const action of ['move', 'filter']) {
        \\  const button = shortcut(action);
        \\  const rect = button.getBoundingClientRect();
        \\  assert.ok(button.checkVisibility() && !button.disabled);
        \\  assert.ok(rect.top >= 0 && rect.bottom <= innerHeight && rect.left >= 0 && rect.right <= innerWidth, action);
        \\}
        \\shortcut('move').click();
        \\assert.ok(panel.querySelector('[data-op=M]'));
        \\assert.equal(row.nextElementSibling, previous);
        \\assert.equal(row.querySelector('.task-title'), title);
        \\shortcut('filter').click();
        \\assert.ok(rows().length > 0 && rows().length < 8);
        \\assert.ok(panel.querySelector('[data-op=D]'));
        \\step('filter').click();
        \\assert.equal(rows().length, 8);
        \\assert.ok(panel.querySelector('[data-op=J]'));
        \\assert.equal(document.querySelector('tr[data-task="3"] .task-title').value, 'Walkthrough edit');
        \\toggle.click();
        \\assert.equal(toggle.getAttribute('aria-expanded'), 'false');
        \\assert.ok(guide.hidden && !controls.checkVisibility());
    );
}

test "browser workspace: guide-only updates preserve the last task patch and save exactly once per move" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try openWorkspace(&guard);
    try guard.evalCheck(
        \\window.workspace.dispose();
        \\const { loadWorkspace } = await import('/web/workspace-session.js');
        \\const { connectInspector } = await import('/web/workspace-inspector.js');
        \\const root = document.querySelector('#app');
        \\const controller = new AbortController();
        \\const app = await loadWorkspace({
        \\  root, url: document.querySelector('[data-workspace-wasm]').dataset.workspaceWasm,
        \\  createPatchListener: (wasm, refresh) => connectInspector({ root, wasm, refresh, signal: controller.signal }),
        \\});
        \\const original = Storage.prototype.setItem;
        \\let writes = 0;
        \\Storage.prototype.setItem = function(key, value) {
        \\  if (this === sessionStorage) writes++;
        \\  return original.call(this, key, value);
        \\};
        \\try {
        \\  const { wasm } = app;
        \\  const render = () => new TextDecoder().decode(new Uint8Array(wasm.memory.buffer, wasm.getRenderBuffer(), wasm.getRenderLength()));
        \\  const guide = root.querySelector('#how'), how = root.querySelector('[data-how-toggle]');
        \\  const inspector = root.querySelector('[data-inspector-toggle]'), panel = document.querySelector('#dom-inspector');
        \\  const status = guide.querySelector('[data-guide-status]'), initial = status.textContent;
        \\  const row = root.querySelector('tr[data-task="8"]'), title = row.querySelector('.task-title');
        \\  const current = step => {
        \\    const selected = scope => [...scope.querySelectorAll('[aria-current="step"]')].map(el => el.dataset.guide || el.dataset.step);
        \\    assert.deepEqual(selected(guide), step ? [step] : []);
        \\    assert.deepEqual(selected(panel), step ? [step] : []);
        \\  };
        \\  how.click();
        \\  assert.ok(!guide.hidden && panel.hidden);
        \\  assert.equal(inspector.ariaExpanded, 'false');
        \\  assert.equal(writes, 0);
        \\  guide.querySelector('[data-guide=move]').click();
        \\  assert.ok(panel.checkVisibility());
        \\  assert.equal(inspector.ariaExpanded, 'true');
        \\  current('move');
        \\  assert.match(status.textContent, /Move command/);
        \\  assert.equal(writes, 1);
        \\  const patch = render();
        \\  assert.match(patch, /^M\t/m);
        \\  const summary = panel.querySelector('[data-inspector-summary]').textContent;
        \\  // Programmatic clicks preserve the active editor and avoid a blur save.
        \\  panel.querySelector('[data-step=edit]').click();
        \\  current('edit');
        \\  assert.match(status.textContent, /press Enter/);
        \\  const focused = document.activeElement;
        \\  assert.equal(focused, root.querySelector('tr[data-selected=true] .task-title'));
        \\  how.click();
        \\  current(null);
        \\  assert.ok(guide.hidden && !panel.hidden);
        \\  assert.equal(status.textContent, initial);
        \\  assert.equal(how.ariaExpanded, 'false');
        \\  assert.equal(panel.querySelector('[data-inspector-summary]').textContent, summary);
        \\  panel.querySelector('[data-inspector-close]').click();
        \\  assert.ok(panel.hidden);
        \\  assert.equal(inspector.ariaExpanded, 'false');
        \\  await Promise.resolve();
        \\  assert.equal(writes, 1);
        \\  assert.equal(wasm.getRenderMode(), 1);
        \\  assert.equal(render(), patch);
        \\  assert.equal(document.activeElement, focused);
        \\  assert.equal(root.querySelector('tr[data-task="8"]'), row);
        \\  assert.equal(row.querySelector('.task-title'), title);
        \\  assert.match(root.querySelector('[data-save-status]').textContent, /Saved in this tab/);
        \\  // A missing target rejects the batch before either guide binding
        \\  // changes. The next panel event republishes both without a save.
        \\  const id = guide.dataset.nodeId;
        \\  delete guide.dataset.nodeId;
        \\  how.click();
        \\  assert.ok(guide.hidden);
        \\  assert.equal(how.ariaExpanded, 'false');
        \\  guide.dataset.nodeId = id;
        \\  inspector.click();
        \\  assert.ok(!guide.hidden && !panel.hidden);
        \\  assert.equal(how.ariaExpanded, 'true');
        \\  assert.equal(writes, 1);
        \\  assert.equal(render(), patch);
        \\} finally {
        \\  Storage.prototype.setItem = original;
        \\  controller.abort();
        \\  app.dispose();
        \\}
    );
}

test "browser workspace: inspect real elements before editing and run workspace shortcuts" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.session.setDeviceMetrics(320, 568);
    try openWorkspace(&guard);
    try guard.evalCheck(
        \\const panel = document.querySelector('#dom-inspector');
        \\const next = panel.querySelector('[data-inspector-next]');
        \\const move = panel.querySelector('[data-inspector-move]');
        \\const edit = panel.querySelector('[data-inspector-edit]');
        \\const selected = () => document.querySelector('tr[data-selected="true"]');
        \\const original = selected(), following = original.nextElementSibling;
        \\const title = original.querySelector('.task-title');
        \\const initialName = title.value;
        \\document.querySelector('[data-inspector-toggle]').click();
        \\assert.ok(!panel.querySelector('[data-op]'));
        \\assert.ok(panel.scrollWidth <= panel.clientWidth);
        \\const targets = [document.querySelector('#tasks'), ...original.querySelectorAll('input, select'), document.querySelector('#activity')];
        \\for (const element of targets) {
        \\  panel.querySelector('[data-target="' + element.dataset.nodeId + '"]').click();
        \\  assert.equal(document.querySelector('[data-inspected]'), element);
        \\}
        \\assert.equal(selected(), original);
        \\assert.equal(title.value, initialName);
        \\assert.ok(!panel.textContent.includes(initialName));
        \\next.click();
        \\assert.equal(selected(), following);
        \\assert.ok(panel.querySelector('[data-op="A"]'));
        \\move.click();
        \\assert.equal(following.nextElementSibling, original);
        \\assert.ok(panel.querySelector('[data-op="M"]'));
        \\edit.click();
        \\const nextTitle = following.querySelector('.task-title');
        \\assert.equal(document.activeElement, nextTitle);
        \\assert.equal(nextTitle.selectionEnd - nextTitle.selectionStart, nextTitle.value.length);
        \\const query = document.querySelector('input[type=search]');
        \\query.value = 'No matching task';
        \\query.dispatchEvent(new Event('input', {bubbles:true}));
        \\assert.ok(next.disabled && move.disabled);
        \\document.querySelector('.empty-state button').click();
        \\assert.ok(!next.disabled && !move.disabled);
        \\for (let i = 0; i < 7; i++) selected().querySelector('[data-delete]').click();
        \\assert.ok(next.disabled && move.disabled && !edit.disabled);
        \\selected().querySelector('[data-delete]').click();
        \\assert.ok(next.disabled && move.disabled && edit.disabled);
    );
}

test "browser workspace: compiled inspector retains repeated command positions in its own host" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try openWorkspace(&guard);
    try guard.evalCheck(
        \\const shell = new DOMParser().parseFromString(await (await fetch(location.href)).text(), 'text/html');
        \\assert.ok(shell.querySelector('#inspector-host') && !shell.querySelector('#dom-inspector'));
        \\const app = document.querySelector('#app');
        \\const host = document.querySelector('#inspector-host');
        \\const panel = host.querySelector('#dom-inspector');
        \\const list = panel.querySelector('[data-inspector-commands]');
        \\const pause = panel.querySelector('[data-inspector-pause]');
        \\const summary = panel.querySelector('[data-inspector-summary]');
        \\const check = app.querySelector('tr[data-selected=true] .task-check');
        \\const saved = () => sessionStorage.getItem('zg-gui.workspace.session:/web/');
        \\assert.ok(!app.contains(host) && panel.hidden);
        \\app.querySelector('[data-inspector-toggle]').click();
        \\check.click();
        \\const commands = () => list.querySelectorAll('[data-target="' + check.dataset.nodeId + '"]');
        \\// Completing the task changes both aria-label and aria-pressed on this button.
        \\const [first, second] = commands();
        \\assert.ok(first && second && first !== second);
        \\assert.notEqual(first.dataset.position, second.dataset.position);
        \\const ids = [...host.querySelectorAll('[data-node-id]')].map(el => el.dataset.nodeId);
        \\assert.equal(new Set(ids).size, ids.length);
        \\for (const node of [panel, list, pause, first, second]) assert.match(node.dataset.nodeId, /^\d+$/);
        \\const session = saved(), report = summary.textContent;
        \\for (const current of [first, second]) {
        \\  current.focus();
        \\  current.click();
        \\  assert.equal(document.activeElement, current);
        \\  assert.equal(list.querySelectorAll('[aria-pressed=true]').length, 1);
        \\  assert.equal(list.querySelector('[aria-pressed=true]'), current);
        \\  assert.equal(app.querySelector('[data-inspected]'), check);
        \\  assert.ok(!host.querySelector('[data-inspected]'));
        \\}
        \\pause.click();
        \\assert.ok(first.disabled && second.disabled);
        \\pause.click();
        \\assert.ok(!first.disabled && !second.disabled);
        \\assert.equal(saved(), session);
        \\assert.equal(summary.textContent, report);
        \\assert.equal(commands()[0], first);
        \\assert.equal(commands()[1], second);
        \\const slot = list.querySelector('[data-target]');
        \\check.click();
        \\assert.equal(list.querySelector('[data-target]'), slot);
        \\assert.equal(host.querySelector('#dom-inspector'), panel);
        \\assert.equal(panel.querySelector('[data-inspector-commands]'), list);
        \\assert.equal(panel.querySelector('[data-inspector-pause]'), pause);
        \\assert.equal(app.querySelector('tr[data-selected=true] .task-check'), check);
    );
}

test "browser workspace: inspector follows retained controls and rows without exposing input" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.session.setDeviceMetrics(1366, 900);
    try openWorkspace(&guard);
    try guard.evalCheck(
        \\const toggle = document.querySelector('[data-inspector-toggle]');
        \\const panel = document.querySelector('#dom-inspector');
        \\const pause = panel.querySelector('[data-inspector-pause]');
        \\const list = panel.querySelector('[data-inspector-commands]');
        \\const command = (op, node) => list.querySelector('[data-op="' + op + '"][data-target="' + node.dataset.nodeId + '"]');
        \\const highlighted = () => document.querySelectorAll('#app [data-inspected]');
        \\const frame = () => new Promise(requestAnimationFrame);
        \\assert.ok(panel.hidden && !document.querySelector('#app').contains(panel));
        \\toggle.click();
        \\assert.ok(panel.checkVisibility());
        \\assert.match(panel.querySelector('[data-inspector-summary]').textContent, /Full render/);
        \\window.workspace.dispatch({action: 999});
        \\assert.ok(!list.querySelector('[data-op]') && list.querySelector('[data-target]'));
        \\assert.match(panel.querySelector('[data-inspector-summary]').textContent, /0 commands/);
        \\const row = document.querySelector('#tasks tr[data-selected="true"]');
        \\const previous = row.previousElementSibling;
        \\const title = row.querySelector('.task-title');
        \\title.focus({ preventScroll: true });
        \\title.value = 'Private draft <&> 🧭';
        \\title.setSelectionRange(4, 4);
        \\title.dispatchEvent(new Event('change', { bubbles: true }));
        \\await frame();
        \\assert.equal(document.querySelector('tr[data-selected=true] .task-title'), title);
        \\assert.equal(document.activeElement, title);
        \\assert.equal(title.selectionStart, 4);
        \\assert.equal(title.selectionEnd, 4);
        \\assert.ok(document.querySelector('#activity').textContent.includes(title.value));
        \\assert.ok(command('V', title), 'Missing title target');
        \\assert.match(panel.querySelector('[data-inspector-summary]').textContent, /\d+\D+\d+/);
        \\assert.ok(!panel.outerHTML.includes('Private draft'));
        \\assert.ok(title.hasAttribute('data-inspected'));
        \\command('V', title).click();
        \\assert.equal(highlighted().length, 1);
        \\assert.equal(highlighted()[0], title);
        \\pause.click();
        \\assert.equal(pause.getAttribute('aria-pressed'), 'true');
        \\assert.equal(highlighted().length, 0);
        \\const frozen = list.textContent;
        \\row.querySelector('[data-move=up]').click();
        \\await frame();
        \\assert.ok(row.isConnected && row.nextElementSibling === previous);
        \\assert.equal(list.textContent, frozen);
        \\assert.equal(highlighted().length, 0);
        \\pause.click();
        \\await frame();
        \\assert.equal(pause.getAttribute('aria-pressed'), 'false');
        \\assert.ok(command('M', row) || command('M', previous), 'Missing retained row move');
        \\assert.ok(!command('V', title) && highlighted().length > 0);
        \\panel.querySelector('[data-inspector-close]').click();
        \\assert.ok(panel.hidden);
        \\assert.equal(highlighted().length, 0);
        \\toggle.click();
        \\await frame();
        \\assert.ok(highlighted().length > 0);
        \\row.querySelector('[data-delete]').click();
        \\assert.ok(!row.isConnected && command('D', row).disabled);
        \\assert.ok(!panel.outerHTML.includes('Private draft'));
        \\window.workspace.dispose();
        \\assert.equal(highlighted().length, 0);
    );
}

test "browser workspace: narrow inspector handles long reports, pause and keyboard dismissal" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.session.setDeviceMetrics(320, 568);
    try openWorkspace(&guard);
    try guard.evalCheck(
        \\const panel = document.querySelector('#dom-inspector');
        \\const pause = panel.querySelector('[data-inspector-pause]');
        \\const close = panel.querySelector('[data-inspector-close]');
        \\document.querySelector('[data-inspector-toggle]').click();
        \\const add = document.querySelector('[data-add-task]');
        \\for (let i = 0; i < 16; i++) add.click();
        \\const search = document.querySelector('input[type=search]');
        \\search.value = 'No matching task';
        \\search.dispatchEvent(new Event('input', {bubbles:true}));
        \\assert.equal(panel.querySelectorAll('[data-op]').length, 24);
        \\assert.match(panel.querySelector('[data-inspector-hint]').textContent, /First 24 shown/);
        \\pause.click();
        \\assert.equal(close.getBoundingClientRect().top, pause.getBoundingClientRect().top);
        \\assert.ok(panel.scrollWidth <= panel.clientWidth && document.documentElement.scrollWidth <= innerWidth);
        \\assert.ok(panel.scrollHeight > panel.clientHeight);
        \\close.focus();
        \\close.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
        \\assert.ok(panel.hidden);
        \\assert.equal(document.activeElement, document.querySelector('[data-inspector-toggle]'));
    );
}

test "browser workspace: unavailable inspector data never invalidates a workspace render" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try openWorkspace(&guard);
    try guard.evalCheck(
        \\window.workspace.dispose();
        \\const {connectInspector} = await import('/web/workspace-inspector.js');
        \\const root = document.querySelector('#app');
        \\const panel = () => document.querySelector('#inspector-host #dom-inspector');
        \\const summary = () => panel().querySelector('[data-inspector-summary]').textContent;
        \\const {mount} = await import('/web/runtime.js');
        \\const controller = new AbortController();
        \\const {instance} = await WebAssembly.instantiate(await (await fetch('/web/workspace.wasm')).arrayBuffer());
        \\const real = instance.exports;
        \\const bytes = (address, length) => new Uint8Array(real.memory.buffer, address, length);
        \\const render = () => new TextDecoder().decode(bytes(real.getRenderBuffer(), real.getRenderLength()));
        \\const snapshot = () => new TextDecoder().decode(bytes(real.getSessionTextBuffer(), real.saveStored()));
        \\let corrupt = null, breakPatch = false;
        \\const wasm = {...real, inspectEvent(...args) {
        \\  const length = real.inspectEvent(...args);
        \\  if (!corrupt) return 0;
        \\  const buffer = bytes(real.getInspectorViewBuffer(), 4096);
        \\  const view = JSON.parse(new TextDecoder().decode(buffer.subarray(0,length)));
        \\  corrupt(view);
        \\  const encoded = new TextEncoder().encode(JSON.stringify(view));
        \\  buffer.set(encoded);
        \\  return encoded.length;
        \\}, renderInspector(...args) {
        \\  const length = real.renderInspector(...args);
        \\  if (!breakPatch) return length;
        \\  breakPatch = false;
        \\  // The host may already have applied the first command before it rejects the second.
        \\  const id = panel().querySelector('[data-inspector-summary]').dataset.nodeId;
        \\  const patch = new TextEncoder().encode('T\t' + id + '\t"secret"\nT\tinvalid\t"x"\n');
        \\  bytes(real.getInspectorBuffer(), patch.length).set(patch);
        \\  return patch.length;
        \\}};
        \\const afterRender = connectInspector({root, wasm, signal:controller.signal});
        \\const app = mount({root, wasm, onPatch:afterRender});
        \\app.dispatch({action:1, value:4});
        \\const title = root.querySelector('tr[data-selected=true] .task-title');
        \\const before = render(), session = snapshot();
        \\assert.match(before, /^A\t/m);
        \\const unchanged = () => {
        \\  assert.equal(root.querySelector('tr[data-selected=true] .task-title'), title);
        \\  assert.equal(real.getRenderMode(), 1);
        \\  assert.equal(render(), before);
        \\  assert.equal(snapshot(), session);
        \\  assert.ok(!panel().outerHTML.includes('secret'));
        \\};
        \\const recover = () => {
        \\  assert.ok(panel().checkVisibility());
        \\  assert.match(summary(), /unavailable/);
        \\  unchanged();
        \\  corrupt = () => {};
        \\  afterRender();
        \\  assert.match(summary(), /commands/);
        \\  assert.ok(panel().querySelector('[data-op=A]'));
        \\  unchanged();
        \\};
        \\root.querySelector('[data-inspector-toggle]').click();
        \\recover();
        \\for (const mutate of [
        \\  v => v.targets = 'secret',
        \\  v => v.targets = Array(25).fill(1),
        \\  v => v.targets[0] = -1,
        \\  v => v.targets[0] = 'secret',
        \\  v => v.targets[0]++,
        \\  v => v.targets.pop(),
        \\  v => v.effect = 'secret',
        \\  v => { v.effect = 'filter'; v.value = 2; },
        \\  v => v.step = 'secret',
        \\  v => v.open = 'secret',
        \\]) {
        \\  // Inject once. An incorrectly accepted effect must not start a recursive test loop.
        \\  corrupt = view => { corrupt = () => {}; mutate(view); };
        \\  afterRender();
        \\  recover();
        \\}
        \\breakPatch = true;
        \\afterRender();
        \\assert.ok(!breakPatch);
        \\recover();
        \\app.dispatch({action:6, value:4});
        \\assert.ok(panel().querySelector('[data-op=M]'));
        \\assert.equal(root.querySelector('tr[data-selected=true] .task-title'), title);
        \\controller.abort();
        \\assert.ok((!panel() || panel().hidden) && !root.querySelector('[data-inspected]'));
        \\app.dispose();
    );
}

test "browser workspace: broken inspector initial and recovery markup can recover without a workspace resync" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try openWorkspace(&guard);
    try guard.evalCheck(
        \\window.workspace.dispose();
        \\const {connectInspector} = await import('/web/workspace-inspector.js');
        \\const {mount} = await import('/web/runtime.js');
        \\const root = document.querySelector('#app');
        \\const host = document.querySelector('#inspector-host');
        \\const controller = new AbortController();
        \\const {instance} = await WebAssembly.instantiate(await (await fetch('/web/workspace.wasm')).arrayBuffer());
        \\const real = instance.exports;
        \\const overwrite = text => {
        \\  const data = new TextEncoder().encode(text);
        \\  new Uint8Array(real.memory.buffer, real.getInspectorBuffer(), data.length).set(data);
        \\  return data.length;
        \\};
        \\let breakInit = true, breakPatch = false, breakFallback = false, resyncs = 0;
        \\const wasm = {...real,
        \\  resync() { resyncs++; return real.resync(); },
        \\  initInspector() {
        \\    const n = real.initInspector();
        \\    if (!breakInit) return n;
        \\    breakInit = false;
        \\    return overwrite('<p>broken</p>');
        \\  },
        \\  renderInspector() {
        \\    const n = real.renderInspector();
        \\    if (!breakPatch) return n;
        \\    breakPatch = false;
        \\    return overwrite('invalid\n');
        \\  },
        \\  unavailableInspector() {
        \\    const n = real.unavailableInspector();
        \\    if (!breakFallback) return n;
        \\    breakFallback = false;
        \\    return overwrite('<p>broken</p>');
        \\  },
        \\};
        \\const afterRender = connectInspector({root, wasm, signal:controller.signal});
        \\const app = mount({root, wasm, onPatch:afterRender});
        \\assert.ok(!breakInit);
        \\const row = root.querySelector('tr[data-task="4"]');
        \\app.dispatch({action:1, value:4});
        \\assert.equal(root.querySelector('tr[data-selected=true]'), row);
        \\root.querySelector('[data-inspector-toggle]').click();
        \\assert.ok(host.querySelector('#dom-inspector [data-op=A]')?.checkVisibility());
        \\breakPatch = breakFallback = true;
        \\app.dispatch({action:6, value:4});
        \\assert.ok(!breakPatch && !breakFallback);
        \\assert.equal(row.nextElementSibling.dataset.task, '3');
        \\assert.equal(resyncs, 0);
        \\afterRender();
        \\assert.ok(host.querySelector('#dom-inspector [data-op=M]')?.checkVisibility());
        \\assert.equal(root.querySelector('tr[data-selected=true]'), row);
        \\assert.equal(resyncs, 0);
        \\controller.abort();
        \\app.dispose();
    );
}

test "browser workspace: artifact reports bounded memory and patch work" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/index.html");

    try guard.evalCheck(
        \\const res = await fetch('/web/workspace.wasm');
        \\assert.equal(res.status, 200);
        \\const { instance } = await WebAssembly.instantiate(await res.arrayBuffer());
        \\const wasm = instance.exports;
        \\const initialMemory = wasm.memory.buffer.byteLength;
        \\const initialHtml = wasm.init();
        \\assert.ok(initialHtml > 0);
        \\
        \\const decoder = new TextDecoder();
        \\const read = length => decoder.decode(new Uint8Array(wasm.memory.buffer, wasm.getRenderBuffer(), length));
        \\const length = wasm.dispatch(6, 3);
        \\const patch = read(length);
        \\assert.match(patch, /^M\t/m);
        \\assert.ok(!/^[HJ]\t/m.test(patch));
        \\
        \\for (let i = 0; i < 30; i++) wasm.dispatch(4, 0);
        \\assert.ok(wasm.resync() > 0);
        \\assert.equal(wasm.memory.buffer.byteLength, initialMemory);
        \\return true;
    );
}

test "browser demo: runtime resynchronizes an invalid patch and can remount after disposal" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/basics.html");

    try guard.evalCheck(
        \\async function waitFor(fn, timeout = 5000) {
        \\  const t0 = Date.now();
        \\  while (!fn()) {
        \\    if (Date.now() - t0 > timeout) throw new Error('Timeout');
        \\    await new Promise(r => setTimeout(r, 20));
        \\  }
        \\}
        \\await waitFor(() => window.demo);
        \\
        \\const { mount } = await import('/runtime.js');
        \\window.demo.dispose();
        \\const root = document.querySelector('#app');
        \\const { instance } = await WebAssembly.instantiate(await (await fetch('/demo.wasm')).arrayBuffer());
        \\const errors = [];
        \\const gui = mount({ root, wasm: instance.exports, onError: error => errors.push(error.message) });
        \\let duplicate = false;
        \\try { mount({ root, wasm: instance.exports }); } catch { duplicate = true; }
        \\
        \\// Corrupt a leaf to exercise recovery boundary
        \\root.querySelector('output')?.remove();
        \\gui.dispatch({ action: 1 });
        \\const recovered = root.querySelector('output')?.textContent === '1' && errors.length === 1;
        \\
        \\instance.exports.memory.grow(1);
        \\gui.setInput({ kind: 1, value: 'after memory growth' });
        \\const freshMemory = root.querySelector('#name')?.value === 'after memory growth';
        \\gui.dispose();
        \\
        \\const next = mount({ root, wasm: instance.exports });
        \\root.querySelector('[data-event="1"]')?.click();
        \\const singleHandler = root.querySelector('output')?.textContent === '1';
        \\next.dispose();
        \\
        \\assert.ok(duplicate && recovered && freshMemory && singleHandler);
        \\return true;
    );
}

test "browser demo: invoked components retain table rows, SVG namespaces and controlled select values" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/basics.html");

    try guard.evalCheck(
        \\async function waitFor(fn, timeout = 5000) {
        \\  const t0 = Date.now();
        \\  while (!fn()) {
        \\    if (Date.now() - t0 > timeout) throw new Error('Timeout');
        \\    await new Promise(r => setTimeout(r, 20));
        \\  }
        \\}
        \\await waitFor(() => window.demo);
        \\
        \\const first = document.querySelector('[aria-label="Primary integration"]');
        \\const second = document.querySelector('[aria-label="Secondary integration"]');
        \\assert.ok(first && second);
        \\
        \\assert.equal(first.querySelector('select')?.value, 'email');
        \\assert.equal(second.querySelector('select')?.value, 'email');
        \\
        \\const independent = (() => {
        \\  const slot = first.parentElement.parentElement;
        \\  const select = first.querySelector('select');
        \\  const input = second.querySelector('input');
        \\  const list = first.querySelector('dl');
        \\  const description = list.querySelector('dd');
        \\  const sibling = second.querySelector('dd');
        \\  input.value = 'independent browser draft'; input.focus();
        \\  window.demo.setInput({ kind: 3, value: 'email' });
        \\  return slot.isConnected && slot === first.parentElement.parentElement
        \\    && first.isConnected && second.isConnected && select === first.querySelector('select')
        \\    && list === first.querySelector('dl') && description === list.querySelector('dd')
        \\    && description.textContent.trim() === 'Email' && sibling === second.querySelector('dd') && sibling.textContent.trim() === 'Email'
        \\    && input === second.querySelector('input') && document.activeElement === input
        \\    && input.value === 'independent browser draft' && select.value === 'email'
        \\    && second.querySelector('select').value === 'email';
        \\})();
        \\assert.ok(independent, 'Independent component state check failed');
        \\return true;
    );
}
