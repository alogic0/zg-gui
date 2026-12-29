import { behavior } from './behavior.js';

const fileEvents = ['declarations', 'reconcile', 'select', 'loaded', 'invalid_encoding', 'failed', 'prepare', 'encoded'];
const fileCommands = ['reject', 'accept', 'ignore', 'cancel', 'read', 'decode', 'encode', 'download', 'too_large', 'invalid_utf8', 'read_failed'];

function decide(event, { owned = true, current = true, modified = false, missingSource = false,
  count = 0, bytes = 0, limit = 1 } = {}) {
  const flags = +owned | current << 1 | modified << 2 | missingSource << 3;
  const tag = behavior.api.fileOperation(fileEvents.indexOf(event), flags, count, bytes, limit);
  const command = fileCommands[tag];
  if (!command) throw new Error('Invalid file command');
  return command;
}

// File handles stay in this host. Zig decides which observations to accept.
export function createFileHost({root,onInput,onError = error => console.error(error)}) {
  if (behavior.error) throw behavior.error;
  const document = root.ownerDocument, window = document.defaultView;
  if (typeof onInput !== 'function') throw new TypeError('File host needs an input receiver');
  const controller = new window.AbortController(), urls = new Map();
  const encoder = new TextEncoder(), decoder = new TextDecoder('utf-8',{fatal:true});
  let reads = new Map(), saves = new Map(), disposed = false;
  const integer = (node,name) => {
    const raw = node.getAttribute(name);
    if (!/^[1-9][0-9]{0,9}$/.test(raw || '') || Number(raw) > 0xffffffff) throw new Error(`Invalid ${name}`);
    return Number(raw);
  };
  const limitOf = node => {
    const limit = integer(node,'data-text-limit');
    if (decide('declarations',{limit}) !== 'accept') throw new RangeError('Invalid file limit');
    return limit;
  };
  const permitted = node => !disposed && node.isConnected && root.contains(node) && !node.matches(':disabled') && !node.closest('[inert]');
  function deliver(kind,value) { try { onInput({kind,value}); } catch(error) { onError(error); } }
  function report(record, command) {
    if (command === 'ignore' || command === 'cancel') return;
    if (!['too_large','invalid_utf8','read_failed'].includes(command)) throw new Error('Unexpected file outcome');
    deliver(record.error, command);
  }
  function cancel(record) {
    const reader = record.reader;
    record.reader = null;
    reader?.abort();
  }

  function sync() {
    if (disposed) return;
    const inputs = root.querySelectorAll('[data-text-open-kind]');
    const buttons = root.querySelectorAll('[data-text-save]');
    if (decide('declarations',{count:inputs.length + buttons.length}) !== 'accept') throw new RangeError('Too many file controls');
    const nextReads = new Map(), nextSaves = new Map();
    for (const input of inputs) {
      if (!(input instanceof window.HTMLInputElement) || input.type !== 'file' || input.multiple || input.hasAttribute('data-input-kind')) throw new Error('Expected a single-file input');
      const declaration = {kind:integer(input,'data-text-open-kind'),error:integer(input,'data-text-error-kind'),revision:integer(input,'data-text-revision'),limit:limitOf(input)};
      const old = reads.get(input);
      const current = !!old && Object.keys(declaration).every(k => old[k] === declaration[k]);
      const keep = decide('reconcile',{owned:permitted(input),current}) === 'accept';
      nextReads.set(input,keep ? old : {...declaration,reader:null});
    }
    for (const button of buttons) {
      if (!(button instanceof window.HTMLButtonElement) || button.hasAttribute('data-event')) throw new Error('Expected a dedicated download button');
      const id = integer(button,'data-text-save');
      const targets = root.querySelectorAll(`[data-node-id="${id}"]`);
      const filename = button.getAttribute('data-text-filename');
      if (targets.length !== 1 || !(targets[0] instanceof window.HTMLTextAreaElement) || !targets[0].isConnected
        || !/^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$/.test(filename || '')) throw new Error('Invalid text download source or basename');
      nextSaves.set(button,{target:targets[0],id,filename,error:integer(button,'data-text-error-kind'),limit:limitOf(button)});
    }
    // Validate every declaration before releasing any live reader.
    for (const [input,record] of reads) if (nextReads.get(input) !== record) cancel(record);
    reads = nextReads; saves = nextSaves;
  }

  root.addEventListener('change',event => {
    const input = event.target, record = reads.get(input);
    if (!record) return;
    const files = input.files, file = files?.[0];
    const command = decide('select',{owned:permitted(input), count:files?.length ?? 0, bytes:file?.size, limit:record.limit});
    if (command === 'ignore') return;
    cancel(record);
    input.value = '';
    if (command !== 'read') return report(record,command);
    let reader;
    try { reader = new window.FileReader(); }
    catch { return report(record,decide('failed')); }
    record.reader = reader;
    function finish(event) {
      const current = reads.get(input) === record && record.reader === reader;
      const command = decide(event,{owned:permitted(input), current, bytes:reader.result?.byteLength ?? NaN, limit:record.limit});
      if (current) record.reader = null;
      if (command !== 'decode') return report(record,command);
      let value;
      try { value = decoder.decode(reader.result); }
      catch { return report(record,decide('invalid_encoding')); }
      deliver(record.kind,value);
    }
    reader.onload = () => finish('loaded');
    reader.onerror = () => finish('failed');
    reader.onabort = () => { if (record.reader === reader) record.reader = null; };
    try { reader.readAsArrayBuffer(file); } catch { finish('failed'); }
  },{signal:controller.signal});

  function release(url) {
    if (!urls.has(url)) return;
    window.clearTimeout(urls.get(url));
    urls.delete(url);
    window.URL.revokeObjectURL(url);
  }
  root.addEventListener('click',event => {
    const button = event.target.closest?.('[data-text-save]'), record = saves.get(button);
    if (!record) return;
    const {target,filename,limit} = record;
    const prepare = decide('prepare',{
      owned:permitted(button), modified:event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey || event.defaultPrevented,
      missingSource:!target.isConnected || !root.contains(target) || target.dataset.nodeId !== String(record.id),
      count:urls.size, bytes:target.value.length, limit,
    });
    if (prepare === 'ignore') return;
    event.preventDefault();
    if (prepare !== 'encode') return report(record,prepare);
    const bytes = encoder.encode(target.value);
    const command = decide('encoded',{count:urls.size,bytes:bytes.length,limit});
    if (command !== 'download') return report(record,command);
    let url, link;
    try {
      url = window.URL.createObjectURL(new window.Blob([bytes],{type:'text/plain;charset=utf-8'}));
      // Reserve the URL before click handlers can start another export or dispose.
      urls.set(url,null);
      urls.set(url,window.setTimeout(() => release(url),0));
      link = document.createElement('a');
      link.href = url; link.download = filename;
      document.body.append(link); link.click();
    } catch(error) {
      release(url);
      report(record,decide('failed',{owned:permitted(button),current:saves.get(button)===record}));
      onError(error);
    } finally { link?.remove(); }
  },{signal:controller.signal});

  function dispose() {
    if (disposed) return;
    disposed = true;
    controller.abort();
    for (const record of reads.values()) cancel(record);
    reads.clear(); saves.clear();
    for (const url of urls.keys()) release(url);
  }
  return Object.freeze({sync,dispose,stats:() => ({disposed,controls:reads.size+saves.size,readers:[...reads.values()].filter(r=>r.reader!==null).length,urls:urls.size,listeners:disposed?0:2})});
}
