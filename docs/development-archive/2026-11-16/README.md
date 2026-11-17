# Preserved development variants

These exact files consolidate historical uncommitted work, not production changes. The gzip tar contains content-addressed blobs; `manifest.json` records original paths, worktree/head provenance and hashes. Every blob was SHA-256 verified after writing. Extract into a separate scratch directory, then select the manifest entry for the desired original path. Do not overlay the archive onto current runtime.

[Unfinished investigations](unfinished-investigations.md) identifies useful test ports, diagnostic experiments and unresolved partial implementations. Those tasks remain open. [Branch reconciliation](branch-reconciliation.md) distinguishes exact squash equivalents from older evolved snapshots.

This archive is intentionally outside Contents, tools and tests so it is neither shipped nor executed. It is a recovery and review source, not evidence of feature completeness or current gameplay qualification.

## Actionable review queue

[open-tasks.json](open-tasks.json) tracks every unresolved novel implementation/test variant and diagnostic by exact hash, source path, evidence, and acceptance criteria. [semantic-triage.json](semantic-triage.json) and [variant-history.json](variant-history.json) retain detailed classifications. [original-refs.txt](original-refs.txt) and [original-worktrees.txt](original-worktrees.txt) resolve original provenance even after branch removal. Each record's status is authoritative: follow-up review has resolved some variants as superseded and integrated a regression test; unresolved records remain open, not completed implementations. See [residual review](residual-review.md).
