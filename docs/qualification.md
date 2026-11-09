# KnoxAtlas qualification status

KnoxAtlas has implemented client product modules and a playable native interface. The complete product remains unqualified for release. This record reflects gameplay through iteration 7 on 2026-11-09, with earlier results retained where useful. Current source changes for iteration 8 have fixture coverage but no staged gameplay pass in this record.

The user's [approved scope](approved-scope.md) allows normal multiplayer server activation and local Workshop snapshots. The original [PRD](../PRD.md) remains unchanged. Its absent-server activation experiment failed, and its general native HTTPS transport remained unavailable. The approved replacements do not change those original outcomes.

## Tested environment and evidence

Gameplay used Linux, Project Zomboid 42.21.0, native revision `4a0e9546ec`, Steam build ID `25485521`, and the game's Java 25.0.1 runtime. The installed game JAR SHA-256 was `e1a69eb743ede60b213a0fe7f8b83d4fcab773036d256cc4543a336f3b058a33`.

Multiplayer used an ordinary non-host account, a disposable loopback dedicated server with normal Atlas activation, and integrity checks enabled. Singleplayer used a separate disposable world without a server process. Both used isolated displays, separate caches, `-nosteam`, the stock runtime, and the native mods layout. These observations do not establish Steam-authenticated multiplayer or a fresh Workshop subscription.

The external `2026-11-09-native-runtime` evidence directory contains `ui-qa-4.json` through `ui-qa-7.json`, screenshots, observer captures, and retained segmented save proofs. The separate `solo-7` directory contains `ui-qa-solo7.json` and its captures. Iteration 7's archive SHA-256 was `67136a44ed819681978242fad84b9886dc175b1e4d54a33cf5503d3088439dfe`. Raw logs, world identities, private records, and personal paths remain outside Git.

## Completed gameplay observations

| Workflow | Observed result | Evidence and limit |
| --- | --- | --- |
| Native activation | Atlas opened through normal multiplayer server opt-in and singleplayer mod activation. | `ui-qa-7.json`, `ui-qa-solo7.json`. No server process or Java agent was used in the singleplayer lane. |
| Native map and Atlas underlay | Native streets, buildings, and the character marker rendered beneath Atlas. Native MapSymbols and Mapkey controls remained accessible with Atlas on and off. | `qa4-baseline.png`, `qa7-native-symbols.png`, `qa7-native-symbols-atlas-off.png`. Native note creation was disabled without a writing instrument. Full map-tool parity remains incomplete. |
| Search input and item results | Exact Hammer and Hamme strings returned useful item and recipe rows. The valid `kind=item AND TEXT("Hammer")` expression returned item-only rows. | `qa7-clear-native-hammer-partial.png`, `qa7-hamme-partial.png`, `qa7-typed-item-expression-settled.png`. These were partial-catalog results. No accepted response-time budget passed. |
| Selection, inspection, and Show on map | Two checkboxes selected two rows, and row inspection preserved selection. Show on map retained selection and the draft without starting navigation. | `qa4-selection-inspect.png`, `qa5-show-on-map.png`. Other selection paths remain unqualified. |
| Optional external snapshots | Toolkit-only loaded 151 records, Wiki-only loaded eight, and both loaded together. Later checks exercised Wiki disable, enable, blank-domain normalization, and labels-only selection. | `ui-qa-4.json`, `ui-qa-6.json`. Full source-policy combinations and every legacy setting migration remain unqualified. |
| Route library | Save, duplicate, Save as, load preview, and dirty-draft choices were exercised. Dirty Save and continue retained edited notes before preview and Apply. | `qa4-library-*`, `qa7-dirty-save-options.png`, `qa7-dirty-save-preview.png`, `qa7-after-save-continue-observer.json`. No active route execution was established. |
| Profile isolation | Switching through Settings produced an empty separate profile, then restored the original profile's library and memory. | `ui-qa-5.json`. The actual entered profile name is retained in the evidence. |
| Multiplayer own transfers | Native drag, Take All, and Grab actions produced four confirmed deltas across two cupboards. The observed counts changed with the actual actions, and the journals contained the corresponding additions and removals. | `ui-qa-7.json`, `qa7-after-take-observer.json`, `qa7-bathroom-pan-return-observer.json`. Inventory synchronization remained labeled stabilized. Identity remained composed, and origin remained unknown. |
| Multiplayer persistence | Actual native segmented memory generations contained confirmed own actions. Envelopes and all segments for generations 218 and 219 were retained and decoded. Reconnect restored existing routes, waypoint, preferences, and memory. | `qa7-persisted-own-transfers-generation-218/proof.json`, `qa7-persisted-own-transfers-generation-219/proof.json`, `qa7-reconnected-observer.json`. Reconnect restoration preceded the final transfers. It does not prove that those last two generations were reloaded in multiplayer. |
| Repeated empty inspection | Two explicit cupboard reselect and stabilization cycles kept the count at zero and confirmed actions at two. They created no prospective learning outcome. | `qa7-repeated-noop-observer.json`. This is a limited no-op inspection check. |
| Singleplayer inspection and transfers | Native Take All and Put in Container changed a cupboard from one Sugar Cubes item to zero and back to one. Two own-action journal deltas were recorded. | `ui-qa-solo7.json`, `sugar-returned-observer.json`. Local synchronization was verified, identity was composed, and origin was unknown. |
| Singleplayer Quit and Continue | A new application session restored the exact private waypoint label and coordinates, the saved Sugar Cubes baseline, and both transfer deltas. | `reloaded-initial-observer.json`, `restored-map-final.png` in `solo-7`. The display was 1920 by 1080. This does not establish the full resolution matrix. |
| Synchronized session rules | The ordinary multiplayer client observed threshold 7, interval 13 game hours, visit restriction 17 game hours, and construction and safehouse restrictions false. | `qa4-final-observer.json`. These five synchronized properties do not establish current container eligibility or natural refill. |

