const std = @import("std");
const Harness = @import("../browser_harness.zig").Harness;

test "browser requests: native modality focus callback ownership and runtime events" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/browser-host.js");
    try guard.evalCheck(@embedFile("browser_requests_checks.js"));
}

test "browser requests: generated protocol is immutable and rejects mismatched Wasm before mounting" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/behavior.js");
    try guard.evalCheck(
        \\const { protocol, behavior } = await import('/behavior.js');
        \\assert.ok(behavior.api && Object.isFrozen(protocol));
        \\assert.ok(Object.values(protocol).every(value => Object.isFrozen(value)));
        \\assert.equal(Object.getPrototypeOf(protocol.fields), null);
        \\assert.equal(Object.getPrototypeOf(protocol.hydrationMode), null);
        \\assert.deepEqual(Object.keys(protocol.fields), protocol.requestKind);
        \\for (const keys of Object.values(protocol.fields)) assert.ok(Object.isFrozen(keys));
        \\assert.equal(behavior.api.fileOperation(999,0,0,0,1), -1);
        \\assert.equal(behavior.api.reconcile(999,0,0,0,0), -1);
        \\const original = WebAssembly.instantiate;
        \\try {
        \\  for (const replacement of [undefined, () => 1]) {
        \\    WebAssembly.instantiate = async () => ({ instance: { exports: { ...behavior.api, motion: replacement } } });
        \\    const loaded = await import('/behavior.js?bad=' + typeof replacement);
        \\    assert.match(loaded.behavior.error.message, /Invalid behavior export: motion/);
        \\    assert.equal(loaded.behavior.api, undefined);
        \\  }
        \\} finally { WebAssembly.instantiate = original; }
        \\return true;
    );
}
