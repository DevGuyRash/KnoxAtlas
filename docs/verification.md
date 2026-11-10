# Verify KnoxAtlas

Use these checks to build the Workshop-layout artifact and distinguish portable behavior, native engine contracts, and actual gameplay. A passing portable report does not establish complete release qualification. The current results and missing lanes are recorded in [qualification status](qualification.md).

## Run portable verification

Install Python 3.10 or later and Lua 5.1, including the `lua5.1` and `luac5.1` commands. Run the verifier from the repository root.

```sh
python3 tools/verify.py
```

The command builds the complete runtime before running tests. It checks Lua syntax, the standalone mod ID, client-only executable Lua, ASCII runtime Lua source required by the native compiler, archive contents, file hashes, and Python syntax. It then runs developer-launcher safety checks, every Lua suite in `tests/domain`, the independent Python byte-regex oracle, and the Python literal-exporter fixtures. These checks do not run the licensed game files as Lua.

The default output is a new ignored `.local/evidence/verify-*` directory containing the archive, its manifest, per-check logs, and `report.json`. Use `--evidence /path/to/fresh-directory` to choose another location. The command refuses a nonempty evidence directory and returns a nonzero exit status when a check fails. A source-stability check also rejects runs whose runtime, packaged documentation, tools, or fixtures changed during verification. Keep generated evidence and downloaded dependencies out of Git.

GitHub Actions runs the same portable entry point on Ubuntu with Python 3.10 and Lua 5.1. It does not download the licensed game. Its artifact contains the report and archive. A configured workflow is not evidence that a remote CI run has passed.

## Run native engine contracts

Use a legally installed game directory that contains `projectzomboid.jar` and `jre64/bin/java`. Install JDK 25 or later for `javac`. Supply the game path explicitly.

```sh
python3 tools/verify.py --game /path/to/ProjectZomboid/projectzomboid --evidence /path/outside/repository/knoxatlas-verification
```

The native runner compiles the test-only `KahluaProbe.java` into a temporary directory, then executes the production client modules with the installed game's Kahlua engine. Its disposable home directories and compiled classes are removed after the run. It does not modify the game JAR, start a game client, connect to a server, or install a runtime dependency.

The suite includes coroutine boundaries, bounded JSON construction, Unicode conversion, object retention, scheduling, private-storage capacity, job factories, native rule contracts, transfer observation, catalog relations, room bindings, and the portable domain suites that can execute in Kahlua. Intentionally failing diagnostics and performance benchmarks are excluded. A fixture's name does not turn mocked game objects into live synchronization or real file-system evidence. The 9 MiB private-storage contract uses simulated file I/O, while the native storage I/O contract covers its separate adapter behavior.

The same `--game` verification runs `tests/native/workshop-package.py` against the built archive. It extracts the archive into an isolated disposable native cache, reads `workshop.txt` through `SteamWorkshopItem`, and calls the installed `validateContents` method. This checks metadata, preview format, version folders, mod IDs, and content types. The previous 16-bit PNG preview failed with `PreviewFormat`. The replacement exported from the original SVG as an 8-bit PNG passed the native validator in `workshop-package12/report.json`. This check does not authenticate Steam, publish an item, install a subscription, or qualify Windows or other game builds.

The native path also runs the passive road derivation proof on Linux 42.22.2. It compares source generation, complete stock and modified topology, native source events, and codec boundaries with three frozen first-party Lua implementations in `tests/fixtures/native-road-oracles`. Their manifest records exact hashes and their working-snapshot origin based on repository revision `17ec29d`. They are developer fixtures, contain no game files, and remain outside the Workshop archive. A fresh checkout needs no earlier agent cache or private V4 snapshot.

Run that proof alone with the installed game directory. Use a fresh output path with no existing log or JSON sidecar. The bounded verification uses one stock and modified replay with a 768 MiB Java heap, a 30-second compiler timeout, and a 600-second process timeout. Missing native libraries, street metadata, the reviewed JAR, JDK, or changed reference files fail the check. The five-repetition default is a separate diagnostic, not accepted gameplay performance evidence.

