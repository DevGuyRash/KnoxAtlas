# Merge handoff: KnoxAtlas

Notes for the agent merging KnoxAtlas into the Second Nature monorepo (github.com/DevGuyRash/SecondNature) with LootBox and ZedWatch. The owner's words on why: "I'm tired of maintaining all these separate mods that have overlapping logic." The combined mod keeps the name Second Nature, with each of today's mods as a module that can be switched off. At first each mod still builds and releases to its own Workshop item.

This file describes the repository as of 2.7.0 (main at `8f70ad7`, plus this document). It moves, renames and refactors nothing. Where it says "not checked", nobody has checked it.

## Identity

| What | Value | Where it is set |
|---|---|---|
| Mod ID | `KnoxAtlas` | `Contents/mods/KnoxAtlas/42/mod.info` (`id=`, `name=`) |
| Workshop ID | `3839405735` | `workshop.txt` (`id=`); `visibility=private` there today |
| Version | 2.7.0 | `mod.info` `modversion=` and `KnoxAtlas.version` in `42/media/lua/client/KnoxAtlas.lua`; the two must match |
| Game | Build 42.22 (`versionMin=42.22`); tested on 42.22.2 | `mod.info` |
| Repository | github.com/DevGuyRash/KnoxAtlas, default branch `main` | |

**How changes land.** Each change goes on its own branch, as a PR to `main`. CI runs `.github/workflows/verify.yml` (installs `lua5.1`, then `python3 tools/check.py`, `python3 tools/build.py` and `python3 tools/package.py dist/workshop --quiet`; the timeout is 60 minutes, and a run takes about 40). The PR is squash-merged once CI passes. Commit and PR titles are short and plain, e.g. `2.7.0 (#122)` and `feat(atlas)!: ...`.

**How a release is made.** It goes through the same PR process, as a PR titled with the version:

1. Bump `modversion` in `mod.info` and `KnoxAtlas.version` in `client/KnoxAtlas.lua`. Add a `## x.y.z` entry at the top of `CHANGELOG.md` saying what changed, what was exercised in the game and what was not.
2. Record new evidence in `tools/trace.py` and regenerate `docs/traceability.md` with `python3 tools/trace.py`.
3. Verify: `python3 tools/check.py` (add `--game ~/.local/share/Steam/steamapps/common/ProjectZomboid/projectzomboid` to also check the engine facts against the jar).
4. Package from the merged commit, never from the working tree: `python3 tools/package.py OUT --ref <commit>` writes the Workshop folder `OUT/KnoxAtlas` (only `workshop.txt`, `preview.png` and `Contents/mods/KnoxAtlas/{42,common}`) and checks it. `python3 tools/build.py --ref <commit> [--output dist/KnoxAtlas.zip]` writes the same files as a reproducible zip.
5. Install locally by copying `OUT/KnoxAtlas/Contents/mods/KnoxAtlas` to `~/Zomboid/mods/KnoxAtlas`. 2.7.0 was installed this way from `8f70ad7`.
6. Publish: no publish step is scripted or recorded in this repository, and there are no git tags. The Workshop item exists (`3839405735`). The sibling mods upload with the shared tool in `~/repos/SteamWorkshopPublisher` (`python3 folder.py <workshop folder> --publish` updates an existing item through the signed-in desktop Steam client). KnoxAtlas has no settings in that tool, and no upload of KnoxAtlas through it is recorded.

## Where the Lua lives

Everything that ships is under `Contents/mods/KnoxAtlas/42/media/lua/`. `common/` holds only a README and `.keep` files.

