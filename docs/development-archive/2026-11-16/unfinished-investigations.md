# Never-committed variant triage

## Decision
Do not overlay any old runtime file onto the primary checkout. No missing production feature has been proved. Preserve every exact variant; keep the following investigations explicitly unfinished. This is a targeted semantic triage, not a complete behavioral equivalence proof.

## Historical recombinations
63 of 153 never-committed blobs contain only nonblank lines present in committed versions of the same path. They combine older changes but do not introduce new textual lines. Order/context can still matter. The remaining 90 have unseen lines, often obsolete signatures or old call sites, not necessarily missing behavior.

## Evidence of superseded runtime work
- App.lua `waypointArray(value,limit)` and `validatedSettings(app,values)` exist in primary with additional `pulse` arguments (lines 98/178), and current import staging uses those boundaries. Old route/import copies lose newer cooperative-job behavior.
- Selection batching in old UI.lua passes `selectionContextToken` alone. Primary UI.lua lines 1492–1535 additionally passes `selectionToken` and uses prepared IDs; primary App.lua validates context freshness at 2534+. Old copies must not replace this.
- Old `Bridge:visibleInventorySample` is absent by that name, but primary has `Bridge:inventoryObservation` (1278) and `_settledInventorySample` (1042). Name absence is not a missing feature.
- Old Workspace moveStop/showBlocks/editBlock are present in primary with extra context arguments at 566/2150/2161; chooseRoad adds onChoose. Old copies would remove context protection.
- `presentation` and `restorePresentation` appear missing in simple function-declaration comparison only because primary defines forward-declared functions by assignment (2901/2919). Do not resurrect duplicate local declarations.
- Old search calls use `maxPatternBytes`; primary App.lua 896 uses `regex={maxPattern=...}`, with `basicRows=true`. This is API evolution, not an obvious lost feature.

## Concrete useful assets absent at their paths
1. `tests/domain/native_road_cache.lua` (road-throughput): codec/storage regression fixture. Checks percent/newline round trips, malformed terminator rejection, future schema refusal, prevention of forged native ownership, passive public-graph persistence, and purge revocation. Worth porting as tests against current APIs, not copying old runtime modules.
2. `tests/native/native-road-storage.lua` (road-throughput): real native getFileReader/getFileWriter round-trip of packaged native-road columns, exact per-block comparison and passive-data assertion. Preserve as unfinished native storage verification. Needs isolated test storage and current fixture wiring before execution.
3. `tests/native/diagnosis/native-road-adoption.lua`, `road-lease-repro.lua`, `run-adoption.py`: actual-engine geometry-only to full-source lease transition and revocation diagnostics. Primary already has `tests/native/native-road-reader-renewal-contract.lua` with matching mock-level scenarios (old immutable views, permission revocation, changed native context). Useful extra actual-native evidence, not a missing runtime implementation. The actual-native fixture mutates a Nav zone name then restores it; don't run against a user's live game as a casual check.
4. `tests/phase-probe/*` and client `PhaseProbe.lua`: phase CPU/wall/frame instrumentation, source refresh and epoch experiments, reader smoke checks, and alternating pretty-vs-record-per-line JSON benchmarking. `compare-formats.py` alternates five runs per format and writes format-comparison.json. Preserve as unfinished performance investigation. Packs wrappers (`normalizedRecordWork`, `activePartitionWork`) and Scheduler changes add PhaseProbe hooks; these should NOT ship merely to consolidate.
5. `tools/build_native_roads.py`: historical generator for a fixed reviewed stock-road dataset. Pins engine JAR hash, graph digest, provenance and schema; splits columns into bounded Lua modules. Requires `media/knoxatlas/native-roads-v1.json`. Not a general production improvement; preserve with historical experiment unless current pipeline deliberately adopts it.

## Remaining review scope
Variants categorized older partial implementation/test are NOT certified semantically redundant. They need targeted assertion/behavior review if a missing feature is reported. The preserved exact files plus path/head/hash manifest are the evidence; branches/worktrees should only be cleaned after the coordinator records that status and verifies recoverability.

Detailed classification and excerpts: [semantic-triage.json](semantic-triage.json). Exact historical matching: [variant-history.json](variant-history.json).

## Internal controller-verification snapshots

Five internal snapshot refs were also inspected: three commits and two trees. The two trees are already the exact trees of main commits `bb6e4f0` and `6ec0f66`. Four historical controller test/tool file variants in `d9b2c1d` and `e804812` were not in the worktree archive; original Git ancestry is retained separately on dev. [internal-snapshot-review.json](internal-snapshot-review.json) lists exact commit/blob identities and coverage. Review their `tests/live/check_vm_overlay.py` and `tests/live/vm_controller.py` differences against current owned-process/overlay guards before porting any assertion. Do not roll back current process-identity protections. This additional verification-history review is unfinished.
