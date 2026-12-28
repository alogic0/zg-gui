# Framework architecture checks

## Contract

Contributors need the same architecture and browser checks locally and in CI.
Expose `zig build check-architecture` for source imports and the reviewed
browser module inventory. Keep tooling out of the public runtime. Require
`zig build test-all` on pull requests and pushes, including native tests and
a real browser that exercises valid and invalid commands.

## Ownership and failures

The framework owns its module boundaries, typed host protocols and reusable
browser integrations. Contributors explain which browser capability requires
each new JavaScript module. Reviewers assess whether edits keep decisions
in Zig. Consumers own their own module inventories and deployment decisions.

Fail checks on forbidden imports, dependency cycles across declared domains,
unreviewed or missing host modules, missing browser support and regressions.
Report sizes and benchmark timings for review without hard thresholds.

## Acceptance and limits

Exercise a clean tree and negative fixtures for imports, a cycle, a new
browser module and malformed host commands. Keep a reproducible local path
for rerunning failures. The checks cover the declared source tree and
browser asset locations. Semantic review and branch protection are separate
from this repository's executable checks.
