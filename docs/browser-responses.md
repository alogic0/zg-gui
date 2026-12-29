# Reading response text and downloading Blobs

Enable `.features = .{ .responses = true }` on `addWebApp` or the `.app` of
`addStaticSite`. Import `gui/response-host.js` or `zg-gui/response-host`.
The module has no dependencies. It needs no mount or Wasm exports.
The default asset set and startup manifest stay unchanged.

```js
import { responseText, downloadBlob } from './gui/response-host.js';

async function readReply(response, command) {
  return responseText(response, command.limitBytes);
}

function saveFile(blob, command) {
  downloadBlob(blob, command.filename, command.revokeDelayMs);
}
```

## Reading a response

`responseText(response, limitBytes)` consumes an unread Fetch Response
from the current realm. Supply a nonnegative safe integer byte limit.
The promise resolves with the complete text, including for non-success
HTTP statuses. A null body returns an empty string.

The reader counts bytes delivered by the stream after HTTP decompression.
It ignores Content-Length, accepts split UTF-8 sequences, and removes a
leading UTF-8 BOM according to TextDecoder defaults. The limit bounds input
bytes. Allow memory for decoded text and browser buffering as well.

A bad limit or an oversized response rejects with RangeError. An invalid
response, a consumed or locked body, a non-byte chunk or malformed UTF-8
rejects with TypeError. Read failures propagate, including aborts from
the caller's Fetch signal. A failed read or decode requests cancellation
without waiting for the source. The helper releases its own reader lock
on every exit and leaves another reader's lock alone.

## Downloading a Blob

`downloadBlob(blob, filename, revokeDelayMs)` accepts a Blob from the
current window, a nonempty filename string and a delay from zero through
2,147,483,647 milliseconds inclusive. Invalid data or filename throws
TypeError. Invalid delays throw RangeError. Choose a safe filename in the
application. The browser can sanitize the supplied Unicode name.

Call synchronously during a user gesture when required by the browser.
The helper clicks a temporary download link, removes it and schedules URL
revocation. A failed click or timer setup revokes the URL immediately and
propagates the exception. Success means the click returned. The browser
determines whether the file is saved.

The application owns HTTP status checks, binary transfer limits and the
revocation delay. Passing `await response.blob()` buffers the whole body.
Only use that approach for responses whose size the application accepts.