The bounded native extraction reached its 60,000-record cap in iteration 7. Its coverage reported 9,978 buildings, 5,092 item definitions, 969 craft recipes, and 241 vehicle definitions. Zones remained unavailable, and distributions and relations remained partial. Completion of a bounded job does not mean complete world coverage.

## Known failures in the last staged revision

| Workflow | Iteration 7 outcome | Current source and next check |
| --- | --- | --- |
| Private waypoint and memory search | A valid waypoint query returned zero despite its restored marker. Blank Memory mode returned zero despite retained observations. The admitted catalog had 7,863 entities under an exhausted 96 MiB metadata budget. | Current indexing prioritizes trusted private records and reserves index capacity. Field limits and compact postings have native fixtures. Recheck actual private results after full indexing. |
| Native export-copy and import | The read-only export field displayed JSON, but normal selection and copy attempts produced no clipboard text. Import paste stayed empty. Repeating identical export did not reopen the review. | Current UI adds **Copy JSON** through the native clipboard API and resets successful export presentation. All 23 UI dataflow fixtures passed in portable Lua and installed Kahlua. Copy, paste, import, and repeated export still need a live pass. |
| Paused singleplayer map | Catalog and search jobs stopped while the native full map paused the game. Unpausing resumed work. | Current bootstrap selects `OnTickEvenPaused` when available. The native event exists in the inspected build. A paused-map gameplay recheck remains pending. |
| Warm search and performance | No accepted warm latency or frame-time sample was obtained. Earlier useful-result timings included coarse observer sampling or partial extraction. | New scheduling and search fixtures do not establish the 150 ms target, frame-time budgets, or actual hardware performance. |
| Development raw catalog export | The test-only whole-partition JSON export exhausted the test session's Java heap and left the observed session unhealthy. No valid corpus completed. | The observer now writes bounded JSONL prefixes with declared record and relation counts. This replacement awaits a real capture. The failed observer is evidence of a test-fixture failure, not proof that production Atlas alone exhausts that heap. |

Iteration 5's memory size error and iteration 6's missing confirmed journal were reproduced failures. Iteration 7 demonstrated native segmented persistence and confirmed journals. The current larger private storage format retains format version 1 and has a native-engine 9 MiB, 145-segment round-trip fixture with simulated file I/O. It permits up to 64 MiB, 1,024 segments, and four million data nodes. Public cached payloads retain the separate 8 MiB and 128-segment limits. No live run has qualified every larger private payload.

## Native capability limits

The inspected 42.21 native path supplies no persistent container generation, verified initial multiplayer inventory-completion marker, or durable proof of natural fixture origin. Atlas retains composed identity, stabilized multiplayer samples, and unknown origin. Strict revisit learning cannot train from that ordinary native path. Algorithm fixtures establish the conditional math and abstention behavior, not a successful native refill forecast. See [native rules and observation limits](native-rules.md).

The native street reader acquired 1,098 street records with x and y geometry and unknown grade. The default graph produced no certified edges from that data. Strict validated map matching and travel-model training therefore remain unavailable for those streets. Explicit geometric inference remains labeled, and compatible verified geometry is a separate input. No actual route traversal, driving, towing, fuel, or maneuver pass is recorded.

Current source adds a bundled 42.21 base-game snapshot with 2,452 records and 40,592 possible-source relations across ten files totaling 20,576,699 bytes. Literal parsing, exact regeneration, pack ingestion, and room-class binding have fixture coverage. The snapshot has 598 declared unsupported facts, unknown server overrides and dynamic conditions, and unverified runtime applicability. Its installed-file loading, independent default activation, and actual location-query behavior still need staged gameplay. It is game-derived data and does not close the missing third independent external-source requirement. See [source access evidence](provider-access-ledger.md).

## Repeatable automated coverage

