# Publish and exercise the framework examples

## Contract

A release of the project site needs to serve the examples tested on the
default branch, including the optional diagram module. Publish the static
web output with GitHub Pages using the native artifact and deployment
actions. Keep generated binaries out of source branches. A release must
identify its commit so a stale site cannot satisfy a post-deploy check.

Only a successful build of main may deploy. Keep repository write tokens
out of compilation and browser checks. Pull requests build and exercise
the examples locally. Deployment runs with the standard Pages environment
and the minimum Pages and OpenID Connect permissions.

## Acceptance and limits

- Run the native, architecture and real Chrome suites with diagrams enabled.
- Use a repeatable Zig command backed by zig-cdp against both a subpath on
  loopback and the deployed site. Check workspace identity, focus and
  persistence, basic controls, charts, diagram rendering and export,
  shared startup, source downloads and a narrow viewport.
- Fail on a mismatched revision, broken required assets or uncaught browser
  exceptions. Use a disposable profile and synthetic edits only.
- A live failure must be visible in Actions. Recovery is an explicit
  redeployment of a known good revision. Retain a tagged copy of the
  previous static site until the new workflow is proven.
