const {createInteractions}=await import('/interaction-host.js');
const root=document.createElement('section');
root.innerHTML=`
  <header><button id="trigger">Start</button></header><h1 tabindex="-1">Example</h1>
  <dialog data-open="false" id="outer"><input><button>Next</button></dialog>
  <dialog data-open="false" id="inner"><button>Continue</button></dialog>
  <details data-disclosure><summary>Choices</summary><button data-item>One</button></details>
  <details data-disclosure data-drawer="panel"><summary>Browse</summary></details>
  <dialog id="panel"><button data-close-drawer>Dismiss</button><a href="#test">Link</a></dialog>
  <div class="zone"><input type="file"><span>Drop</span></div>`;
document.body.replaceChildren(root);
const q = s => root.querySelector(s), style = document.documentElement.style;
const header=q('header'), trigger=q('#trigger'), outer=q('#outer'), inner=q('#inner');
const dismissed=[];
const host=createInteractions({root,closeOnAction:'[data-item]',dropzone:'.zone',
  initialFocus:d=>d.querySelector('input,button'),fallbackFocus:()=>q('h1'),
  onDismiss:d=>dismissed.push(d.id)});
const cancel = d=>d.dispatchEvent(new Event('cancel',{cancelable:true}));
const key = (node, extra={}) => node.dispatchEvent(new KeyboardEvent('keydown',
  {key:'Escape',bubbles:true,cancelable:true,...extra}));
style.overflow='auto';
style.scrollbarGutter='auto';
trigger.focus();
outer.dataset.open='true';
host.sync();
assert.ok(outer.matches(':modal'));
assert.equal(document.activeElement,outer.querySelector('input'));
outer.querySelector('button').focus();
host.sync();
assert.equal(document.activeElement,outer.querySelector('button'));
inner.dataset.open='true';
host.sync();
assert.ok(inner.matches(':modal'));
cancel(outer);
await Promise.resolve();
assert.deepEqual(dismissed,[]);
outer.dispatchEvent(new CustomEvent('dialog-close',{bubbles:true}));
await Promise.resolve();
assert.deepEqual(dismissed,['inner']);
assert.ok(inner.open);
cancel(inner);
inner.dataset.open='false';
host.sync();
await Promise.resolve();
assert.deepEqual(dismissed,['inner']);
assert.equal(document.activeElement,outer.querySelector('button'));
assert.equal(style.overflow,'hidden');
// Replacing the opener during an inner prompt must keep focus in the editor.
inner.dataset.open='true';
host.sync();
outer.querySelector('button').remove();
inner.dataset.open='false';
host.sync();
assert.equal(document.activeElement,outer.querySelector('input'));
assert.equal(style.overflow,'hidden');
outer.dataset.open='false';
host.sync();
assert.equal(document.activeElement,trigger);
assert.equal(style.overflow,'auto');
assert.equal(style.scrollbarGutter,'auto');
assert.equal(q('header'),header);

const menu=q('details'), summary=menu.querySelector('summary');
summary.setAttribute('aria-disabled','true');
summary.click();
assert.ok(!menu.open);
summary.removeAttribute('aria-disabled');
summary.click();
key(summary,{isComposing:true});
assert.ok(menu.open);
assert.equal(key(summary),false);
assert.ok(!menu.open);
assert.equal(document.activeElement,summary);
summary.click();
q('[data-item]').click();
assert.ok(!menu.open);
summary.click();
trigger.click();
assert.ok(!menu.open);
const drawer=q('[data-drawer]'), panel=q('#panel'), toggle=drawer.querySelector('summary');
const openDrawer=async()=>{
  const toggled=new Promise(resolve=>drawer.addEventListener('toggle',resolve,{once:true}));
  toggle.click();
  await toggled;
  assert.ok(panel.matches(':modal'));
  assert.equal(document.activeElement,q('[data-close-drawer]'));
};
await openDrawer();
inner.dataset.open='true';
host.sync();
inner.querySelector('button').addEventListener('click',()=>{
  inner.dataset.open='false';
  host.sync();
},{once:true});
inner.querySelector('button').click();
assert.ok(drawer.open && panel.open);
assert.equal(document.activeElement,q('[data-close-drawer]'));
assert.equal(style.overflow,'hidden');
q('[data-close-drawer]').click();
assert.ok(!drawer.open&&!panel.open);
assert.equal(document.activeElement,toggle);
await openDrawer();
cancel(panel);
await Promise.resolve();
assert.ok(!panel.open&&!drawer.open);
await openDrawer();
panel.dispatchEvent(new MouseEvent('click',{bubbles:true,clientX:-1,clientY:-1}));
assert.ok(!panel.open&&!drawer.open);
await openDrawer();
q('#panel a').addEventListener('click',e=>e.preventDefault());
q('#panel a').click();
assert.ok(!panel.open&&!drawer.open);

const zone=q('.zone'), picker=q('input[type=file]'), file=new File(['a'],'one.txt');
const drops=[], clicks=[];
picker.addEventListener('change',()=>drops.push(picker.files[0].name));
picker.addEventListener('click',event=>{event.preventDefault();clicks.push(true);});
const drag=(type,files=[],relatedTarget=null)=>{
  const transfer=new DataTransfer();
  for(const file of files) transfer.items.add(file);
  return zone.dispatchEvent(new DragEvent(type,{bubbles:true,cancelable:true,dataTransfer:transfer,relatedTarget}));
};
host.pick(picker);
assert.equal(clicks.length,1);
assert.equal(drag('dragenter'),false);
drag('dragleave',[],q('span'));
assert.equal(zone.dataset.dragging,'true');
drag('drop',[file]);
assert.deepEqual(drops,['one.txt']);
assert.equal(zone.dataset.dragging,'false');
host.restore(picker,null);
assert.equal(picker.files.length,0);
host.restore(picker,file);
drag('drop',[file,file]);
picker.disabled=true;
drag('drop',[file]);
host.pick(picker);
host.restore(picker,null);
assert.equal(clicks.length,1);
assert.equal(picker.files[0].name,'one.txt');
assert.equal(drops.length,1);
picker.disabled=false;
zone.inert=true;
drag('drop',[file]);
assert.equal(drops.length,1);
zone.inert=false;
outer.dataset.open='true';
host.sync();
outer.remove();
host.sync();
assert.equal(style.overflow,'auto');
inner.dataset.open='true';
host.sync();
drag('dragover');
host.dispose();
host.dispose();
assert.equal(style.overflow,'auto');
assert.equal(zone.dataset.dragging,'false');
assert.ok(!inner.open);
assert.equal(drag('drop',[file]),true);
assert.equal(drops.length,1);
host.pick(picker);
assert.equal(clicks.length,1);
summary.click();
key(summary);
assert.ok(menu.open);
