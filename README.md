# Custom Time Trials for BeamNG.Earth

Create time trials on any real-world road. Always wondered how fast you could 
really drive to your mate's house? Make it a timed sprint! How quick can you actually get around the block? Well turn it into a circuit for hot lapping! 

[BeamNG.Earth](https://github.com/TecnaGamer/BeamNG.Earth) streams real roads into BeamNG.drive; this mod lets you turn any of them into a timed route. Drop 
a start, some checkpoints and a finish from your car (or from the world map), 
then drive it against the clock and beat your best time.

Share your routes with other players: export one as JSON, or import someone else's to try their roads.

Have feedback or need help see our thread on the [BeamNG.Earth Discord](https://tinyurl.com/time-trial-discord).

## Requirements

- [BeamNG.drive](https://www.beamng.com/game/) (0.40 or later)
- [BeamNG.Earth](https://github.com/TecnaGamer/BeamNG.Earth) with modding API
  1.7 or later

## Features

- **Make routes in the game**: add checkpoints from your car, or from the GPS
  destination set on BeamNG.Earth's world map, and edit or move them later.
  Checkpoints added from the map get their height as you first drive by.
- **Sprints and circuits**: point to point, or hot laps of a loop until you
  stop.
- **Automatic barriers** (experimental, Gate routes): concrete barriers
  close off wrong turns and side roads, so it's clear which way to go.
- **Accurate timing**: a big stopwatch-style timer, splits at every
  checkpoint and deltas against your best.
- **Records**: every run is kept, and each route's Records page shows its
  best time and the car that set it, with a list of its latest runs.
- **Route maps**: your first clean run records the route's map and height
  graph, shown on the route's page and in a course map you can open while
  driving, with your car on it.
- **Help to get there**: navigate to a route's start with the GPS, or
  teleport straight to it; a compass points to the next checkpoint, and the
  GPS can guide you there too.
- **Share routes**: export a route as JSON (with or without its map) and
  import routes from other players, by pasting or from files.
- **Sorted route list**: by nearest, distance, last driven, name or type.
- Includes a few default routes to get you started (deletable).
- Docks to the left or right of the screen and can minimise when not needed.
- Distances in metric or imperial, following the game's own units setting.
- Optionally bind keys to Time Trial: abort run, Time Trial: restart and
  Time Trial: add checkpoint from vehicle under 
  Options › Controls › Bindings › Gameplay.

## Install

### In the game

1. Load BeamNG.Earth and open the **BeamNG.Earth** tab > **Add-ons** >
   **Add from GitHub**.
2. Paste this repository's address:
   `https://github.com/logicbox/earth-custom-time-trials`
3. Install it and turn it on.

### Manually

1. Download `earth-custom-time-trials.zip` from the
   [latest release](https://github.com/logicbox/earth-custom-time-trials/releases/latest).
2. Put the zip, as it is (don't unzip it), in the game's `mods` folder:
   - Windows: `%LOCALAPPDATA%\BeamNG\BeamNG.drive\current\mods`
   - Linux: `~/.local/share/BeamNG/BeamNG.drive/current/mods`
3. Start the game. Check the mod is enabled in the **Mod Manager**.

### Add the app

Load BeamNG.Earth, open System > **HUD Apps**, edit the **.Earth** layout,
click **Add app**, scroll down and add **Time Trials for BeamNG.Earth** to
your layout.

## How to get started

- Drive or teleport to the location your want your route to start.
- Press + in the Time Trial app.
- Select whether you want to use Simple or Gate (direction is important) style 
  checkpoints.
- Point your vehicle in your desired direction and press 'Add from car' this
  adds the start of your route.
- Drive your route (recommended) and continue to add points or use the map to 
  select a location then press 'Add from GPS'.
- On a sprint (point-to-point) the last point you place is the finish.
- If you want a circuit, the last point you place will loop back to the start. 
  This needs at least 3 points including the start.
- Give it a name and press Save.
- Then press the teleport button to get back to the start, this will place you 
  ready to go. Press Start to initiate a Time Trial!
- In order to generated height and map information, your first run will need be a
  mapping run of the route. Drive Carefully, a reset will abort.
- Then go for it! You can export the route via the edit page to share with 
  your friends.

## Credits

- [BeamNG.drive](https://www.beamng.com/game/) by BeamNG GmbH.
- [BeamNG.Earth](https://github.com/TecnaGamer/BeamNG.Earth) by TecnaGamer:
  the real-world roads, and the modding API this mod is built on. See its
  page for the credits for its map data.
- Icons from [Material Icons](https://fonts.google.com/icons) by Google,
  under the [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0)
  (home, settings, edit, close, navigation, pin drop, car and GPS).

<details>
<summary><strong>Development</strong></summary>

### Layout

- `mod/` is the mod itself, zipped as it is: `lua/` (the `earthTimeTrial` GE
  extension and its modules, and the default routes in
  `lua/ge/extensions/earthTimeTrial/routes/`), `ui/` (the UI app) and
  `scripts/` (loads the extension).
- `tests/` has plain Lua tests for the parts that don't need the game.
- `tools/build.py` builds the zip.
- `CHANGELOG.md` is what's new in each release.

### Build

```bash
python tools/build.py
```

```bash
python tools/build.py --install
```

The first builds `dist/earth-custom-time-trials.zip`; the second also copies it into
the game's `mods` folder. `--install` finds the game's user folder on its
own; pass `--mods-dir` or set `BEAMNG_USERFOLDER` if it can't. Add
`--unpack` to unzip it into `mods/unpacked/earth-custom-time-trials/`
instead (replacing what's there) and remove the zip.

The version stamped into the zip comes from git: the latest `vX.Y.Z` tag,
and how far past it the build is (`0.2.0-4-gabc1234`), or `0.0.0-dev` with
no tag. `--version 0.2.0` sets it.

A dev build (any version but a plain `X.Y.Z`) ties the barrier plans it
stores in routes to its own version, so each test build plans them again
without raising `barriers.PLANNER`; a release ignores them. Raise
`PLANNER` once, when preparing a release whose planner moves or adds
barriers. (Builds with the same version, such as `-dirty` ones or
`0.0.0-dev`, share their plans: clear a route's `barriers` to replan.)

To map routes for a release before it's out, set **Barrier Planner
Version** (Settings, Dev) to the release's `PLANNER`: the build then plans
and stores barriers as that release would (that version, no build), and
stands a stored plan of it instead of replanning. Blank goes back to plans
tied to the build.

### Test

```bash
luajit tests/run.lua
```

```bash
luajit tests/run.lua session
```

The first runs every spec; the second only those whose file name matches.
The specs use a busted-style subset, so `busted tests/` works too if you have
it (run from the repo root with `mod/lua/ge/extensions/?.lua` on the path).

CI (`.github/workflows/ci.yml`) runs the specs, syntax-checks the Lua and JS,
and uploads the built zip on every push.

</details>
