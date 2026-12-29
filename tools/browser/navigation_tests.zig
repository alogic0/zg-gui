const std = @import("std");
const Harness = @import("../browser_harness.zig").Harness;

test "browser navigation: retained routes, guarded history, scroll and disposal" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/navigation.js");
    try guard.evalCheck(@embedFile("navigation_checks.js"));
}

test "browser navigation: stale destination, malformed offsets and saved zero" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/navigation.js");
    try guard.evalCheck(
        \\const {createNavigation} = await import('/navigation.js');
        \\const root = document.body, frame = () => new Promise(requestAnimationFrame);
        \\root.style.height = 'calc(100vh + 1600px)';
        \\root.innerHTML = '<div id="row two" style="position:absolute;top:900px;height:1px"></div>';
        \\const mount = y => {
        \\  history.replaceState({zgNavigation:{step:2, y}}, '', '/navigation.js#row%20two');
        \\  const nav = createNavigation({root, onRoute() {}});
        \\  scrollTo(0, 250);
        \\  nav.settle();
        \\  return nav;
        \\};
        \\for (const changed of ['/navigation.js#other', '/new#row%20two']) {
        \\  const nav = mount(0);
        \\  history.replaceState(history.state, '', changed);
        \\  await frame();
        \\  assert.equal(scrollY, 250);
        \\  nav.dispose();
        \\}
        \\for (const invalid of ['640', null, -1, Infinity, NaN]) {
        \\  const nav = mount(invalid);
        \\  await frame();
        \\  assert.equal(scrollY, 900);
        \\  nav.dispose();
        \\}
        \\const nav = mount(0);
        \\await frame();
        \\assert.equal(scrollY, 0);
        \\nav.dispose();
    );
}

test "browser navigation: restore a saved offset after reloading and mounting again" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/navigation.js");
    try guard.evalCheck(
        \\const {createNavigation} = await import('/navigation.js');
        \\const root = document.body;
        \\root.style.height = 'calc(100vh + 1600px)';
        \\history.replaceState({label: 'saved'}, '', '/navigation.js#row');
        \\const nav = createNavigation({root, onRoute() {}});
        \\scrollTo(0, 640);
        \\assert.equal(nav.savePosition(), true);
        \\return true;
    );
    try guard.session.reload();
    try guard.session.waitForFunction("performance.getEntriesByType('navigation')[0]?.type === 'reload' && document.readyState === 'complete'", 5000);
    try guard.evalCheck(
        \\const {createNavigation} = await import('/navigation.js');
        \\const root = document.body;
        \\root.innerHTML = '<div id="row"></div>';
        \\const nav = createNavigation({root, onRoute() {}});
        \\assert.equal(nav.managed, true);
        \\assert.equal(history.state.label, 'saved');
        \\root.style.height = 'calc(100vh + 1600px)';
        \\assert.equal(scrollY, 0);
        \\nav.settle();
        \\await new Promise(resolve => requestAnimationFrame(resolve));
        \\assert.equal(scrollY, 640);
        \\nav.dispose();
        \\return true;
    );
}
