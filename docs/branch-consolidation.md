# Branch consolidation status

This consolidation is in progress. No full-PRD or release qualification is claimed.

## Preserved development work

The `dev` branch starts from the current main runtime plus the existing private Workshop identity record. It retains the formerly local-only multiplayer QA tools from `qa-multiplayer-two-client`:

- `tests/live/fixtures/AtlasVerify/42/media/lua/client/SessionFacts.lua`
- `tests/live/multiplayer_evidence.py`

These are historical developer evidence tools, not new production runtime behavior. The checker expects one specific recorded journey, including a server-console god-mode safety fixture. It must not be used as current ordinary-play qualification. Its expected artifact schema, native APIs, and compatibility with the current live harness still need review before another live execution.

## Integration checks still in progress

- Reconcile all local and remote branch tips against squash-merged main history, preserving genuinely unique work without restoring obsolete source copies.
- Reconcile dirty and untracked content across existing worktrees. Exact-content preservation is complete in a separately checksummed local recovery set; semantic integration is not complete.
- Review historical native-source phase probes and other unfinished diagnostics separately from production code.
- Complete portable validation of the resulting branch and retain the exact evidence identity.
- Only then remove obsolete branches and worktrees. Backup availability alone does not establish semantic integration.

## Product work remains open

The authoritative detailed task status remains [PRD completion work](prd-completion-work.md) and [qualification](qualification.md). In particular, full-world memory/performance acceptance, complete controller and lifecycle coverage, source-policy matrices, and authenticated Workshop delivery/fresh subscription are not established by branch consolidation.
