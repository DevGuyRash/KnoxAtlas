# KnoxAtlas implementation and qualification plan

The user asked, "In ~/repos create KnoxAtlas new repo and then start and create this entire mod in its entirety testing as you go in game please. Build the ENTIRE thing." The user also asked, "Use poteto agents please" and "This should not be coupled with LuaBuddy. Make it stand alone and fully able to work from just downloading via steam workshop (no custom setup needed)". The original specification remains unchanged in [PRD.md](../PRD.md).

The later [approved scope](approved-scope.md) allows normal multiplayer server activation, Workshop snapshot packs, and GPT frontend work for this build. The latest instruction includes, "Servers can opt in as needed but it should be built client only". All production executable code remains client Lua. Normal server activation uses metadata, and the mod has no LuaBuddy dependency or integration. Future injection is outside this mod. The original absent-server activation failure and unavailable live HTTPS remain recorded.

## Delivery condition

The complete product requires a tested Workshop-layout artifact, passing evidence for every applicable normative requirement, supported-build gameplay runs, source rights, private-data durability, and accepted performance results. [Qualification status](qualification.md) records the present gaps. Implemented modules and fixture passes do not establish that condition.

## Implemented units

The repository contains the central application owner, native bridge, local catalog and relation acquisition, query and regex engines, validated snapshot loading, room-class binding, route calculations and previews, navigation, memory, conservative learning, travel tracking, native rule normalization, private storage, settings, native UI, and map overlays. The release builder excludes developer fixtures and checks client-only placement. The portable verifier provides one repeatable command for the archive and domain checks.

Gameplay through iteration 7 exercised ordinary dedicated-server activation and singleplayer without a server. It demonstrated four confirmed multiplayer own transfers and retained segmented journals, reconnect restoration, profile switching, several library controls, and limited optional-source combinations. Singleplayer demonstrated real transfers and memory and waypoint restoration through normal Quit and Continue. The same staged revision retained private-query, clipboard round-trip, and paused-map failures. [Qualification status](qualification.md) records the scope and evidence.

Current source adds compact search admission with private-record priority, larger private storage, bounded JSON construction, deadline-aware scheduling, a native clipboard action, and paused-game tick support. It also bundles a pinned 42.21 game-derived snapshot with 2,452 records and 40,592 possible-source relations. These changes have targeted fixture coverage. They do not yet have an iteration 8 gameplay pass.

## Remaining ordered units

1. Finish integrating current changes and freeze a new archive. Run the complete portable and native checks, record the exact hash, and verify that staged copies match it.
2. Recheck private waypoint and memory queries, Copy JSON and actual import paste, repeated export, and search while the singleplayer map is paused. Capture a completed bounded JSONL prefix before using it for search replay. Keep development export outside timed samples.
3. Exercise the bundled base-game source independently of external sources and check actual possible-location queries. Preserve unknown conditions and applicability, and keep the `all` fallback unlocated. Reconnect after the latest own transfers and verify the actual newest persisted generation. Extend restart checks to route intent, drafts, and preferences.
4. Qualify real road selection, scoped previews, route edits, required traversal, missed turns, maneuver guidance, and trip resume. Keep inferred geometry separate from verified geometry.
5. Verify actual vehicle identity, towing, cruise state, time, and fuel. Keep estimates unavailable where native synchronization or units remain unknown.
6. Extend legitimate inventory checks to cancellation, interference, all container kinds, retention, reminders, rules, and conservative inference. Keep composed identity, unknown origin, and stabilized multiplayer inventory explicit. The inspected native path lacks the verified identity and synchronization needed for strict revisit training. Do not turn fixture algorithms or a net increase into a learned refill pass.
7. Complete source-policy, offline recovery, migration, adversarial import, long-session, accessibility, physical controller, and paired performance scenarios.
8. Extend singleplayer and dedicated-server coverage, then test hosted multiplayer, Steam-authenticated multiplayer, Windows, additional supported builds, and a fresh Workshop installation. Obtain a third genuinely independent permissioned external source or explicitly resolve that unmet product requirement. The bundled game-derived snapshot does not supply external independence.
9. Review the final artifact, notices, requirement coverage, and release report. Deliver repository changes through the normal project review flow. Publish to Workshop only with the owner's release authorization required by the original specification.

## Throughput checkpoint

The original runtime probe settled two architectural risks before product implementation. Native multiplayer resets remove arbitrary locally enabled client code, and general nonblocking HTTPS was unavailable. The user approved normal server activation and local snapshots. Current work integrates the iteration 8 changes and checks each new staged artifact against recorded failures. Singleplayer and multiplayer passes remain scoped to the actual controls and persisted records exercised.

The verification unit is one immutable packaged revision plus its report. Portable checks run first after a complete build. Native engine contracts cover runtime differences. Real controls and external evidence establish user-visible behavior. Keep the archive hash, game build, source settings, and exact test scope together so a later reviewer can reproduce the result.

## Decision record

The append-only [decision trail](../.audit/decisions.tsv) records evidence-backed choices and checkpoints. Personal game paths, logs, saves, credentials, and downloaded dependencies remain outside Git. The trail does not replace the user's original instructions or the release qualification record.
