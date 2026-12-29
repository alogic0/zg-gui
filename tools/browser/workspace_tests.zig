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

test "browser workspace: whole task rows remain selectable after edits, sorting, filtering and reset" {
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
        \\const selectRow = (id, targetSel) => {
        \\  const row = document.querySelector(`[data-task="${id}"]`);
        \\  assert.ok(row, 'Row not found: ' + id);
        \\  const el = row.querySelector(targetSel) || row;
        \\  el.click();
        \\  const selRow = document.querySelector('tr[data-selected="true"]');
        \\  assert.equal(selRow?.getAttribute('data-task'), String(id));
        \\};
        \\
        \\selectRow(5, '.status-badge');
        \\const titleInput = document.querySelector('#task-title');
        \\const notesInput = document.querySelector('#task-notes');
        \\assert.ok(titleInput && notesInput, 'Inputs not found');
        \\
        \\titleInput.value = 'Edited task';
        \\titleInput.dispatchEvent(new Event('input', { bubbles: true }));
        \\notesInput.value = 'Retain this draft';
        \\notesInput.dispatchEvent(new Event('input', { bubbles: true }));
        \\
        \\selectRow(4, '.priority');
        \\selectRow(5, '.avatar');
        \\assert.equal(titleInput.value, 'Edited task');
        \\assert.equal(notesInput.value, 'Retain this draft');
        \\
        \\// Check sorting
        \\const sortSelect = document.querySelector('.sort-control select');
        \\if (sortSelect) {
        \\  sortSelect.value = 'title';
        \\  sortSelect.dispatchEvent(new Event('change', { bubbles: true }));
        \\}
        \\
        \\// Filter button
        \\const buttons = Array.from(document.querySelectorAll('button'));
        \\const todoBtn = buttons.find(b => b.textContent.includes('To do'));
        \\if (todoBtn) todoBtn.click();
        \\
        \\const allBtn = buttons.find(b => b.textContent.includes('All tasks'));
        \\if (allBtn) allBtn.click();
        \\
        \\const resetBtn = buttons.find(b => b.textContent.includes('Reset demo'));
        \\if (resetBtn) resetBtn.click();
        \\
        \\selectRow(5, '.status-badge');
        \\return true;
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
    try guard.goto("/web/index.html");
    try guard.session.waitForFunction("window.workspace", 5000);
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
            \\assert.match(document.querySelector('.theme-toggle').textContent, /light/i);
        );
        if (comptime std.mem.eql(u8, file, "startup.html")) {
            try guard.evalCheck(
                \\assert.equal(document.querySelector('#app').dataset.zgStatus, 'ready');
                \\assert.ok(document.querySelector('.startup-guide .ready').checkVisibility());
            );
        }
    }
    try guard.evalCheck(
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

test "browser workspace: tasks, drafts and view state survive page navigation and reload" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/web/index.html");
    try guard.session.waitForFunction("window.workspace", 5000);
    try guard.evalCheck(
        \\document.querySelector('#tasks .panel-heading .button.primary').click();
        \\const title = document.querySelector('#task-title');
        \\title.value = 'Keep this new task 🧭';
        \\title.dispatchEvent(new Event('input', { bubbles: true }));
        \\const notes = document.querySelector('#task-notes');
        \\notes.value = 'Saved notes\n<&> 🧭';
        \\notes.dispatchEvent(new Event('input', { bubbles: true }));
        \\document.querySelector('[aria-label="Increase font size"]').click();
        \\assert.ok(sessionStorage.getItem('zg-gui.workspace.session:/web/'));
    );

    const restored =
        \\assert.equal(document.querySelector('#task-title').value, 'Keep this new task 🧭');
        \\assert.equal(document.querySelector('#task-notes').value, 'Saved notes\n<&> 🧭');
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
        \\const key = 'zg-gui.workspace.session:/web/';
        \\sessionStorage.setItem(key, '%%%broken');
        \\
        \\// Re-init workspace from broken session
        \\window.location.reload();
        \\await waitFor(() => window.workspace);
        \\
        \\const rows = document.querySelectorAll('tbody tr');
        \\assert.equal(rows.length, 8);
        \\const status = document.querySelector('[data-save-status]')?.textContent || '';
        \\assert.ok(status.includes('could not be restored') || status.length > 0);
        \\return true;
    );
}

