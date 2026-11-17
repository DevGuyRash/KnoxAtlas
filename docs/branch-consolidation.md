# Branch consolidation

Branch consolidation and original-worktree cleanup completed on 2026-11-17 UTC (November 16 locally). Only `main` and `dev` remain locally and on origin. The primary checkout remains on `main`.

## What was consolidated

`main` includes the existing private Workshop identity record (PR 22). `dev` retains every original branch tip and worktree commit, including previously local-only and detached work. Exact squash equivalence and later API evolution were reviewed before retaining current source instead of replaying obsolete snapshots. Production `Contents` is byte-identical between `main` and `dev`.

`dev` also preserves two historical multiplayer QA files, a reviewed test-only fix for an exec-transition sampling race, and the [development archive](development-archive/2026-11-16/README.md). The archive contains exact file variants, immutable original ref/worktree provenance, detailed reconciliation evidence and actionable unfinished work.

All 53 original secondary worktree locations were cleared after independent recovery verification. Complete archives and original Git metadata remain in local recovery storage. Read-only evidence packets were preserved by atomic moves, without changing permissions; those recovery copies are inert, not registered working checkouts.

## Verification

The baseline and final consolidated portable suites each passed all 74 checks. Final verification used source `1e8dff1d7a0ee952fda7d24dee1faf0cda907b57`, with source stability, 155 application-workflow cases, 152 UI-dataflow cases, and 123,120 independent regex comparisons. The overlay guard suite passed 38 tests after a test-only bounded-wait repair. The failed earlier run is retained, not described as passing. A later preserved cache regression was added without production changes; its targeted checks passed. Follow-up CI and remaining qualifications are recorded in the [residual review](development-archive/2026-11-16/residual-review.md).

Independent review verified all 479 archived path/content entries (478 unique blobs), and all 22,457 entries in 53 full worktree recovery archives, including ignored files. All original ref objects remain reachable from `dev`; ancestry preservation does not itself prove semantic equivalence.

## Work still open

The [90-record review/port register](development-archive/2026-11-16/open-tasks.json) tracks historical file variants with exact hashes, origins, actual code excerpts and acceptance criteria. Follow-up review has marked twelve superseded with evidence and integrated one regression test; 77 remain open. These are variant reviews, not 90 missing features. Useful regression-test ports, native diagnostics, phase-probe experiments and partial older implementations are not silently discarded or claimed implemented. Additional historical controller-snapshot review is documented in [unfinished investigations](development-archive/2026-11-16/unfinished-investigations.md).

The retained multiplayer evidence checker describes one historical journey, including a server-console god-mode safety fixture. Its artifact schema, native APIs and current harness integration must be reviewed before another live execution; it is not current ordinary-play qualification.

The authoritative product status remains [PRD completion work](prd-completion-work.md) and [qualification](qualification.md). Full-world memory/performance acceptance, complete controller and lifecycle coverage, source-policy matrices, and authenticated Workshop delivery/fresh subscription remain open. No new live-game or full-release qualification is claimed by this consolidation.
