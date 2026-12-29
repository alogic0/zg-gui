# Bounded response text and Blob downloads

## Contract

Applications that fetch data need to decode streamed text under a byte
limit and hand binary data to the browser for download. Provide an optional
standalone module. Keep URL selection, request headers, status handling,
byte limits, filenames, retry decisions and error messages in the consumer.
Leave the startup manifest, default assets and Wasm interface unchanged.

- `responseText(response, limitBytes)` returns a promise for strict UTF-8 text.
  Count actual bytes, including across chunks. Reject invalid arguments,
  consumed streams, malformed chunks, incomplete text, failed reads and
  overflows. Cancel a pending source on failure and release the reader lock.
- `downloadBlob(blob, filename, revokeDelayMs)` synchronously asks the browser
  to download an existing Blob. Preserve the filename hint for the browser.
  Remove the temporary link on every path. Revoke the object URL on error
  or after the requested delay. A click cannot confirm that a file was saved.

## Acceptance and limits

Verify opt-in installation, default exclusion and manifest compatibility
from an independent Zig build. In a real browser, test split UTF-8, exact
limits, cancellation and cleanup on invalid or interrupted reads. Exercise
Unicode filenames, URL lifetimes, failed clicks and invalid parameters.
Use synthetic responses and cancel the browser's default download action.

The limit bounds decoded HTTP body bytes consumed as text. Applications
own memory and size limits for binary data before handing over a Blob.

## Delivery

The [response helpers](../browser-responses.md) install with
`.features.responses = true`. Run `zig build test-browser -Dbrowser-filter="browser responses"`
for the CDP checks. The optional asset measures 1,872 bytes raw and 803
bytes with the repository's Zig gzip level 6 measurement. This feature
adds no Wasm code, retained view state or projection work. Transient memory
depends on the stream chunks, decoded text and caller-supplied Blob.
