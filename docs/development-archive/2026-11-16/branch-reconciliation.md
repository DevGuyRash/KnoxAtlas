# KnoxAtlas committed branch reconciliation

Read-only audit. Main pinned at 6ec0f66e5417d520a8b6c9cb0bdda7286c1e0ac4. No branches, source, or worktrees modified.

## Exact cumulative squash equivalence

| Branch | Equivalent main commit |
|---|---|
| `codex/query-prefilter-prune-20261114` | `6ec0f66e5417d520a8b6c9cb0bdda7286c1e0ac4` |
| `departure-road-choice` | `b19b20a211aba71ea89ce2816905d157feb21401` |
| `explain-route-conflicts` | `bf78aa0e2d07dc9650fc16c0a9fe17f67cbe7e83` |
| `fix-road-bootstrap-job-key` | `d913b87dc51ba0cfb51d7533976f862e8bbe439b` |
| `fix/external-root-clone-scenarios-20261113` | `bb6e4f0fc445e1d182c0da191da557ba6cd90754` |
| `prd-completion` | `916dc8dec2c79e3a4204fc3af04a250e3579b01b` |
| `prd-keyboard-options` | `ba221cad95d45cad48b9cc522cc0e11728e8f1af` |
| `prd-qualification` | `800f105b67361123f49e4ba4b5101e54945603c1` |
| `prd-resource-qualification` | `72fe8fe0b715a6a12bd940a283f2e7e6cad97267` |
| `preserve-finished-trip-restore` | `d2e2a3111e71bb26e9360b7a779426020d2cf6c7` |
| `record-current-qualification` | `3f68d3255850dbe773233ae5493b0f4e5080a4d7` |

Method: stable patch-id of `git diff $(git merge-base main BRANCH) BRANCH` matched stable patch-id of individual first-parent main commit. This establishes cumulative patch equivalence, not ancestry. In addition, prd-completion tree and main ancestor 916dc8d tree are exactly `aec203c71ed943827eb481ed522452d3a0c9885f`. Reapplying these branches would regress current work.

## Snapshot branches needing reconciliation

Four single snapshot branches contain broad, older full-worktree snapshots based on 17ec29d: agent/native-route-association, agent/revisit-native-utility, agent/settings-consumer-complete, fix/native-character-lifecycle. Target tests exist in current main and have later changes:
- native-route-association.lua: main retains assertions, replaces obsolete definitions.records iteration with Catalog.sourceRecords reader.
- revisit_utility.lua: main updates fixtures for exact identity/continuity and current observation policy; original behavioral tests remain in evolved form.
- settings-consumers.lua: main uses inventoryObservation with derivedSettledSample and scoped runtime fixture setup/shutdown, replacing older visibleInventorySample calls.
- NativeLifecycleProbe.java: main adds ownership traversal and native road fixture diagnostics. native-lifecycle.py adds a 1 GiB bounded JVM heap.

These observations support superseded snapshots but do NOT prove every blob or semantic change has been incorporated. A blind ours merge would not be justified by this audit alone. Full blob lists are in /tmp/knox-branch-blob-reconcile.json. Exact blob identity against main and prd-completion history is only a positive test: nonmatching files may be superseded, not necessarily missing.

## Unique historical QA work

`qa-multiplayer-two-client` commit `8207be5c792432956495116fe4eec1c6fd2241c7` adds two files absent from main history:
- tests/live/fixtures/AtlasVerify/42/media/lua/client/SessionFacts.lua: read-only player identity/role/god-mode sampler, bounded 32-event history, writes AtlasVerify/session-facts.json.
- tests/live/multiplayer_evidence.py: assertion checker for a specific historical two-client evidence set (Bowl peer deposit/removal and session artifacts).

Preserve and document as historical/unfinished QA. Do not claim current gameplay qualification from these files or run the Lua sampler in a live session automatically. The Python checker expects archived evidence arguments and is not a normal standalone suite.

## Limits

No test suites run by this audit. No working-tree reconciliation performed here. Stable patch equivalence does not account for dirty/untracked worktrees; the separate inventory must govern preservation and cleanup. Controller overlay/launch and external-root partial branch histories remain for coordinator review.

## Follow-up classification evidence

- Remote `qa/external-verification-root-20261113` at `343f24a2ea65027ef8e6b5cc222040a331b32569` has exactly the same tree as main ancestor `bb6e4f0`. Local `ec14ab7` is an ancestor of that remote tip and of `f87f34f`. This entire chain is incorporated.
- Controller chain is `13b04af` → `0d64102` → `a9eb229` → `cdf8f19`. Main squash `8d21c35` explicitly enumerates these four commits plus subsequent process identity/launch fixes. The branch-specific files remain and have stronger tests in main. Reviewed vm_controller diff retains overlay identity and launch/stop ownership while adding stable consecutive identity reads, launch-pending transition handling, strict legacy arguments, and diagnostic failure output. Treat these older tips as superseded constituent work of PR16, not an independent runtime change.
- All four broad snapshot branches have **zero files absent from current main**. Their named public Lua module functions are retained except two intentional interface replacements: `Bridge:visibleInventorySample` became `Bridge:inventoryObservation` with a `derivedSettledSample` result and inspection events; `Workspace:chooseLocation` became `resolveLocations`/`prepareLocations`, retaining explicit candidate choice while preserving candidate identity and bounded selection batches. Corresponding current tests exercise those replacements.
- The snapshots are therefore best classified as older feature snapshots whose intended feature work is present and evolved, not clean new patches. However, this audit does not establish byte-for-byte equivalence of all their older content. Preserve original commit ancestry and recovery evidence; if any residual cannot be dispositioned explicitly, document it as unfinished review rather than claim perfect integration.

## Suggested single-dev consolidation

Start dev from current main, incorporate the current Workshop identity commit, retain main runtime rather than reapply older broad snapshots, and preserve all historical source ancestry. Include the uniquely absent QA files in a clearly labeled historical QA area or coherent non-runtime test location with an unfinished-work note. Keep a per-branch reconciliation map and all dirty/untracked recovery variants. Only authorize branch/worktree cleanup after recoverability and ownership checks and the coordinator's final tests. This audit alone does not authorize discarding any unresolved working-tree variant.
