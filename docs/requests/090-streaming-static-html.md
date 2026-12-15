# Streaming static HTML

Native generators need to project a compiled template directly into an output
stream when the final size depends on model data. They should be able to use
a file writer or an allocating writer without guessing a document capacity.

Expose `gui.renderHtmlTo(out: *std.Io.Writer, template_module: anytype, model: anytype) !void`.
The caller owns the writer and its storage, supplies bindings for the duration
of the call, and handles flushing, closing and publication. The renderer writes
at the current position without allocating or copying a complete document.

Match `gui.renderHtml` byte for byte, including escaping, optional and boolean
attributes, form values, initial textarea newlines, and omission of hydration
node IDs. Keep existing projection checks. Return an error on invalid data or
a failed write and stop sending bytes after failure. An output prefix may have
been written, so callers requiring atomic publication must stage their output.

Verify generated templates with escaped inputs larger than a writer buffer,
fixed-capacity failure, invalid bindings and parity with bounded output.
Retain the existing bounded rendering, hydration and patch interfaces. This
capability adds no browser protocol, listener, patch work or routing behavior.

## Provider verification

On Zig 0.17.1, `zig test src/html.zig`, `zig build test-templates` and
`zig build test` passed. A generated template wrote a 128 KiB binding in
three places through a seven-byte discarding writer buffer. Escaping produced
1,966,080 bytes of binding text in addition to the markup. The stream adapter
uses a borrowed pointer and two status flags, with no heap allocation or
document buffer. Generated template scratch space and destination storage
remain separate. The tests also check prefix retention, output parity,
distinct validation and write errors, and successful reuse after a failure.

See [the public stream API](../templates.md#rendering-static-html-to-a-stream).
Consumer adoption and resource budgets are separate.
