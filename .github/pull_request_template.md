## Framework behavior

Describe the reusable capability and link its neutral request.

## Browser boundary

If JavaScript changed, explain which browser API it needs, which decisions
stay in Zig and how malformed commands or browser failures are handled.
Record new modules in `tools/browser_modules.zig`.

## Verification

List native tests and real-browser scenarios, including failure cases.
Explain material changes in combined JavaScript and Wasm size, memory or work.
