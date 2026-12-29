const std = @import("std");
const Harness = @import("../browser_harness.zig").Harness;

test "browser responses: strict bounded text, cancellation and reader ownership" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/response-host.js");
    try guard.evalCheck(
        \\const {responseText} = await import('/response-host.js');
        \\async function rejects(response, limit, expected) {
        \\  try { await responseText(response, limit); }
        \\  catch (error) { assert.ok(error instanceof expected, String(error)); return error; }
        \\  throw new Error('Unexpected read success');
        \\}
        \\const bytes = (...values) => new Uint8Array(values);
        \\const split = new Response(new ReadableStream({
        \\  start(controller) {
        \\    controller.enqueue(bytes(65, 0xe2));
        \\    controller.enqueue(bytes(0x82, 0xac));
        \\    controller.close();
        \\  }
        \\}), {status: 409, headers: {'Content-Length': '1'}});
        \\assert.equal(await responseText(split, 4), 'A€');
        \\assert.equal(split.body.locked, false);
        \\await rejects(split, 4, TypeError);
        \\assert.equal(await responseText(new Response(null), 0), '');
        \\assert.equal(await responseText(new Response(''), 0), '');
        \\await rejects({}, 10, TypeError);
        \\const unread = new Response('a');
        \\for (const invalid of [-1, 0.5, NaN, Infinity, 2**53, '2', null])
        \\  await rejects(unread, invalid, RangeError);
        \\assert.equal(unread.bodyUsed, false);
        \\const owner = unread.body.getReader();
        \\await rejects(unread, 1, TypeError);
        \\assert.ok(unread.body.locked);
        \\owner.releaseLock();
        \\assert.equal(await responseText(unread, 1), 'a');
        \\for (const [chunk, errorType] of [[bytes(66, 67), RangeError], [bytes(0xff), TypeError], ['x', TypeError]]) {
        \\  let reason;
        \\  const response = new Response(new ReadableStream({
        \\    start(controller) { controller.enqueue(bytes(65)); controller.enqueue(chunk); },
        \\    cancel(error) { reason = error; return Promise.reject(new Error('cleanup failed')); }
        \\  }), {headers: {'Content-Length': '1'}});
        \\  const failure = await rejects(response, 2, errorType);
        \\  assert.equal(failure, reason);
        \\  assert.equal(response.body.locked, false);
        \\}
        \\const truncated = new Response(bytes(0xe2, 0x82));
        \\await rejects(truncated, 2, TypeError);
        \\assert.equal(truncated.body.locked, false);
        \\const aborted = new Response(new ReadableStream({
        \\  start(controller) { controller.error(new DOMException('cancelled', 'AbortError')); }
        \\}));
        \\assert.equal((await rejects(aborted, 5, DOMException)).name, 'AbortError');
        \\assert.equal(aborted.body.locked, false);
        \\return true;
    );
}

test "browser responses: Blob download hints, URL lifetime and cleanup on error" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/response-host.js");
    try guard.evalCheck(
        \\const {downloadBlob} = await import('/response-host.js');
        \\const blob = new Blob([new Uint8Array([0, 255, 42])]);
        \\const filename = 'Résumé 2026.bin';
        \\const create = URL.createObjectURL, revoke = URL.revokeObjectURL;
        \\const click = HTMLAnchorElement.prototype.click, schedule = window.setTimeout;
        \\const issued = [], revoked = [];
        \\let link, timer;
        \\function capture(event) { event.preventDefault(); link = event.target; }
        \\function expectFailure(args, expected) {
        \\  try { downloadBlob(...args); }
        \\  catch (error) { assert.ok(error instanceof expected); return; }
        \\  throw new Error('Unexpected download success');
        \\}
        \\document.addEventListener('click', capture, true);
        \\try {
        \\  URL.createObjectURL = value => { const url = create(value); issued.push(url); return url; };
        \\  URL.revokeObjectURL = url => { revoked.push(url); revoke(url); };
        \\  for (const delay of [-1, 0.25, NaN, Infinity, 2**31, '1'])
        \\    expectFailure([blob, filename, delay], RangeError);
        \\  for (const args of [[{}, filename, 0], [blob, '', 0], [blob, 7, 0]])
        \\    expectFailure(args, TypeError);
        \\  assert.equal(issued.length, 0);
        \\  window.setTimeout = (callback, ms) => { timer = {callback, ms}; };
        \\  downloadBlob(blob, filename, 123);
        \\  window.setTimeout = schedule;
        \\  assert.equal(link.download, filename);
        \\  assert.equal(link.href, issued[0]);
        \\  assert.equal(link.isConnected, false);
        \\  assert.equal(timer.ms, 123);
        \\  assert.equal(revoked.length, 0);
        \\  const bytes = new Uint8Array(await (await fetch(issued[0])).arrayBuffer());
        \\  assert.deepEqual([...bytes], [0, 255, 42]);
        \\  timer.callback();
        \\  assert.deepEqual(revoked, issued);
        \\  HTMLAnchorElement.prototype.click = function () { link = this; throw new Error('blocked'); };
        \\  expectFailure([blob, filename, 0], Error);
        \\  assert.equal(issued.length, 2);
        \\  assert.equal(link.isConnected, false);
        \\  assert.deepEqual(revoked, issued);
        \\} finally {
        \\  window.setTimeout = schedule;
        \\  URL.createObjectURL = create;
        \\  URL.revokeObjectURL = revoke;
        \\  HTMLAnchorElement.prototype.click = click;
        \\  document.removeEventListener('click', capture, true);
        \\  for (const url of issued) if (!revoked.includes(url)) revoke(url);
        \\}
        \\return true;
    );
}
