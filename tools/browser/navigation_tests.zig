const std = @import("std");
const Harness = @import("../browser_harness.zig").Harness;

test "browser navigation: retained routes, guarded history, scroll and disposal" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/navigation.js");
    try guard.evalCheck(@embedFile("navigation_checks.js"));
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
