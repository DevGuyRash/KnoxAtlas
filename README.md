# KnoxAtlas

KnoxAtlas is a standalone client Lua mod for Project Zomboid Build 42. It adds an atlas workspace to the native map, with catalog search, private waypoints, route planning, navigation, and exploration memory. It has no LuaBuddy dependency, Java agent, companion service, or required feature-mod dependency.

This is a development build with a playable native interface and incomplete release qualification. Linux gameplay checks cover singleplayer and an ordinary non-host client on an isolated dedicated server with normal server activation. The full specification has not passed. Read [qualification status](docs/qualification.md) for the tested revisions, failures, and missing checks.

The original specification remains unchanged in [PRD.md](PRD.md). The user's later [approved scope](docs/approved-scope.md) permits normal multiplayer server activation and replaces runtime HTTPS with Workshop snapshot packs. Production executable code lives only in the client Lua directory.

## Open the atlas

After installing and enabling KnoxAtlas through the game's normal mod system, open the native map and choose **Atlas**. The default shortcut is **Ctrl+F7**. Multiplayer servers opt in with `Mods=KnoxAtlas` through normal server configuration. This activates the client mod through its metadata. The package has no executable server Lua. A local client selection alone does not survive the tested multiplayer join lifecycle.

The package uses `Contents/mods/KnoxAtlas/42` and the stable mod ID `KnoxAtlas`. No Workshop item has been published or qualified through a fresh subscription. The repository includes the upload layout and a reproducible archive builder for development and release preparation.

## Implemented workflows

The native workspace has Explore, Plan, Navigate, and Memory modes. Search covers resolved local definitions and map data, private annotations, remembered observations, and enabled reference snapshots. Search results retain provenance and applicability. A definition, possible spawn source, or past observation does not establish current stock at a location.

Route planning includes ordered stops, road preferences and obligations, scoped preview and apply, undo and redo, a saved route library, import and export, and separate trip execution. Navigation includes map overlays and compact guidance. Native street naming geometry lacks verified grade and drivable coverage. The default graph therefore leaves unsupported connections unavailable. Explicit geometric inference or a compatible geometry pack is required where native data cannot establish a route, and inference remains labeled.

Memory records legitimate player inspections and visits, with notes, reminders, exclusions, and conservative learning. Multiplayer samples remain labeled stabilized because the inspected native API exposes no verified initial inventory-completion marker. Container identities remain composed, and fixture origin remains unknown. Strict refill learning therefore abstains on the ordinary native path. Session rule values describe conditions and do not certify that a container is eligible or has refilled.

Settings cover map presentation, search, providers, routes, navigation, vehicles, memory, privacy, and controls. Private plans, annotations, preferences, and observations use native files outside the subscription directory, with scoped records and recovery generations. Current source permits a private payload up to 64 MiB in 1,024 segments. Public cached payloads retain their separate 8 MiB limit and configured cache budget. The larger private capacity has an installed-engine fixture pass, with live verification pending. Ambiguous multiplayer world generations require a separate Atlas profile after a reset.

## Sources and privacy

The bundled base-game snapshot contains 2,452 records and 40,592 possible-source relations from the pinned 42.21 installation. It records distributions and room classes, with native weights, rolls, literal conditions, input hashes, and explicit gaps. It contains no copied Lua source, artwork, images, or map tiles. The developer exporter parses literal data without executing game files. Players do not run the exporter.

Current source enables this installed base-game snapshot independently of optional external sources. It reads the installed files as its offline copy instead of duplicating the 20,576,699-byte dataset in the public cache. Room-class binding can associate compatible claims with active native room metadata. The `all` fallback remains unlocated. These associations establish neither a container's presence nor current inventory. Base-snapshot loading and binding still await the next staged gameplay check.

The optional external snapshots contain 151 KnoxToolkit reference records and eight reviewed PZwiki text annotations. Neither contains live inventory, world coordinates, or a road network. Their game-build applicability remains unknown. The base-game snapshot is game-derived data, not a third independent external publisher. The specification's three independent-source target remains incomplete.

The game reads installed snapshots locally. Refresh rereads those files, and Workshop updates distribute replacements. General live HTTPS refresh is unavailable in the tested native runtime. See [snapshot formats](docs/snapshot-schema.md), [source access evidence](docs/provider-access-ledger.md), and [rights notices](NOTICE.md).

Private observations remain local. Export is an explicit action. Diagnostics and test artifacts can contain world details, so review them before sharing. Developer probes, observers, game binaries, personal saves, and test credentials are excluded from the release archive.

## Gameplay qualification

Iteration 7 demonstrated four confirmed native multiplayer transfers across two cupboards, persisted own-action journals, reconnect restoration, and several route-library controls. Singleplayer demonstrated native activation without a server, cupboard counts of one, zero, and one after real transfers, and memory and waypoint restoration through normal Quit and Continue at 1920 by 1080.

That staged revision still failed private-memory and waypoint search under catalog budget pressure, native export-copy and import, and search work while the singleplayer map was paused. Current source contains corrections, but those corrections and the new base-game snapshot need another staged run. Actual driving, towing, fuel estimates, complete native-map parity, physical controller input, Windows, other game builds, and a fresh Workshop subscription remain unqualified.

## Build and verify

Developer checks require Python 3.10 or later and Lua 5.1. Players do not need these tools.

```sh
python3 tools/verify.py
python3 tools/build.py --output dist/KnoxAtlas.zip
```

The verifier builds an archive, checks its contents, runs the portable domain suites and independent regex oracle, and records a report under ignored `.local/evidence/`. Add `--game /path/to/ProjectZomboid/projectzomboid` to run contracts in a legally installed game's unmodified Kahlua engine. That command does not launch a game session. [Verification instructions](docs/verification.md) describe native gameplay checks and their limits.

The current [implementation plan](docs/implementation-plan.md) separates implemented code from remaining qualification. The [architecture](docs/architecture.md) describes module ownership and native boundaries. [Native feasibility findings](docs/runtime-feasibility.md) preserve the original activation and networking failures.