```sh
python3 tests/native/native-road-derivation.py --runtime /path/to/ProjectZomboid/projectzomboid --output /path/outside/repository/native-road-derivation.log --repetitions 1
```

Successful derivation returns a non-publishing result. Local passive-cache admission stays disabled while whole-application memory and gameplay latency remain unqualified. Native source currency describes an observation window. Detected source mismatches, permission changes, and known map, mod, or context changes still reject work. The proof does not establish a linearizable view of native world state.

The default native road proof also checks geometry reuse during a pending label upgrade, full label publication, repeated complete refresh, graph ownership, cancellation, and permission, map, mod, and source-field revocation. The separate App lifecycle consumer checks a queued 60-tile route and one-time label publication. Its headless fixture disables `WorldMapVisited` because it has no GL context. These checks do not qualify native rendering or game latency.

The same combined native run checks explored-only road and route visibility with isolated native `WorldMapVisited` flags. A separate exact-rational oracle checks 10,402 directional segments in Lua 5.1 and the pinned Kahlua engine. Its existing 60-second Lua and 180-second native-wrapper limits fit inside the combined verifier's 300-second limit. These are coverage and ownership contracts. They do not establish rendered-client behavior. Overlay publication omits whole unproved lines after its shared 512-cell budget and sets `map.partial`.

The combined native run also checks the reviewed horizontal distance convention, production cluster zoom against the native renderer, and native guidance cue provenance and zero-handle behavior. Each preference runner has a 240-second outer limit. The distance runner has at most 180 seconds of bounded native subprocesses. These checks do not qualify rendered preference changes or audible game output.

To reproduce one native contract, run the narrower entry point.

```sh
python3 tests/native/run.py --game /path/to/ProjectZomboid/projectzomboid --evidence /path/outside/repository/native-transfer tests/native/transfer-contract.lua
```

For the larger capacity contract, give the native runner an explicit heap and per-check timeout.

```sh
python3 tests/native/run.py --game /path/to/ProjectZomboid/projectzomboid --evidence /path/outside/repository/native-capacity --timeout 600 --heap 768m tests/native/storage-capacity-contract.lua
```

The payload has an independently specified size and content. A successful round trip does not qualify every payload up to the configured 64 MiB private limit or establish gameplay frame-time performance. Public cached payloads retain their 8 MiB limit. Preserve the command, heap, timeout, source hashes, and output with a capacity result.

For bounded native game-loop capture, use the separate [QA performance observer](../tests/native/game-performance.md). Synthetic calibration, matched gameplay CPU, GPU presentation, and individual Atlas jobs remain separate evidence.

## Check the bundled base-game snapshot

Run the exporter fixtures independently when changing the literal parser or normalization.

```sh
python3 tests/domain/vanilla_sources.py
```

To check exact regeneration against the licensed pinned installation, supply its game directory.

```sh
python3 tests/domain/vanilla_sources.py --game /path/to/ProjectZomboid/projectzomboid
```

The parser does not execute the game files. It checks the expected native JAR hash before it accepts that installation. Compare the resulting ten segment files and provenance with the packaged files. Keep local game paths and inputs outside Git. This is a developer check. A player needs only the installed mod.

## Exercise an isolated game session

Use Linux, a legally installed runtime, a disposable cache, and an isolated display. Leave any personal game session untouched. The launcher invokes the stock JRE directly and does not read or change an installed launcher configuration.

Stage a fresh Atlas client and loopback dedicated server with normal server opt-in. Add the read-only development observer only for a test run.

```sh
python3 tools/probe.py stage --state ~/.local/state/app-verification/KnoxAtlas/atlas-check --game /path/to/ProjectZomboid/projectzomboid --subject atlas --server-opt-in --observer
python3 tools/probe.py launch-server --state ~/.local/state/app-verification/KnoxAtlas/atlas-check
xvfb-run -a -s '-screen 0 1280x720x24 -nolisten tcp' python3 tools/probe.py launch-client --foreground --state ~/.local/state/app-verification/KnoxAtlas/atlas-check
```

