# Earth Time Trial: Design

Status: draft v1 (2026-11-19)
Owner: Will (`logicbox`)

## 1. What we're building

A BeamNG.drive mod that lets you set up a time trial on any real-world road
streamed by BeamNG.Earth, drive it against the clock, and try to beat your
best time.

The core loop:

1. **Make a route.** Drive somewhere and drop a start, some checkpoints, and a
   finish. Save it with a name.
2. **Run it.** Load the route, line up at the start, go. Pass every checkpoint
   in order. Stop the clock at the finish.
3. **Improve.** See your split at each checkpoint compared with your best run,
   and keep a personal-best table per route and per vehicle.

Anything beyond that loop (ghosts, online leaderboards, sharing) is later work
and is listed in section 10 so it does not shape v1 more than it should.

## 2. Goals and non-goals

### Goals for v1

- Works on the BeamNG.Earth map, anywhere on the planet it can stream.
- Point-to-point sprints and multi-lap circuits.
- Routes are created in-game, with no external tools.
- Routes are stored in real-world coordinates (latitude, longitude, altitude),
  so a route still works after the world is rebuilt, the cache is cleared, or
  the file is shared with someone else.
- Accurate timing that is not affected by frame rate, and that respects pause
  and slow motion.
- Clear on-screen feedback: next checkpoint marker, timer, splits, result.
- Local personal bests that survive a game restart.
- Fails safe: if BeamNG.Earth is missing or something goes wrong, the mod
  shows a message and does nothing, and never breaks the game.

### Non-goals

- Multiplayer (BeamMP) racing.
- Online leaderboards or any server of our own.
- AI opponents.
- Support for maps other than BeamNG.Earth. The design keeps this possible
  (section 5.2), but we won't test it.

## 3. Background: what BeamNG.Earth gives us

BeamNG.Earth is a separate open-source mod. Its launcher starts a local world
server that streams terrain, imagery, roads and buildings around the player
from OpenStreetMap, Overture, lidar and satellite data. What matters for us:

| Property | Consequence for this mod |
| --- | --- |
| The world streams in around the car and is cached; far-away areas may not exist yet. | Checkpoints can't be static objects placed in a level file. We create them at runtime and only care about the ones near the car. |
| It uses a **floating origin** that moves with the player. | A checkpoint's in-game position changes whenever the origin shifts. We must store real-world coordinates and convert to game coordinates when needed, and we must not mistake an origin shift for the car teleporting. |
| Coordinates are WGS84 (lat/lon) under the hood. | Our route format uses WGS84 too. |
| It builds BeamNG's AI road graph from real roads. | Later, we can snap checkpoints to roads and draw the route line on the minimap using stock tools. |
| It has a world map (M key) with search, GPS routing and teleport. | We read the GPS destination for **Add from GPS**, and can set it to guide the player to a route's start. |
| It has a public modding API, `beamngEarth_api` ([ADDONS.md](https://github.com/TecnaGamer/BeamNG.Earth/blob/main/docs/ADDONS.md)). | All our BeamNG.Earth access goes through it. Section 3.1 lists what we use. |
| It has an in-game **Add-ons** page that installs mods from GitHub releases. | Once it works, the mod can be listed there. That needs the game folders (`lua/`, `ui/`, `scripts/`) at the top of the release zip. |

### 3.1 The parts of `beamngEarth_api` we use

The API is a GE extension other mods find with `rawget(_G, 'beamngEarth_api')`.
It's at version 1.8 now. Fields only change with a new major version, and
additions are announced through `has(name)`. We need **1.7 or later** for
`toGame`/`toGeo` (1.6) and the rebase event (1.7).

| API | What we use it for |
| --- | --- |
| `version()`, `has(name)` | Check on load. If the API is missing, not major version 1, or older than 1.7, show a message and stay idle. |
| `ready()`, `inWorld()` | Only detect gate crossings while the world is loaded around the player and no teleport is under way. |
| `pose()` | The car's `lat`, `lon`, `alt` (metres above the WGS84 ellipsoid) and `heading` (degrees from true north) for **Add from car**. |
| `toGame(lat, lon, h)`, `toGeo(x, y, z)` | Convert between route coordinates and game coordinates in the current frame. |
| `onBeamNGEarthRebased` hook, `rebasing()` | Know when the floating origin moved (`purpose` is `'rebase'` when driving on, `'teleport'` for a teleport), and skip the frames in between. |
| `onBeamNGEarthTeleported` hook | Cancel a run in progress. |
| `gps()` | The GPS destination's `lat`/`lon` for **Add from GPS**. |
| `gpsRoute()` | The planned route's points, used to give a GPS gate a heading. |
| `gpsSet(lat, lon, name)` | **Navigate to start**: set the route's start as the GPS destination. |
| `teleport(lat, lon, name)` | **Teleport to start**, followed by `onBeamNGEarthWorldReady` before staging. |
| `notify(text, seconds)` | Short on-screen messages (run cancelled, route saved). |

Things we might use later: `gpsSetRoute` (up to 11 waypoints) to show a whole
route on the GPS, `speedLimit()` and `weather()` for run conditions, and
`addonOptions(id)` to keep our settings on the Add-ons page.

## 4. Player experience

### 4.1 HUD

A UI app with:

- running time (mm:ss.mmm)
- current lap / total laps for circuits
- checkpoint `n / N`
- last split and delta to personal best
- distance to next gate
- create new route button
- load route button / list of recent routes

In-world: the next gate drawn as two posts and a banner between them, plus a
faint outline of the gate after it.

### 4.2 Making a route

1. Press **New route** in the Time Trial app.
2. An overlay centred on the screen holds the route creation UI. Add gates
   with either button:
   - **Add from car**: a gate at the car's current position and heading.
   - **Add from GPS**: a gate at the GPS position currently set on the
     BeamNG.Earth world map (M key), so gates can be placed without driving
     there.

   The first gate is the start. Each later gate is a checkpoint.
3. Name the route and press **Save**.
   - By default the route is a sprint, and the last gate is the finish.
   - Tick **Make a circuit** and the start gate doubles as the finish line,
     with a lap count to pick.

Each gate gets a default width of 12 m, which the player can change per gate
before saving. Undo removes the last gate.

A GPS point (`api.gps()`) only has a latitude and longitude. For a heading,
we use the direction of the last stretch of the planned route
(`api.gpsRoute().points`), which arrives along the road. If there's no route,
the gate faces along the line from the previous gate. Altitude comes from the
terrain height at that point once it has streamed in. Until then the gate is
marked as needing a height, and gets one the first time the car comes near.

### 4.3 Running a route

1. Open the app, pick a route from the list (sorted by distance from you).
2. If you're far from the start, the app says how far and in which direction,
   and offers **Navigate to start** (sets the BeamNG.Earth GPS) or
   **Teleport to start** (BeamNG.Earth's own teleport).
3. Drive into the start box. The car is held in **staged** state: a
   3-2-1-GO countdown starts once the car is in the box and nearly stopped.
   Leaving the box early cancels the countdown (false start).
4. The clock runs from GO. A marker shows the next gate, and a small arrow
   points to it when it's off screen.
5. Each gate passed shows the split and the delta to your best (green for
   ahead, red for behind).
6. At the finish: total time, whether it's a personal best, and a splits
   table. Press a key to restart, or close.

A run is **cancelled** (no time saved) if the player resets or recovers the
vehicle, switches vehicles, teleports, or presses the abort key. In v1 we
keep this strict and simple. A "recovery adds a penalty" option can come
later.

Missing a gate does not cancel the run. The next-gate marker keeps pointing
back to it, and later gates don't count until it's passed.

## 5. Architecture

### 5.1 Pieces

```
┌──────────────────────── BeamNG.drive ─────────────────────────┐
│                                                                │
│  UI app (ui/modules/apps/EarthTimeTrial)                       │
│    route list, recorder controls, HUD, results                 │
│         ▲  guihooks events          │  bngApi calls            │
│         │                           ▼                          │
│  GE extension: earthTimeTrial (lua/ge/extensions/)             │
│    ├── routeStore     load/save routes and best times (JSON)   │
│    ├── recorder       turn button presses into gates           │
│    ├── session        state machine and timing                 │
│    ├── gateDetector   segment-vs-gate crossing tests           │
│    ├── renderer       draws gates with debugDrawer             │
│    └── geo            WGS84 <-> game coordinates (adapter)     │
│                             │                                  │
│                             ▼                                  │
│  BeamNG.Earth (separate mod): beamngEarth_api v1.7+            │
└────────────────────────────────────────────────────────────────┘
```

All game logic lives in one Game Engine (GE) Lua extension with internal
modules. The UI is a thin view: it sends commands and shows the state it is
told. No vehicle-side Lua is needed for v1, since GE Lua can read the player
vehicle's position, velocity and direction each frame.

### 5.2 The `geo` adapter

Everything outside `geo` works in two kinds of coordinates:

- **Route coordinates**: WGS84 latitude, longitude, altitude in metres, and a
  heading in degrees from true north. Used for storage.
- **Game coordinates**: BeamNG `vec3` in the current frame. Used for drawing
  and crossing tests.

`geo` exposes:

```lua
geo.isAvailable()                 -- API present, version 1, minor >= 7
geo.ready()                       -- api.ready() and not api.rebasing()
geo.toGame(lat, lon, alt) -> vec3 -- api.toGame
geo.toGeo(vec3) -> lat, lon, alt  -- api.toGeo
geo.headingToGame(deg) -> vec3    -- unit direction in game space
geo.originEpoch() -> integer      -- bumped by onBeamNGEarthRebased
```

`geo` is a thin wrapper over `beamngEarth_api` (section 3.1), so we don't need
our own map projection. `originEpoch` lets the session cache game positions of
nearby gates and recompute them only when the origin moves. The API's own
advice is to convert again after every rebase, not to keep game coordinates.

`headingToGame` converts a compass heading by converting two points (the gate
and a point 10 m along the heading) and taking the direction between them.
That accounts for the small angle between true north and the game's north far
from the origin.

Keeping `geo` as the only file that talks to BeamNG.Earth means a second
adapter for normal BeamNG maps, where route coordinates are just level
coordinates, would make the rest of the mod work on any map.

### 5.3 Data files

Stored under the user folder so they survive mod updates:

```
<userfolder>/settings/earthTimeTrial/
  routes/<routeId>.json
  times/<routeId>.json
```

Route file:

```json
{
  "format": 1,
  "id": "3f1c9a2e",
  "name": "Col de Turini descent",
  "type": "sprint",
  "laps": 1,
  "createdAt": "2026-11-19T16:00:00Z",
  "createdWith": { "mod": "0.1.0", "game": "0.40.x", "earth": "x.y" },
  "gates": [
    { "lat": 43.9772, "lon": 7.3895, "alt": 1607.0, "heading": 152.0, "width": 12.0 },
    { "lat": 43.9701, "lon": 7.3934, "alt": 1520.4, "heading": 201.5, "width": 12.0 }
  ]
}
```

- `id` is random, so renaming doesn't break best times.
- Gate 0 is the start. For a sprint the last gate is the finish. For a circuit
  gate 0 is also the finish line and the lap count comes from `laps`.
- `format` lets us migrate old files later.

Times file:

```json
{
  "format": 1,
  "routeId": "3f1c9a2e",
  "best": {
    "<vehicle model>": {
      "total": 182.437,
      "splits": [31.20, 77.91, 140.03, 182.437],
      "date": "2026-11-19T16:20:00Z",
      "config": "vehicles/sunburst2/rally.pc"
    }
  },
  "history": [ { "vehicle": "...", "total": 190.112, "date": "..." } ]
}
```

Bests are per vehicle model, since comparing a pickup with a race car isn't
useful. History is capped (last 50 runs) so the file stays small.

## 6. Core logic

### 6.1 Session state machine

```
            load route
  IDLE ───────────────────▶ APPROACH ──(in start box)──▶ STAGED
   ▲                            ▲                         │ │
   │                            └──(left box early)───────┘ │
   │                                                        │ countdown done
   │                                                        ▼
   │◀──────(close/abort)──── FINISHED ◀──(last gate)──── RUNNING
   │                                                        │
   └──────────────(reset, teleport, vehicle change)─── CANCELLED
```

- **APPROACH**: start gate drawn; HUD shows distance and direction to it.
- **STAGED**: car in the start box and speed under 1 m/s. Countdown runs.
- **RUNNING**: clock runs; we test gate crossings every frame.
- **FINISHED**: write results if valid; show summary; offer restart.
- **CANCELLED**: show why; go back to APPROACH for the same route.

### 6.2 Timing

- Advance the clock with the simulation time step from the GE update hook,
  not wall-clock time. That way pausing stops the clock and slow motion
  doesn't give a better time.
- When a crossing is detected between two frames, interpolate the exact time
  using where on the segment the crossing happened. At 200 km/h and 60 fps the
  car moves about 1 m per frame, so without this our times would be off by up
  to ~17 ms.
- Show times to the millisecond, store full precision.

### 6.3 Gate crossing

A gate is a line segment of `width` centred on its point, at right angles to
its heading, with a height tolerance of ±5 m (roads on lidar terrain aren't
always where you expect).

Each frame we take the car's reference point (the vehicle's centre) last frame
`p0` and this frame `p1`, and count a crossing when:

1. the segment `p0 → p1` crosses the gate line in the horizontal plane,
2. the crossing is between the two posts,
3. the car is moving in the gate's direction (dot product with heading > 0),
4. the height at the crossing is within the tolerance.

This handles high speed and low frame rates, which a "within radius of a
point" check doesn't, and it stops a player from triggering a gate by driving
past it the wrong way.

Only the next expected gate is tested.

### 6.4 Origin shifts and teleports

BeamNG.Earth tells us about both, so we don't have to guess from how far the
car jumped:

- While `api.rebasing()` is true, skip the crossing test and keep `p0` as it
  is. During those frames the vehicles are already in the new frame but the
  API's conversions are still in the old one.
- On `onBeamNGEarthRebased` with `purpose = 'rebase'`, bump `originEpoch`,
  recompute the game positions of cached gates, and convert `p0` to the new
  frame (via `toGeo` before, `toGame` after). The run carries on.
- On `onBeamNGEarthRebased` with any other `purpose`, or on
  `onBeamNGEarthTeleported`, cancel the run.
- Also cancel on the game's vehicle reset/recovery and vehicle-switch hooks.
- As a backstop, if the car moves more than `max(50 m, speed × dt × 3)` in one
  frame with no rebase in progress, cancel the run.

### 6.5 Drawing gates

Use the GE `debugDrawer` (posts as cylinders, banner as a thin box or text)
each frame for the next gate and the one after. Redrawing every frame means
origin shifts and streaming never leave stale objects behind, and there is no
cleanup to get wrong. If it looks too much like a debug tool, v2 can spawn
real objects.

Gates are only drawn within 2 km of the car. Beyond that the HUD arrow is
enough.

## 7. Settings

Kept in the app and saved alongside routes:

- default gate width (12 m)
- countdown on/off and length (3 s)
- key bindings (abort, restart)
- show next-but-one gate (on)
- units (km/h / mph, m / ft)

## 8. Project layout

```
earth-time-trial/
  docs/DESIGN.md
  mod/                                  # zipped into earthTimeTrial.zip
    lua/ge/extensions/earthTimeTrial.lua
    lua/ge/extensions/earthTimeTrial/
      geo.lua  routeStore.lua  recorder.lua
      session.lua  gateDetector.lua  renderer.lua
    ui/modules/apps/EarthTimeTrial/
      app.html  app.js  app.css  app.json
    scripts/earthTimeTrial/modScript.lua   # loads the extension
    lua/ge/extensions/core/input/actions/earthTimeTrial.json
  tests/                                # plain Lua, run outside the game
    gateDetector_spec.lua
    session_spec.lua
    geo_spec.lua
  tools/
    build.py                            # zips mod/ into dist/
```

`gateDetector`, `session` and the pure-math parts of `geo` don't touch any
game API, so we can unit test them with plain Lua (busted, or a tiny runner)
on CI. Only `renderer`, the UI and the `geo` adapter itself need the game to
test.

The build is a Python script (`tools/build.py`, standard library only) so it
runs the same on Windows and Linux. It zips `mod/` into
`dist/earthTimeTrial.zip` with the game folders (`lua/`, `ui/`, `scripts/`) at
the top of the zip, as the BeamNG.Earth Add-ons page requires. It also stamps
the mod version into the zip. With `--install` it copies the zip into the
game's `mods` folder for quick testing.


## 9. Milestones

**M0: Spikes.** Check S1 to S5 in game, update this doc.

**M1: First working version.** The whole core loop, playable end to end:
- route creation overlay with **Add from car** and **Add from GPS**, undo,
  per-gate width, and **Save** with **Make a circuit**
- route list sorted by distance, with load, rename and delete
- **Navigate to start** and **Teleport to start**
- running sprints and circuits: start box, countdown, gates drawn, crossing
  detection, timer and lap count in the HUD
- splits, result screen, and personal bests per vehicle saved to disk
- cancel rules (reset, recovery, vehicle switch, teleport) and rebase handling

**M2: Polished v1.**
- live split deltas against your best (green/red)
- off-screen arrow to the next gate
- settings (countdown, units, key bindings for abort/restart)
- run history and a splits table per route
- packaged zip with install steps

**M3: Later (not committed).**
- Ghost car recording.
- Share routes by copying a small JSON file or a code.
- Snap gates to the road using the AI road graph; draw the route on the
  minimap.
- Import routes from GPX or a list of coordinates.
- Penalty mode for recoveries instead of cancelling.