| Path (relative to `media/lua/`) | What |
|---|---|
| `client/KnoxAtlas.lua` | Entry point. Returns at once on a dedicated server (`isServer() and not isClient()`), and on a second load. Defines the global, registers Mod Options and runs `KnoxAtlas/Install` |
| `client/KnoxAtlas/*.lua` | 46 modules, loaded with `require "KnoxAtlas/<Name>"`: Access, ActionLog, Defs, Dusk, Fuel, Game, Gas, Hypotheses, Index, Install, Items, Journal, Json, Log, Loot, Memory, Models, Names, Options, Order, Others, Packs, Picked, Places, Query, Recipes, Regex, Restock, Revisit, Roads, Rounds, Route, Search, Sightings, Snap, Store, StreetsXml, Travel, Trip, Util, Vehicles, Watch, Watched, Why, Work, World |
| `client/KnoxAtlas/ui/*.lua` | 14 UI modules, `require "KnoxAtlas/ui/<Name>"`: Actions, Ask, Chips, Dock, FilterMenu, Hud, MapLayer, Menus, Navigate, Rows, SearchBox, Select, Targets, Theme |
| `shared/Translate/EN/UI.json` | All 1,213 strings, every key prefixed `UI_KnoxAtlas_` |

There is no `server/` Lua, and no shared Lua except the translations. `docs/developing.md` ("How it fits together") says which modules touch the game and which are plain Lua tested outside it.

**Globals.** The shipped code defines exactly one global, `KnoxAtlas = { version = "2.7.0", loaded = true }` (plus `KnoxAtlas.activeMods`). Every module is a local table returned through `require`. `tools/check.py` fails on any global read that is neither Lua's nor the game's.

**Path collisions to check when merging.** In the game, every mod's `media/lua` is merged, so the same path in two mods means one file silently replaces the other. KnoxAtlas claims `client/KnoxAtlas.lua` and `client/KnoxAtlas/`, and nothing else in `client/`. It also ships `shared/Translate/EN/UI.json`, a path every Build 42 mod with English text uses. Whether the engine reads each mod's `UI.json` separately or lets one replace another was not checked here. In one combined mod they would in any case become one file, and the `UI_KnoxAtlas_` prefix keeps the keys apart. Lab-only mods (not shipped) are `lab/AtlasLab` (`client/AtlasLab.lua`, `server/AtlasLabServer.lua`), `lab/mods/KALootOverride` and the test packs `lab/packs/KAPack*`.

**Data other mods give it.** KnoxAtlas reads `media/knoxatlas/pack.txt` from every active mod as a snapshot pack (data, never code; `docs/packs.md`). A mod in the monorepo that ships that path becomes a pack provider.

## Everything saved

Old saves and settings must carry over, so each of these names must stay as it is. All game files are written with `getFileWriter` and `getFileReader`, which are relative to `Zomboid/Lua/`.