Keep the foreground client command running while driving that display through a display-scoped viewer or input tool. Connect an ordinary disposable account through the game's Multiplayer screen. Use the loopback address and port in the staged manifest. Record the actual role, mod selection, integrity settings, game build, and staged package hash.

Exercise controls through the real UI. Check native-map restoration, search and selection, private waypoints, settings, source toggles, route editing and library operations, and legitimate inventory inspection. Use **Copy JSON**, paste into the real import field, and repeat an identical export. Reconnect and restart before claiming persistence. In singleplayer, test search while the native map pauses the game. Record session time separately from active simulation time, source descriptor readiness separately from a rendered search result, and native acquisition separately from searchable publication. Repeat the existing-waypoint edit dialog with a stored note, tags, and folder to verify prefilled fields on the actual interface. Request Calculate and Start while the graph is pending, then check the visible outcome after publication. Exercise cancellation, changed route inputs, and graph failure separately. Drive actual routes before claiming maneuver, arrival, towing, ETA, or fuel behavior. Installed-engine fixtures for these queued requests do not establish a gameplay pass. Repeat the relevant scenarios in singleplayer, hosted multiplayer, and supported platforms. Use the detailed T01 through T22 scenarios in [PRD.md](../PRD.md) and apply only the changes in [approved scope](approved-scope.md).

Test the bundled base-game source with optional external providers disabled, then disabled on its own, and with each external source enabled. Confirm that its installed files load without a duplicated public-cache payload. Check possible-location results against matching native room metadata, unmatched room types, and the unlocated `all` fallback. Preserve unknown compatibility and condition labels. Do not count a room association as evidence that a container or an item exists there.

For memory, establish a current-session inspection through the native container control before transferring items. Record the visible direct-item count, confirmed action deltas, identity quality, origin, and synchronization label. In the inspected native multiplayer path, a stable inventory is not a verified completion marker. Check the latest persisted generation after reconnect separately from same-session writes. Strict learning must abstain when its identity, synchronization, or contamination conditions are unsatisfied.

The installed native streets have unknown grade. Do not silently manufacture a floor or count an empty default graph as a successful route. Test explicit inference separately from a pack with verified geometry. Record unsupported and conflict states as observed outcomes.

The development observer exports a bounded JSONL prefix, with at most 10,000 records and 5,000 relations from a partition. Its header records declared counts, captured counts, and `prefixOnly=true`. Wait for its completion status before using the capture. A prefix is not a complete raw catalog. Exclude observer-export work from timed search samples. The previous whole-partition export exhausted the test session's heap, so that capture cannot establish production memory use or accepted latency.

## Preserve original capability experiments

The default `--subject probe` stages the small independent-activation probe. Without `--server-opt-in`, the dedicated server has empty mod lists and integrity checks enabled. That experiment failed independent multiplayer activation in the tested build. Server-selected Atlas loading is a different scenario and cannot replace that result. See [runtime feasibility](runtime-feasibility.md).

General native HTTPS transport also remains unavailable. Do not count local snapshot refresh as a successful HTTP test. Source rights, lineage, and applicability need their own evidence even when JSON parses successfully.

## Inspect and stop owned processes

```sh
python3 tools/probe.py status --state ~/.local/state/app-verification/KnoxAtlas/atlas-check
python3 tools/probe.py stop --state ~/.local/state/app-verification/KnoxAtlas/atlas-check
```

The stop command checks process identity, launch time, role, main class, and the exact disposable cache argument before signaling. It refuses mismatched records. Wait for owned processes to exit and stop the isolated display. Preserve redacted logs, screenshots, hashes, settings, and outcome summaries outside Git. Remove generated test credentials and disposable worlds when the investigation no longer needs them.
