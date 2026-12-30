# 108. Link candidates for browser navigation

An application sharing one document across routes needs to distinguish
normal link clicks from browser gestures before it considers routing.
Observe an HTML anchor and the click without changing the event, focus,
history or DOM. The application still owns route admission and cancellation.

Expose `gui.browser.Navigation.linkCandidate` with typed, bounded facts
and `linkCandidate(event)` in the existing navigation adapter. Return the
anchor and a resolved URL only for an uncancelled, cancellable primary click
without modifiers, target or download, on a same-origin HTTP(S) destination
without credentials. Keep same-document fragments native. Malformed URLs,
invalid flags and non-anchor events yield no candidate. No URL or DOM
reference crosses into Wasm or survives a call in the framework.

Test individual exclusions and invalid flags in Zig. Exercise nested click
targets, relative URLs, query changes, fragments, modifiers, targets,
downloads, malformed references and cancellation in Chrome. Retain existing
navigation behavior for callers that do not opt in. Regenerate the shared
browser assets together, verify architecture and run the complete test suite.

## Verification

With Zig 0.17.1 the five native navigation tests, focused navigation CDP
suite, `zig build check-architecture` and `zig build test-all` passed.
The [navigation API](../browser-navigation.md) adds no listeners and
retains no DOM state. The nested click checks preserve focus, selection,
the mounted header and history.

The three affected files (`navigation.js`, `behavior.js`, `behavior.wasm`)
grew from 26,674 to 28,167 bytes in total. Their combined gzip level 6
estimate increased from 11,062 to 11,572 bytes. Link checks pass one integer
to Wasm, allocate no memory, and emit no patches.