| What | Where | Notes |
|---|---|---|
| A world's files | `Zomboid/Lua/KnoxAtlas/<world>/<name>.txt` | `<world>` is `sp-<save folder>-<id>` in single player and `mp-<the game's own server folder name>` on a server. `<name>` is one of `world`, `places`, `ids`, `routes`, `collections`, `searches`, `folders`, `trips`, `drafts`, `seen-<cell>`, `buildings`, `vehicles`, `cells`, `journal`, `revisit`, `mechanics`, `travel`, `roadtravel`, `roadfuel`, `sightings`, `access`, `watched`, `others`, `otherslost`, `unsaved`, `rounds`, `prefs`, `settings`, `sources`, `pack-<id>`, `manifest`. Each file has a second copy, `<name>.new.txt`. Unreadable lines are set aside in `<name>.damaged.txt`, then `.damaged1`, `.damaged2` and so on, up to 50 |
| The save's id copy | `Zomboid/Lua/KnoxAtlas/ids/sp-<save folder>.txt` | Single player only |
| Settings profiles | `Zomboid/Lua/KnoxAtlas/shared/profiles.txt` | Shared by all worlds |
| Exports and imports | `Zomboid/Lua/KnoxAtlas/export-<time>.txt`, `profiles-<time>.txt` (new each time), `import.txt` (read) | |
| The log | `Zomboid/Logs/<date>_KnoxAtlas.txt`, one JSON object per line | `tools/logview.py` reads it |
| World ModData | `ModData.getOrCreate("KnoxAtlas")`, field `world` (the single-player save id) | Written by the game only on a full save; see `Store.worldKey` |
| Object ModData | Read only: a fuel pump's `fuelAmount` (vanilla's key), after `hasModData()` | Never writes object ModData |
| Mod Options | `PZAPI.ModOptions:create("KnoxAtlas", "KnoxAtlas")`. Option IDs: `search`, `world`, `inventory`, `key`, `unexplored`, `layerSaved`, `layerBuildings`, `layerSightings`, `minimap`, `hud`, `voice`, `arrive`, `sightings`, `riskMap`, `remember`, `log`, `labels`, `pins`, `size`, `contrast`, `typos`, `results`, `delay`, `reroute`, `sightingLife`, `journal`, `containers`, `vehicles`, `budget`. Buttons: `startOver`, `export`, `import`, `saveProfile`, `exportProfiles`, `importProfiles`, `resetAll` | Saved by the game's Mod Options under the ID `KnoxAtlas`. Settings come in four layers: session, the world's `settings.txt`, Mod Options, then the default (`docs/developing.md`, Decisions) |
| Keybinds | Mod Option `key` (a key bind, unbound by default) opens the search anywhere. Ctrl+F in the world map opens the search when the `search` option is on (hard-coded in `Install.lua`). Ask dialogs and lists use Return, Escape, 1 to 9, the arrow keys, Apps and Shift+F10 | |
| Sandbox options | None of its own. It reads vanilla ones (loot, `RuralLooted`, `FuelStationGasInfinite`, map reveal and others) | |

**Format and downgrade rules.** `world.txt` records the format the files were written in (`Store.FORMAT` = 4 on servers, `Store.FORMAT_SP` = 3 in single player). A version that finds a newer format writes nothing. `tools/downgrade.py` (part of `tools/check.py`) plays older releases over this version's files and checks that nothing is lost. A merged build that changes any file name, folder or format must keep that test passing. `docs/developing.md` ("Files from a newer version" and "What is saved when") gives the full rules, including the 2.3.x marker files.

**Privacy.** What each file holds is in `docs/developing.md` under "Privacy and export (SYS-09)". No account or character name, Steam ID, server address or chat is read. `Log.redact` cuts home and Steam paths, and `tools/check.py` refuses the getters.

## Hooks, overrides and server behaviour

**Events added.** OnGameStart, OnNewGame, OnSave, OnDisconnect, OnPlayerDeath, OnTick, OnTickEvenPaused, OnPostUIDraw, OnKeyPressed, OnEnterVehicle, OnExitVehicle, OnObjectAboutToBeRemoved, OnFillWorldObjectContextMenu and OnFillInventoryObjectContextMenu. All are added in `Install.lua`.

**Vanilla functions wrapped.** Each wrapper calls the original.

| Function | Where | Why |
|---|---|---|
| `ISWorldMap.ShowWorldMap`, `onConfirmForget`, `close`, `prerender`, `onRightMouseUp`, `onMouseUp`, `onMouseDown`, `onKeyPress`, `onKeyRelease`, `isKeyConsumed`, `onJoypadDown` | `Install.lua` | The search field, the map layer and map right-click menus |
| `ISMiniMapInner.prerender`, `onRightMouseUp` | `Install.lua` | Route on the minimap and its menu |
| `ISInventoryTransferAction.start`, `stop`, `perform`, `checkQueueList` | `Watch.lua` | Following items moved for the player |
| `ISInventoryPane.onConfirmDelete` | `Watch.lua` | "Remove all" (emptyTrash) |
| `ISMoveableSpriteProps.pickUpMoveableInternal`, `placeMoveableInternal` | `Watch.lua` | Furniture with containers picked up and put down |
| `ISTimedActionQueue.addToQueue`, `resetQueue` | `ActionLog.lua` | The action log |
| `ItemContainer.requestServerItemsForContainer`, through `__classmetatables[ItemContainer.class].__index` | `Watch.lua` | On a server, knowing when the game asked for a container's contents |

Any other mod in the monorepo that wraps the same functions (the map, the transfer action, the timed-action queue) must chain, not replace.

**Server and multiplayer.** KnoxAtlas is client Lua only, and it sends no client commands. A server lists it in its mod list as usual, and the entry file does nothing on a dedicated server. On a client of a server: the world folder is `mp-<server folder>`; the store waits about 12 s for the server's clock and reads `ResetID` from the server options; container contents arrive from the server, so the mod waits up to 6 s after the game asks for them; furniture moves are not followed, because `complete` runs on the server; other players' sightings and revisit counts apply; `getHoursSinceLastSeen()` and `isHasBeenLooted()` are not kept up to date. The map menu's debug-only entries also show for an admin. `docs/developing.md` ("Getting data" and "Engine traps") covers each of these.

## Tools and test harness

| Tool | Run | Needs |
|---|---|---|
| Full verify | `python3 tools/check.py [--game <game dir>]` (about 40 minutes; most of it is `tests/spec/route_display_steps.lua`) | Python 3, `lua5.1` and `luac5.1`, git (for the downgrade trees); `--game` needs the game install and `javap` (a JDK) |
| Lua tests | `lua5.1 tests/run.lua [game media folder] [one spec]`. `KA_TEST_ONLY=<name>` runs one test of a spec | `lua5.1` |
| Package and build | `python3 tools/package.py OUT --ref REF`, `python3 tools/build.py [--ref REF]`, each with `--selftest` | Python 3, git |
| Traceability | `python3 tools/trace.py` regenerates `docs/traceability.md` | Python 3 |
| Others run by check | `tools/downgrade.py`, `tools/bench.py`, `tools/fuzz_regex.py`, `tools/worldcalls.py` (allowed world calls; `tools/world-mutators.txt`) | as above |
| Log viewer | `tools/logview.py --problems`, `--trace <id>`, `--ev <kinds>` | Python 3 |
| Old lab | `tools/lab.py --root /tmp/lab start [--server]`, then `lua`, `x click`, `shot`, `stop`, plus the scripts in `lab/` (`explore_run.py`, `oracle_run.py`, `drive.py`, `crash_round.py`, `revisit_run.py`) | The game at `PZ_GAME` (default `~/.local/share/Steam/steamapps/common/ProjectZomboid/projectzomboid`), Xvfb, Mesa llvmpipe, `taskset`; runs one game at a time and never touches `~/Zomboid` |
| In-game checks now | The shared `stagehand` CLI (`~/repos/stagehand`): `stagehand session --evidence DIR --mod <mod folder> --clients 1 --software-gl --wait-max N`, `stagehand send --evidence DIR client0 lua '<chunk>'` (also `tp`, `car`, `enter`, `render`, `frames`, `clock`), `stagehand stop --evidence DIR` | stagehand and the game; it queues heavy sessions machine-wide |

`docs/developing.md` ("Tests" and "A disposable game") describes the harness in full: per-spec Lua processes, the stand-ins in `tests/lib.lua`, and the lab's packs and regressions.

## Its own future plans

These stay where they live. They are linked, not copied, so nothing is trimmed.

- **The product specification:** [PRD.md](../PRD.md), the original Atlas.txt kept verbatim, with requirement IDs in section 21.
- **The owner's later decisions:** [docs/approved-scope.md](approved-scope.md). These govern where they differ from the PRD.
- **The build order of what is left:** [docs/prd-plan.md](prd-plan.md), stages B to E.
- **Status of every requirement:** [docs/traceability.md](traceability.md), generated by `tools/trace.py`. At 2.7.0: 71 met, 38 partly, 4 changed by the owner (DEP-01, SRC-06, SRC-07, SRC-08) and 1 blocked (SRC-02, real adapter breadth). Each "partly" row says what is missing.
- **Known gaps and what was not exercised:** [docs/developing.md](developing.md) (the "Known gap", "Not covered" and "not yet run in the game" notes in "Getting data" and the save sections) and each release's "Not ... in the game" lines in [CHANGELOG.md](../CHANGELOG.md).
- **Other docs:** [docs/native-map-checklist.md](native-map-checklist.md) (UX-01), [docs/packs.md](packs.md) ("What this does not do") and [docs/provenance.md](provenance.md) ("What this does not show").
- **Stagehand improvements found while testing KnoxAtlas:** DevGuyRash/stagehand issues #24 to #29.

**In-flight and follow-up work not recorded anywhere else.** These lived only in an agent's local notes. They are copied here so they survive:

- The finished frame of a long route costs about 2.45M Lua instructions at overview zoom, at 10,000 points. This predates 2.7.0; the waiting frame now costs about the same.
- A collection's saved line is decoded in one step: about 120,000 instructions for 100 members and about 1.2M for 1,000. It needs a stepped JSON decoder. `docs/developing.md` ("Work is done in steps") already names this.
- The road builder's early phases handle one 4,000-point street in a single step (about 666k instructions).
- A pocket of undiscovered country narrower than the 40-tile sampling is drawn as road (in `docs/developing.md`, "Discovered areas").
- A bent leg with more points than a round's `ALONG_POINTS` (512 across the maps, see `ui/MapLayer.lua`) is marked only by the line between its ends until its stretches are known.
- Turn rules were not driven in the game (the session could not seat the player) or tried on a dedicated server. Map stand-ins were not caught on screen.

No branch, PR or stash holds unfinished work. At this commit `main` is the only branch.

**A plan that touches the merge.** `docs/approved-scope.md` records the owner's earlier choice, "Keep it standalone through Workshop", and that "Production code belongs exclusively in client Lua." The monorepo plan keeps each mod's own Workshop item at first, so this does not clash yet. Whether a combined Second Nature still keeps KnoxAtlas as client-only Lua (Second Nature ships one shared file) is the owner's call. It is listed for them, not decided here.

## Where it overlaps with the other mods

These are notes for the merge agent, as far as is known from KnoxAtlas's side and the other mods' READMEs. Nothing was compared line by line.

| Area | In KnoxAtlas | Likely overlap |
|---|---|---|
| Item finding and loot | `Items` (the item list), `Loot` (loot tables, diminished-loot rule), `Search`, `Query`, `Regex`, `Memory` (what each container held), `Watch` (contents and transfers) | LootBox (looting, categories, putting away) reads items, containers and transfers |
| Hauling and transfers | `Watch.installTransfers` wraps `ISInventoryTransferAction` and `onConfirmDelete` | LootBox and ZedWatch (moving items into bags) queue transfers; Second Nature runs timed actions. Wrappers must chain |
| Timed-action queue | `ActionLog` wraps `ISTimedActionQueue.addToQueue` and `resetQueue` | Second Nature, ZedWatch and LootBox all queue actions |
| Menus | `ui/Actions` (one entry per action with `when`/`run`) and `ui/Menus`, on world, inventory and map right-click | LootBox ("one entry, only when useful") and Second Nature use the same right-click events, with the same no-disabled-rows idea |
| Map and route data | `World` (buildings, rooms), `Roads` and `StreetsXml` (streets), `Route`, `Trip`, `ui/MapLayer`, `Access` (doors and windows), `Places` | ZedWatch plans escape routes over doors, windows and fences; Second Nature walks to doors and cars |
| Vehicles | `Vehicles`, `Fuel`, `Gas`, `Travel` | Second Nature's car actions |
| Combat and zombies | Only the zombies the player can see (`IsoPlayer:getSpottedList()`), for route risk | ZedWatch reads every zombie |
| Settings | `Options` (PZAPI Mod Options, four layers, profiles in `shared/profiles.txt`) | Each mod has its own Mod Options page; a core settings layer is a candidate |
| Logging | `Log` (JSON lines, `intent`/`step`/`outcome` sharing a trace id, redaction), `Snap`, `tools/logview.py` | ZedWatch's `decisions.log`; Second Nature's logs |
| Scheduling | `Work` (step jobs under a per-frame budget, `Work.now`, `Work.tick`, `Work.endFrame` on OnPostUIDraw) | Any per-tick work in the others |
| Persistence | `Store` (two copies, read back, `.damaged` set aside, format guard), `Json`, `Rounds` | Each mod's own files under `Zomboid/Lua/<Mod>/` |
| Engine knowledge | `docs/developing.md` "Getting data" and "Engine traps" (Kahlua's `%`, no `next`, stale parameters, translations only from `UI.json`) | Applies to all four |
