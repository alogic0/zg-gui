import { behavior } from './behavior.js';

const encoder = new TextEncoder();
const decoder = new TextDecoder('utf-8', { fatal: true });
const modes = { field: 0, instant: 1, label: 2, datedLabel: 3 };

// Date supplies the browser's local fields for this particular instant.
// Zig checks the original input against the observations before formatting.
function project(mode, value) {
  if (behavior.error) throw behavior.error;
  const { api, text } = behavior;
  const raw = String(value || '');
  const { read, written } = encoder.encodeInto(raw, text);
  const date = new Date(read === raw.length ? raw : NaN);
  const size = api.dateTime(mode, written, date.getFullYear(), date.getMonth() + 1,
    date.getDate(), date.getHours(), date.getMinutes(), date.getSeconds(),
    date.getMilliseconds(), date.getTimezoneOffset());
  if (!Number.isInteger(size) || size < -1 || size > text.length) throw new Error('Invalid date result');
  return size === -1 ? value : decoder.decode(text.subarray(0, size));
}

export function localDatetime(value) {
  return project(modes.field, value);
}
export function instantFromLocal(value) {
  return project(modes.instant, value);
}
export function localTimeLabel(value, { format = 'instant-local' } = {}) {
  if (format === 'instant-local') return project(modes.label, value);
  if (format === 'instant-local-date') return project(modes.datedLabel, value);
  return value;
}
export function declaredInputValue(input) {
  if (input.tagName === 'SELECT' && input.multiple) {
    return Array.from(input.selectedOptions, o => o.value).join('\x1f');
  }
  const value = input.dataset.valueFormat === 'checked' ? String(input.checked) : String(input.value || '');
  return (input.dataset.inputPrefix || '') + (input.dataset.valueFormat === 'instant-local' ? instantFromLocal(value) : value);
}
export function applyInitialTimeFormats(scope) {
  const nodes = selector => [...(scope.matches?.(selector) ? [scope] : []), ...scope.querySelectorAll(selector)];
  for (const input of nodes('[data-value-format="instant-local"]')) input.value = localDatetime(input.dataset.initialValue);
  for (const node of nodes('[data-text-format]')) node.textContent = localTimeLabel(node.textContent, { format: node.dataset.textFormat });
}
