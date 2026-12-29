const std = @import("std");
const Harness = @import("../browser_harness.zig").Harness;

test "browser datetime: gaps, folds and milliseconds in Chicago" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/local-datetime.js");
    guard.alloc.free(try guard.session.call("Emulation.setTimezoneOverride", "{\"timezoneId\":\"America/Chicago\"}"));
    try guard.evalCheck(
        \\const { instantFromLocal, localDatetime, localTimeLabel } = await import('/local-datetime.js');
        \\assert.equal(instantFromLocal('2026-03-08T01:59:59.999'), '2026-03-08T07:59:59.999Z');
        \\assert.equal(instantFromLocal('2026-03-08T02:30'), 'invalid-local-time');
        \\assert.equal(instantFromLocal('2026-03-08T03:00:00.1'), '2026-03-08T08:00:00.100Z');
        \\assert.equal(localDatetime('2026-11-01T06:30:00Z'), '2026-11-01T01:30:00.000');
        \\assert.equal(localDatetime('2026-11-01T07:30:00Z'), '2026-11-01T01:30:00.000');
        \\assert.equal(instantFromLocal('2026-11-01T01:30'), '2026-11-01T06:30:00.000Z');
        \\assert.equal(localTimeLabel('2026-09-14T05:00:00Z'), '09/14, 12:00 AM');
        \\for (const fraction of ['123456', '123456789']) {
        \\  const instant = '2026-09-14T05:00:00.' + fraction + 'Z';
        \\  assert.equal(localDatetime(instant), '2026-09-14T00:00:00.123');
        \\  assert.equal(localTimeLabel(instant), '09/14, 12:00 AM');
        \\  assert.equal(instantFromLocal('2026-09-14T00:00:00.' + fraction), 'invalid-local-time');
        \\}
        \\assert.equal(localTimeLabel('2026-09-14T17:00:00Z', {format: 'instant-local-date'}), '09/14/2026, 12:00 PM');
        \\assert.equal(instantFromLocal(''), '');
        \\for (const bad of ['2026-04-31T01:30', '2026-02-29T00:00', '2026-01-01T09:24:52.1123', 'x'.repeat(2048)])
        \\  assert.equal(instantFromLocal(bad), 'invalid-local-time');
        \\for (const bad of ['2026-04-31T01:30Z', 'not a date', '', '🧭'.repeat(512)]) {
        \\  assert.equal(localDatetime(bad), '');
        \\  assert.equal(localTimeLabel(bad), bad);
        \\  assert.equal(localTimeLabel(bad, {format: 'instant-local-date'}), 'n/a');
        \\}
    );
}

test "browser datetime: retained field and label cross the year in a fractional-hour zone" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/dom.js");
    guard.alloc.free(try guard.session.call("Emulation.setTimezoneOverride", "{\"timezoneId\":\"Asia/Kathmandu\"}"));
    try guard.evalCheck(
        \\const { createDomHost } = await import('/dom.js');
        \\const { declaredInputValue } = await import('/local-datetime.js');
        \\const root = document.createElement('main'); document.body.append(root);
        \\const host = createDomHost({root});
        \\host.initialize('<input type="datetime-local" data-node-id="1" data-value-format="instant-local" data-initial-value="2025-12-31T18:15:00Z" data-input-prefix="start="><time data-node-id="2" data-text-format="instant-local-date">2025-12-31T18:15:00Z</time>');
        \\const [field, label] = root.children;
        \\assert.equal(field.value, '2026-01-01T00:00');
        \\assert.equal(label.textContent, '01/01/2026, 12:00 AM');
        \\assert.equal(declaredInputValue(field), 'start=2025-12-31T18:15:00.000Z');
        \\field.focus();
        \\host.applyPatchStream('V\t1\t"2026-01-01T08:01:55.123Z"\nT\t2\t"2026-01-01T08:01:55.123Z"\n');
        \\assert.ok(document.activeElement === field && label === root.lastElementChild);
        \\assert.equal(label.textContent, '01/01/2026, 01:46 PM');
        \\assert.equal(declaredInputValue(field), 'start=2026-01-01T08:01:55.123Z');
        \\host.dispose(); root.remove();
    );
}
