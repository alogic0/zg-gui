// The caller owns the HTTP request, response status and byte budget.
export async function responseText(response, limitBytes) {
  if (!(response instanceof Response) || response.bodyUsed)
    throw new TypeError('Expected an unread Response');
  if (!Number.isSafeInteger(limitBytes) || limitBytes < 0)
    throw new RangeError('Invalid response byte limit');
  if (response.body === null) return '';

  const decoder = new TextDecoder('utf-8', {fatal: true});
  const reader = response.body.getReader();
  let text = '', remaining = limitBytes;
  try {
    while (true) {
      const {done, value} = await reader.read();
      if (done) return text + decoder.decode();
      if (!(value instanceof Uint8Array)) throw new TypeError('Expected a byte chunk');
      if (value.byteLength > remaining) throw new RangeError('Response byte limit exceeded');
      remaining -= value.byteLength;
      text += decoder.decode(value, {stream: true});
    }
  } catch (error) {
    // Cleanup must preserve the read failure even if the source rejects cancel.
    reader.cancel(error).catch(() => {});
    throw error;
  } finally {
    reader.releaseLock();
  }
}

export function downloadBlob(blob, filename, revokeDelayMs) {
  if (!(blob instanceof Blob) || typeof filename !== 'string' || !filename.length)
    throw new TypeError('Expected a Blob and a filename');
  if (!Number.isInteger(revokeDelayMs) || revokeDelayMs < 0 || revokeDelayMs > 0x7fffffff)
    throw new RangeError('Invalid object URL lifetime');

  const link = document.createElement('a');
  const url = URL.createObjectURL(blob);
  try {
    link.href = url;
    link.download = filename;
    document.body.append(link);
    link.click();
    setTimeout(() => URL.revokeObjectURL(url), revokeDelayMs);
  } catch (error) {
    URL.revokeObjectURL(url);
    throw error;
  } finally {
    link.remove();
  }
}