Run `python3 tools/verify.py` for a fresh archive and the portable suites. Add `--game` for installed-engine contracts. Each generated `report.json` records actual results, source identity, and archive hash. These commands do not launch gameplay. See [verification instructions](verification.md).

| Requirement scenarios | Automated coverage | Remaining gameplay evidence |
| --- | --- | --- |
| T01 installation and lifecycle | Native staging and process ownership safeguards. | Hosted multiplayer, Steam authentication, fresh subscription, second client, and full restart and update matrix. Singleplayer and dedicated opt-in have the limited passes above. Original absent-server MP failed. |
| T02 native map parity | UI dataflow and reversible overlay fixtures. | Complete symbols, notes, exploration, map tools, minimap, input, and display scaling. |
| T03 workspace and settings | UI dataflow, validation, scope, and persistence fixtures. | All controls, physical controller, scaling, focus, and accessibility. |
| T04 local extraction | Native acquisition, relation, and room-binding fixtures with explicit gaps. | Full active-map and load-order coverage, new snapshot integration, and supported-build matrix. |
| T05 providers and lineage | Validation, policy, provenance, relation, and literal-export fixtures. Two external source families and one game-derived snapshot. | Third independent permissioned external source and all real-source policy combinations. |
| T06 refresh and recovery | Refresh, validation, cancellation, and storage fixtures. | Package updates and offline recovery. Approved local snapshot refresh replaces general live HTTPS. |
| T07 query semantics | Query, relations, candidates, search indexing, and application fixtures. | Private-query failure recheck and complete universal catalog workflows. |
| T08 regex and localization | Bounded regex tests, independent byte-regex oracle, and native Unicode contracts. | Real localized names, input, adversarial interaction, and display. |
| T09 route UI | Application workflows and UI dataflow fixtures. | Complete ordered-stop editing, locks, dependencies, and itinerary controls. |
| T10 graph correctness | Independent small-graph routing cases and geometry fixtures. | Verified world connectivity, floors, restrictions, and actual route traversal. |
| T11 constraints and optimization | Objectives, directed obligations, conflicts, and optimization fixtures. | Live restrictions, risk, closures, and route-order scenarios. |
| T12 driving and maneuvers | Navigation and application workflow fixtures. | Actual driving, missed turns, timing, arrival, and replan. |
| T13 vehicle, ETA, and fuel | Travel tracking and context invalidation fixtures. | Actual vehicle identity, towing, fuel synchronization, units, and calibrated estimates. |
| T14 inspection truth | Memory and transfer contracts, plus limited live transfers. | Completion and cancellation, interference, all container kinds, and initial multiplayer synchronization gap. |
| T15 interference and identity | Contamination, quarantine, scope, and identity fixtures. | Other-player changes, resets, moved objects, and real ambiguous identities. Native persistent generation remains unavailable. |
| T16 rules and inference | Native rule adapter, direct-count semantics, conservative learning fixtures, and five live session properties. | Natural refill, custom rules, contaminated comparisons, and hidden current eligibility. |
| T17 uncertainty and calibration | Learning math, abstention, moments, and forecast fixtures. | Prospective held-out calibration. Strict native revisit training remains unavailable under current identity and origin limits. |
| T18 durability and privacy | Recovery, imports, scopes, retention, large private payloads, and profile fixtures. Limited live persistence above. | Latest MP generations after reconnect, crash, disk exhaustion, migration, subscription replacement, and redacted exports. |
| T19 scale and soak | Cooperative jobs, cancellation, deadline, allocation, and capacity contracts. | Accepted paired frame-tail, latency, memory, allocation, disk, and long-session budgets. |
| T20 packaging and exploration | Reproducible builder and archive contract. | Final tested archive hash, fresh subscription, release screenshots, cross-feature exploration, and owner publication authorization. |
| T21 scoped road edits | Directed and retained-suffix routing oracles, previews, cancellation, and stale-job fixtures. | Actual road selection, every scope, controller equivalents, and missed required sections while driving. |
| T22 library and resume | Serialization, preview, draft, settings, rebinding, and trip-state fixtures. Some library controls exercised live. | Clipboard round-trip recheck, trip resume, changed origins, reversed routes, updates, and incompatible worlds. |

These mappings name relevant coverage. They do not assert that every normative requirement in each scenario has passed. PRD.md and the approved scope remain the completion authority.

## Release blockers and open checks

The next staged revision must verify private search, clipboard round-trip, paused singleplayer jobs, the bundled base-game source, and its actual possible-location queries. Actual route navigation, vehicles, full native-map parity, supported environments, physical controller input, adversarial tests, soak tests, and accepted performance measurements remain open. A third independent external source remains blocked on suitable data and redistribution rights.

No full release verdict, cross-platform claim, every-mod-combination claim, Steam subscription pass, or Workshop publication follows from these results. Source changes after iteration 7 remain awaiting gameplay qualification.
