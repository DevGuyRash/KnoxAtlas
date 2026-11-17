# Residual review after consolidation

The register contains 90 historical file-variant review records, not 90 missing features. Follow-up review resolved twelve as superseded by evidence-backed current behavior, and integrated CONSOL-102 as `tests/domain/native_road_cache.lua` in commit `f4ba124fe8ac1fafd19b5f98ab26e38a5eb91c6a`. That mock-only regression and current private-storage tests passed on Lua 5.1. Its assertions already pass current production code; adding portable coverage does not demonstrate a previously missing runtime implementation. Current codec-boundary tests already cover much of the framing/escape behavior.

The remaining 77 entries stay open, including historical cache lifetime/learning retention variants and unfinished native/performance diagnostics. No missing intended production behavior has yet been established by this follow-up. In particular, old collapsed-loot-pane checks, modifier-only native-key conflict exemptions, old endpoint reconciliation and pre-preview import assertions must not replace current stronger boundaries. Per-record reasons and code/test evidence are in `open-tasks.json`.

## Historical CI search-index failure

[Verify run 43977711922](https://github.com/DevGuyRash/KnoxAtlas/actions/runs/43977711922) tested former `agent/native-route-association` snapshot `a2a29e4821515e2abb6474d076f8d0b4c8cf15b6`. Its `domain-search_index` check failed before artifact upload. An isolated replay of that exact preserved commit reproduced `tests/domain/search_index.lua:333`: expired-budget query work expected operation count 1 but observed 4.

Current main/dev retains the same operations 1 then 2 assertions for the expired shared frame budget. All 17 current search-index cases passed in a fresh targeted Lua 5.1 run, and the consolidated 74-check suite had passed the current check. The old failure is reproducible historical evidence, not a currently reproduced defect or a reason to reintroduce the older snapshot. This does not claim complete scheduling/performance qualification or identify a single causal fixing commit.

The same CI run separately failed to upload verification artifacts because GitHub artifact storage quota was exhausted. That upload problem did not cause the earlier assertion failure. The quota issue remains unresolved; no old artifacts were deleted and no billing changes were made. The new dev test addition triggers CI, whose complete outcome must be checked separately from the earlier 74-check local result.

## Next focused work

- Review whether rules-generation transitions retire forecasts/attempts while preserving the physical ledger without unintentionally extending retention (remaining learning variants).
- Port useful real-storage and actual-engine reader-renewal diagnostics only into isolated owned test storage, not a live user save.
- Keep phase CPU/wall/frame profiling and old fixed-cache generation as development investigations unless their explicit current contracts and acceptance criteria are met.

## Focused follow-up evidence

Two exact NativeRoadData variants were resolved by independent structural review and a pure-data check of scalar memo clearing, immutable decoding, metadata isolation and scoped ownership. Two learning variants were resolved by proving that a rules change preserves the original aggregate-expiry deadline and physical ledger rather than restarting retention. These are current implementations, not features added by replaying old files. Run the preserved review checks from repository root with Lua 5.1: `docs/development-archive/2026-11-16/review-checks/road-scalars.lua` and `rules-retention.lua`. They do not launch a game or access a save. Broader cache-lifetime variants remain open.

[CI for the added cache regression](https://github.com/DevGuyRash/KnoxAtlas/actions/runs/43986036425) completed successfully. This does not establish that the separate historical artifact-storage quota problem has been resolved.