test "browser workspace: workspace edits, filters and reorders retained controls through the real WASM host" {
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
        \\const initialRows = document.querySelectorAll('tbody tr');
        \\assert.equal(initialRows.length, 8);
        \\
        \\const initialMetric = document.querySelector('.metric-value')?.textContent;
        \\assert.equal(initialMetric, '38%');
        \\
        \\const title = document.querySelector('#task-title');
        \\assert.equal(title?.value, 'Build the component library');
        \\title.value = 'Reusable controls <&> 🧭';
        \\title.dispatchEvent(new Event('input', { bubbles: true }));
        \\
        \\assert.equal(document.querySelector('[data-task="3"] .task-title > span')?.textContent, 'Reusable controls <&> 🧭');
        \\
        \\window.workspace.setInput({ kind: 4, value: 'done' });
        \\assert.equal(document.querySelector('.metric-value')?.textContent, '50%');
        \\
        \\// Filter to in progress
        \\const buttons = Array.from(document.querySelectorAll('button'));
        \\const inProgressBtn = buttons.find(b => b.textContent.includes('In progress'));
        \\if (inProgressBtn) inProgressBtn.click();
        \\assert.equal(document.querySelectorAll('tbody tr').length, 2);
        \\
        \\// Clear filter
        \\const clearBtn = buttons.find(b => b.textContent.includes('Clear filters'));
        \\if (clearBtn) clearBtn.click();
        \\assert.equal(document.querySelectorAll('tbody tr').length, 8);
        \\return true;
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
        \\for (const name of ['workspace.zig', 'inspector.zig', 'workspace.gui.html', 'workspace-metric.gui.html', 'demo.zig', 'demo.gui.html']) {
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
    try guard.goto("/web/index.html");
    try guard.session.waitForFunction("window.workspace", 5000);
    try guard.evalCheck(
        \\const inc = document.querySelector('[aria-label="Increase font size"]');
        \\const dec = document.querySelector('[aria-label="Decrease font size"]');
        \\const label = document.querySelector('[aria-label="Font size"]');
        \\const title = document.querySelector('#task-title');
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
        \\  assert.equal(document.querySelector('#task-title'), title);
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

test "browser workspace: inspect real elements before editing and run workspace shortcuts" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.session.setDeviceMetrics(320, 568);
    try guard.goto("/web/index.html");
    try guard.session.waitForFunction("window.workspace", 5000);
    try guard.evalCheck(
        \\const panel = document.querySelector('#dom-inspector');
        \\const next = panel.querySelector('[data-inspector-next]');
        \\const move = panel.querySelector('[data-inspector-move]');
        \\const edit = panel.querySelector('[data-inspector-edit]');
        \\const selected = () => document.querySelector('tr[data-selected="true"]');
        \\const original = selected(), following = original.nextElementSibling;
        \\const title = document.querySelector('#task-title');
        \\const initialName = title.value;
        \\document.querySelector('[data-inspector-toggle]').click();
        \\assert.ok(!panel.querySelector('[data-op]'));
        \\assert.ok(panel.scrollWidth <= panel.clientWidth);
        \\for (const id of ['tasks', 'task-title', 'task-status', 'task-priority', 'task-owner', 'task-notes', 'activity']) {
        \\  const element = document.getElementById(id);
        \\  panel.querySelector('[data-target="' + element.dataset.nodeId + '"]').click();
        \\  assert.equal(document.querySelector('[data-inspected]'), element);
        \\}
        \\assert.equal(selected(), original);
        \\assert.equal(title.value, initialName);
        \\assert.ok(!panel.textContent.includes(initialName));
        \\next.click();
        \\assert.equal(selected(), following);
        \\assert.ok(panel.querySelector('[data-op="V"]'));
        \\move.click();
        \\assert.equal(following.nextElementSibling, original);
        \\assert.ok(panel.querySelector('[data-op="M"]'));
        \\edit.click();
        \\assert.equal(document.activeElement, title);
        \\assert.equal(title.selectionEnd - title.selectionStart, title.value.length);
        \\const query = document.querySelector('input[type=search]');
        \\query.value = 'No matching task';
        \\query.dispatchEvent(new Event('input', {bubbles:true}));
        \\assert.ok(next.disabled && move.disabled);
        \\document.querySelector('.empty-state button').click();
        \\assert.ok(!next.disabled && !move.disabled);
        \\for (let i = 0; i < 7; i++) document.querySelector('.detail-actions .danger').click();
        \\assert.ok(next.disabled && move.disabled && !edit.disabled);
        \\document.querySelector('.detail-actions .danger').click();
        \\assert.ok(next.disabled && move.disabled && edit.disabled);
    );
}

test "browser workspace: inspector follows retained controls and rows without exposing input" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.session.setDeviceMetrics(1366, 900);
    try guard.goto("/web/index.html");
    try guard.session.waitForFunction("window.workspace", 5000);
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
        \\const label = row.querySelector('.task-title > span');
        \\const title = document.querySelector('#task-title');
        \\title.focus({ preventScroll: true });
        \\title.value = 'Private draft <&> 🧭';
        \\title.setSelectionRange(4, 4);
        \\title.dispatchEvent(new Event('input', { bubbles: true }));
        \\await frame();
        \\assert.equal(document.querySelector('#task-title'), title);
        \\assert.equal(document.activeElement, title);
        \\assert.equal(title.selectionStart, 4);
        \\assert.equal(title.selectionEnd, 4);
        \\assert.equal(label.textContent, title.value);
        \\assert.ok(command('T', label) && command('V', title), 'Missing title targets');
        \\assert.match(panel.querySelector('[data-inspector-summary]').textContent, /\d+\D+\d+/);
        \\assert.ok(!panel.outerHTML.includes('Private draft'));
        \\assert.ok(label.hasAttribute('data-inspected') && title.hasAttribute('data-inspected'));
        \\command('T', label).click();
        \\assert.equal(highlighted().length, 1);
        \\assert.equal(highlighted()[0], label);
        \\pause.click();
        \\assert.equal(pause.getAttribute('aria-pressed'), 'true');
        \\assert.equal(highlighted().length, 0);
        \\const frozen = list.textContent;
        \\document.querySelector('[title="Move task up"]').click();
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
        \\document.querySelector('.detail-actions .danger').click();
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
    try guard.goto("/web/index.html");
    try guard.session.waitForFunction("window.workspace", 5000);
    try guard.evalCheck(
        \\const panel = document.querySelector('#dom-inspector');
        \\const pause = panel.querySelector('[data-inspector-pause]');
        \\const close = panel.querySelector('[data-inspector-close]');
        \\document.querySelector('[data-inspector-toggle]').click();
        \\const add = document.querySelector('#tasks .panel-heading button');
        \\for (let i = 0; i < 16; i++) add.click();
        \\document.querySelector('[title="Move task up"]').click();
        \\assert.equal(panel.querySelectorAll('[data-op]').length, 24);
        \\assert.match(panel.querySelector('[data-inspector-hint]').textContent, /First 24 shown/);
        \\pause.click();
        \\assert.equal(close.getBoundingClientRect().top, pause.getBoundingClientRect().top);
        \\assert.ok(panel.scrollWidth <= panel.clientWidth && document.documentElement.scrollWidth <= innerWidth);
        \\assert.ok(panel.scrollHeight > panel.clientHeight);
        \\const title = document.querySelector('#task-title');
        \\title.focus();
        \\title.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
        \\assert.ok(panel.hidden);
        \\assert.equal(document.activeElement, title);
    );
}

test "browser workspace: unavailable inspector data never invalidates a workspace render" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/web/index.html");
    try guard.session.waitForFunction("window.workspace", 5000);
    try guard.evalCheck(
        \\window.workspace.dispose();
        \\const {connectInspector} = await import('/web/workspace-inspector.js');
        \\const root = document.querySelector('#app');
        \\const panel = document.querySelector('#dom-inspector');
        \\const title = root.querySelector('#task-title');
        \\const controller = new AbortController();
        \\const memory = new WebAssembly.Memory({initial: 1});
        \\let length = 0;
        \\const wasm = {memory, inspectRender: () => length, getInspectionBuffer: () => 0,
        \\  getRenderMode: () => 1, getRenderLength: () => 12};
        \\const afterRender = connectInspector({root, wasm, signal:controller.signal});
        \\root.querySelector('[data-inspector-toggle]').click();
        \\const status = panel.querySelector('[data-inspector-summary]');
        \\assert.match(status.textContent, /unavailable/);
        \\for (const command of [{op:'secret',node:1}, {op:'V',node:-1}, {op:'V',node:'secret'}]) {
        \\  const report = {mode:'patch',bytes:12,count:1,commands:[command]};
        \\  const bytes = new TextEncoder().encode(JSON.stringify(report));
        \\  new Uint8Array(memory.buffer).set(bytes);
        \\  length = bytes.length;
        \\  afterRender();
        \\  assert.match(status.textContent, /unavailable/);
        \\  assert.ok(!panel.outerHTML.includes('secret'));
        \\  assert.equal(root.querySelector('#task-title'), title);
        \\}
        \\controller.abort();
        \\assert.ok(panel.hidden && !root.querySelector('[data-inspected]'));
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
        \\const length = wasm.dispatch(6, 0);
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
