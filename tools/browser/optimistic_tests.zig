//! Optimistic snapshots must preserve the surrounding live document.
const std = @import("std");
const Harness = @import("../browser_harness.zig").Harness;

test "browser optimistic: restore only owned fields, preserving a focused draft and descendants" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/dom.js");
    try guard.evalCheck(
        \\const { createDomHost } = await import('/dom.js');
        \\const root = document.createElement('main'); document.body.append(root);
        \\const dom = createDomHost({root});
        \\dom.initialize('<section data-node-id="1" title="Ready"><input data-node-id="2" value="Seed"><span>Label</span></section><button data-node-id="3">Save</button>');
        \\const owner = root.firstElementChild, field = owner.firstElementChild, label = owner.lastElementChild, save = root.lastElementChild;
        \\field.focus(); field.value = 'unsaved'; field.setSelectionRange(1, 5);
        \\dom.applyOptimistic(owner, {actionId:1, updates:{className:'busy'}});
        \\dom.applyOptimistic(save, {actionId:2, updates:{textContent:'Saving', attributes:{'aria-busy':'true'}}});
        \\dom.applyPatchStream('A\t1\ttitle\tEdited\n');
        \\assert.equal(dom.rollbackOptimistic(1), true);
        \\assert.equal(dom.rollbackOptimistic(1), false);
        \\assert.equal(owner.getAttribute('class'), null);
        \\assert.equal(owner.title, 'Edited');
        \\assert.equal(owner.dataset.optimisticState, 'reverted');
        \\assert.equal(owner.firstElementChild, field);
        \\assert.equal(owner.lastElementChild, label);
        \\assert.equal(document.activeElement, field);
        \\assert.deepEqual([field.value, field.selectionStart, field.selectionEnd], ['unsaved', 1, 5]);
        \\assert.equal(save.dataset.optimisticState, 'pending');
        \\assert.equal(dom.confirmOptimistic(2), true);
        \\assert.equal(dom.rollbackOptimistic(2), false);
        \\assert.equal(save.textContent, 'Saving');
        \\assert.equal(save.dataset.optimisticState, 'confirmed');
        \\dom.applyOptimistic(owner, {actionId:'edit', updates:{attributes:{title:null, 'data-active':'true'}}});
        \\assert.equal(owner.getAttribute('title'), null);
        \\assert.equal(owner.dataset.active, 'true');
        \\assert.ok(dom.rollbackOptimistic('edit'));
        \\assert.equal(owner.title, 'Edited');
        \\assert.ok(!owner.hasAttribute('data-active'));
        \\assert.equal(field, document.activeElement);
        \\dom.dispose(); root.remove();
    );
}

test "browser optimistic: reject overlapping targets and malformed updates before any writes" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/dom.js");
    try guard.evalCheck(
        \\const { createDomHost } = await import('/dom.js');
        \\const root = document.createElement('main'); document.body.append(root);
        \\const dom = createDomHost({root});
        \\dom.initialize('<article><div><span>Ready</span></div></article><button>Save</button>');
        \\const parent = root.firstElementChild, owner = parent.firstElementChild, child = owner.firstElementChild, peer = root.lastElementChild;
        \\const reject = (target, actionId, updates = {className:'wrong'}) => {
        \\  const before = root.innerHTML;
        \\  let threw = false;
        \\  try { dom.applyOptimistic(target, {actionId, updates}); } catch { threw = true; }
        \\  assert.ok(threw, 'invalid optimistic operation accepted');
        \\  assert.equal(root.innerHTML, before);
        \\};
        \\reject(owner, 'overwrite', {textContent:'destroys child'});
        \\reject(document.body, 'outside');
        \\for (const id of [0, -1, 1.5, '', null, {}]) reject(peer, id);
        \\for (const [name, value] of [['onclick','x'], ['style','display:none'], ['data-node-id','2'], ['data-event','2'],
        \\                            ['data-optimistic-state','confirmed'], ['title',false], ['class','value']]) {
        \\  reject(peer, 'wrong', {textContent:'partial', attributes:{'aria-busy':'true', [name]:value}});
        \\}
        \\dom.applyOptimistic(owner, {actionId:'first', updates:{className:'pending'}});
        \\reject(peer, 'first');
        \\for (const target of [parent, owner, child]) reject(target, 'second');
        \\assert.ok(dom.confirmOptimistic('first'));
        \\assert.equal(owner.className, 'pending');
        \\assert.equal(owner.firstElementChild, child);
        \\assert.equal(dom.confirmOptimistic('second'), false);
        \\dom.dispose(); root.remove();
    );
}

test "browser optimistic: stale results never overwrite newer edits or remounted nodes" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/dom.js");
    try guard.evalCheck(
        \\const { createDomHost } = await import('/dom.js');
        \\const root = document.createElement('main'); document.body.append(root);
        \\const dom = createDomHost({root});
        \\const html = '<button data-node-id="1">Ready</button>';
        \\const begin = id => dom.applyOptimistic(root.firstElementChild, {actionId:id, updates:{textContent:'Working'}});
        \\dom.initialize(html);
        \\const old = root.firstElementChild;
        \\begin('patch');
        \\dom.applyPatchStream('T\t1\t"Saved"\n');
        \\assert.equal(dom.rollbackOptimistic('patch'), false);
        \\assert.equal(old.textContent, 'Saved');
        \\begin('edit');
        \\old.textContent = 'New';
        \\assert.equal(dom.confirmOptimistic('edit'), false);
        \\assert.equal(old.textContent, 'New');
        \\begin('detached');
        \\old.remove();
        \\assert.equal(dom.rollbackOptimistic('detached'), false);
        \\assert.equal(old.textContent, 'Working');
        \\root.append(old);
        \\begin('replaced');
        \\dom.initialize(html);
        \\assert.equal(dom.confirmOptimistic('replaced'), false);
        \\assert.ok(old !== root.firstElementChild);
        \\assert.equal(root.firstElementChild.textContent, 'Ready');
        \\begin('disposed');
        \\dom.dispose();
        \\assert.equal(dom.rollbackOptimistic('disposed'), false);
        \\root.remove();
    );
}
