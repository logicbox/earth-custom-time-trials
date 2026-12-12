# Research notes: BeamNG.drive and BeamNG.Earth

What we've found out while building the mod that isn't in DESIGN.md: how
the game and BeamNG.Earth actually behave, which calls work, and what didn't
work. Each item says where it comes from:

- **[game]**: checked in BeamNG.drive 0.40.x while testing the mod.
- **[source]**: read in source code or docs (links at the end), not yet
  confirmed in game.
- **[guess]**: a likely explanation we haven't confirmed.

The contents below list every section; keep them up to date when a section
is added, renamed or removed.

## Contents

- [BeamNG.Earth](#beamngearth)
  - [Its public API (beamngEarth_api)](#its-public-api-beamngearth_api)
  - [How it places the car](#how-it-places-the-car)
  - [The floating origin](#the-floating-origin)
  - [Add-ons page](#add-ons-page)
- [BeamNG.drive](#beamngdrive)
  - [Ground height](#ground-height)
  - [The road graph (map)](#the-road-graph-map)
  - [The route map](#the-route-map)
  - [Vehicles](#vehicles)
  - [The camera](#the-camera)
  - [Props](#props)
  - [Drawing (debugDrawer)](#drawing-debugdrawer)
  - [Race markers](#race-markers)
  - [The minimap](#the-minimap)
  - [Fonts](#fonts)
  - [Sounds](#sounds)
  - [UI apps (AngularJS)](#ui-apps-angularjs)
  - [Input actions (key bindings)](#input-actions-key-bindings)
  - [Points of interest: the big map and nearby activities (not implemented)](#points-of-interest-the-big-map-and-nearby-activities-not-implemented)
  - [Files](#files)
  - [Reloading during development](#reloading-during-development)
- [Sources](#sources)

## BeamNG.Earth

### Its public API (`beamngEarth_api`)

The full reference is BeamNG.Earth's `docs/ADDONS.md`. Points that matter to
us, beyond the table in DESIGN.md section 3.1:

- **[source]** Version 1.13 in BeamNG.Earth 1.11.0-beta (1.8 earlier).
  Features announced through `has(name)`: `pose`, `place`, `teleport`, `gps`,
  `notify`, `events`, `options` (1.1), `gpsRoute` (1.2), `inTunnel`,
  `weather` (1.3), `places`, `buildings` (1.4), `speedLimit` (1.5),
  `routeGeometry`, `transform` (1.6), `routeSteps`, `rebase` (1.7),
  `cachedPlaces` (1.8), `contentChanged`, `loadedBuildings`, `towns`,
  `collisionReady` (1.12), `groundHeight`, `frameChange` (1.13). Fields change
  only with a new major version.
- **[source]** `pose()` is `{lat, lon, alt, heading, speed, ve, vn, vu,
  camera, x, y, z, anchorLat, anchorLon}`. `heading` is degrees clockwise
  from true north (nil with no car); `camera` is true when the free camera
  stands in for a car; `x, y, z` are game coordinates: metres east, north and
  up of the current anchor. `ve, vn, vu` are true-north velocities, which
  differ from the game frame by up to about a degree far from the origin.
- **[source]** `gps()` is `{lat, lon, name, remaining, eta, planning,
  waypoints, legs, off, routeVersion, queue}`. `planning` is true while a
  route is being worked out; `routeVersion` changes with every new plan.
- **[source]** Since BeamNG.Earth 1.11.0-beta (`queue`) the maps can set
  stops: a queue of plain destinations, driven to one after another
  (`gps.lua`'s `setQueue`). `lat, lon` is still the last stop, and the stops
  ahead are `waypoints`. While `queue` is true, `remaining`, `eta`, `off` and
  `gpsRoute()` are to `waypoints[1]`, the next stop, not to `lat, lon`. So our
  road snap's fallback (the route's last point near the destination) finds
  nothing then and leaves the checkpoint where the destination is. A route
  set with `gpsSetRoute` has `queue` false, and `gpsSet` clears any stops.
- **[source]** `gpsRoute()` (1.6) is `{version, points = {{lat, lon}, ...},
  dist, dur, elev, legs, steps}`. `steps` (1.7) are OSRM maneuvers: `type`
  (`depart`, `turn`, `arrive`, ...), `modifier`, `name`, `location`,
  `distance`, `duration`, `offset`, `leg`, `exit`, `bearingBefore`,
  `bearingAfter`, `lanes` and more.
- **[source]** `gpsSetRoute(points)` sets up to 11 waypoints; `gpsClear()`
  removes the destination.
- **[source]** `teleport(lat, lon, name)` takes **no heading**. Internally
  BeamNG.Earth's `teleportTo` does take one, but only uses it for "where you
  left off"; add-ons are told not to call internals.
- **[source]** Events, as game hooks or `api.on`: `onBeamNGEarthWorldReady`
  (after the level loads and after each teleport), `onBeamNGEarthTeleported`,
  `onBeamNGEarthRouteArrived`, `onBeamNGEarthWaypointReached`,
  `onBeamNGEarthRebased` (`purpose` is `'rebase'`, `'teleport'` or another of
  the mod's moves), `onBeamNGEarthAddonOptions`.
- **[source]** Also there, unused so far: `inTunnel()`, `weather()`,
  `speedLimit()` (posted limit and unit), `places()` / `buildings()` (Overture
  data round a point), `addonOptions(id)` (settings on the Add-ons page).

### How it places the car

- **[source]** After a teleport BeamNG.Earth sets the car down with
  `spawn.safeTeleport(veh, vec3(x, y, z), quatFromDir(dir, vec3(0, 0, 1)),
  nil, nil, false, nil, true)`, which resets the vehicle, drops its bounding
  box onto the ground and zeroes its speed (`beamngEarth/core.lua`,
  `placePlayer`). It may set the car down a second time (`floorCheck`),
  keeping the car's heading.
- **[game]** The same call, from our mod, turns the car to a direction where
  it stands: `quatFromDir` with the car's forward direction is the right way
  round.
- **[source]** Teleports snap the world's anchor to a grid
  (`SNAP_TELEPORTS`), so a place visited again loads from the server's cache.

### The floating origin

- **[source]** The game's origin moves with the player, so game coordinates
  go stale at every rebase; convert again from lat/lon.
- **[game]** Anything worked out in game coordinates (the barriers' places)
  can be carried across a rebase by moving it as far as a point converted
  again from lat/lon moved (a checkpoint).
- **[guess]** Because the car is always near the game's origin, right after a
  teleport the game's road graph still holds the old place's roads, around
  the same coordinates, so they can look as if they're under the car. Wait
  for the graph to be rebuilt (`map.getMap().buildSerial` changes).

### Add-ons page

- **[source]** Since BeamNG.Earth 1.9.0 the add-on list is `addons.json` in
  the BeamNG.Earth-data repository; an entry names the release, `minEarth`
  and so on. The release zip must have the game folders (`lua/`, `ui/`,
  `scripts/`) at its top level.

## BeamNG.drive

### Ground height

- **[game]** `be:getSurfaceHeightBelow(vec3(x, y, z))` finds BeamNG.Earth's
  terrain and roads.
- **[game]** If the search starts below the surface it finds nothing usable
  and returns the flat game floor, which converts to an altitude of about
  0 m (0.09 m and 0.27 m in our test). Always start just above the car.

### The road graph (`map`)

- **[source]** `map.findClosestRoad(pos, searchRadius)` returns the two node
  ids of the nearest road segment and the distance to its centre line (200 m
  search by default).
- **[source]** `map.findBestRoad(pos, dir)` prefers the segment most aligned
  with a direction.
- **[source]** `map.getMap()` is `{nodes, nodeAliases, buildSerial}`; a node
  has `pos`, `radius` (half the road's width) and `links`.
- **[source]** `map.getNodeLinkCount(id)`: more than 2 means a junction.
- **[source]** `map.getPath(from, to, cutOffDrivability, dirMult, ...)` is
  the shortest path as node ids (`{}` if none); `dirMult` penalises going the
  wrong way up one-way roads. Also `getPointToPointPath`.
- **[source]** The `onNavgraphReloaded` hook fires when the graph is
  rebuilt.
- **[source]** BeamNG.Earth's navgraph puts a point on the road the same
  way we do for `roadSnapGps`: `findClosestRoad`'s segment, the point
  projected onto it in the plane. The segment's nodes have the road's centre
  and `radius` (half its width), not its lanes. An earlier branch of this mod
  (`claude/great-turing-bfc6zi`, "Snap new course points to the road centre
  line") did it for driven points too, within 30 m, and used the GPS route's
  last point (OSRM's, on the road) for a destination whose roads hadn't
  loaded, within 150 m. Not yet tried in game in this version.
- **[game]** Facing along the road from the graph worked, but at a crossroads
  the direction is ambiguous.
- **[game]** Taking the direction from BeamNG.Earth's GPS route (the
  `depart` step's `bearingAfter`) usually faced the wrong way. We didn't find
  out why; the saved start heading replaced both approaches.
- **[game]** In BeamNG.Earth's graph each link is listed at one end only:
  node A's `links` has B, but B's doesn't have A. To count a node's roads or
  find its neighbours, gather the links both ways first.
- **[game]** BeamNG.Earth's graph only holds the roads round the car: about
  1,100 nodes, some 500 m across in Los Angeles. Further off it thins out: a
  crossroads 530 m away showed as a T (a road missing), and past about
  650 m there were often no roads at all. Plans made from the roads near
  the car are the ones to trust.
- **[game]** Streets don't always share a node where they cross, and one
  piece can run hundreds of metres. A junction's roads are found more
  reliably by shape (where the pieces near it cross a circle round it) than
  by following links.
- **[game]** A node's `radius` at a big junction can be 10 m or more (11.6 m
  in Los Angeles), so a junction's roads start well out from its node.
- **[game]** The nodes' heights are the road's. A few metres off it, past
  the kerb, the ground was up to 0.8 m higher or 0.6 m lower.
- **[game]** Bucketing the whole graph into a 50 m grid for searching took
  2 to 10 ms for about 1,100 nodes.
- **[game]** A junction's node needn't be at a bend's apex: on a hairpin in
  the Hollywood Hills it sat on one side of the apex, and the roads reached
  it in several short pieces, the nearest piece where they crossed 18 m out
  still about 14 m from it. Follow a road inwards piece by piece to see
  whether it leads to the junction.
- **[game]** A side road's first piece can start on the main road's centre
  line and leave it at a shallow angle (about 55° at Bushey, near London).
  It only clears the main road several metres further out than a road
  meeting it square, so a point a fixed distance from the junction along it
  can still be in the main road.
- **[game]** A road can run alongside a bend, on its outside, and only join
  the road further on at a shallow angle. Near the bend it isn't a junction,
  though it crosses the circle round it.
- **[game]** A big, wide junction (several lanes each way, a checkpoint
  11 m wide across it) is several nodes with three or more roads, within
  about 30 m of each other, joined by short pieces. Taking each for a
  junction of its own gave rows on the route's line, rows on top of each
  other and a row past the turn.
- **[guess]** Better for such a junction: one long row square to the way
  the route arrives, straight ahead past the turn, as wide as the road
  surface there (found by testing points across against the graph's pieces
  and their half widths). Not yet confirmed in game.
- **[game]** The game can drop a node from the graph while a search grid
  made earlier still lists it: look a node up again before using it.
- **[game]** Opening a route near a junction, the graph round it was still
  filling in for several seconds: a row planned at once came out 5 barriers
  wide, and 6 five seconds later. Something worked out from the roads as
  soon as they appear can change as they finish loading.
- **[game]** In BeamNG.Earth's graph a link's value (`nodes[a].links[b]`)
  is a table: `oneWay` (boolean), `inNode` and `outNode` (the node ids at
  its two ends; a one-way link runs from `inNode` to `outNode`), `lanes`
  (such as `'++'` or `'+++'`), `speedLimit` and sometimes `posted` (m/s),
  `drivability`, `rough`, `rumble`, and `inRadius` / `outRadius`. Node ids
  are strings (such as `'n91b46877ea10'`); nodes have no other fields than
  `pos`, `radius` and `links`.
- **[game]** A roundabout is a closed loop of one-way links. One in
  England was 176 m round, a ring of 21 nodes going
  clockwise, its sharpest bend at a node 36°; another was 97 m round, 21
  nodes, 27°.
- **[game]** Each road off that roundabout was two one-way carriageways,
  joining the ring at separate nodes a few metres apart. Where the two
  meet further out, they and the ring make longer one-way loops (218 and
  231 m) with fewer nodes than the ring itself, each with a U-turn of 100°
  to 157° at a node. To find the ring, take the shortest loop by length, not
  by nodes, and the shorter of loops that share roads.
- **[game]** One-way streets round a town-centre block can look like a
  roundabout (Potters Bar, near London): a loop of one-way links about 436 m
  round, round enough by area for its length (a triangle is), and with its
  corners split over several nodes, none bending past 60°. What gives it
  away is where it bends: a roundabout bends all the way round, a block only
  at its corners. Each of the roundabouts nearby bent at least 15° in every
  eighth of its length (a circle bends 45°), with each node's bend shared
  over up to 10 m either side; the longer loops through their arms didn't.
- **[game]** Links' `drivability` seen: 1, 0.9, 0.8 and 0.4 (San
  Francisco, Campania; what sets each isn't known), and 0.2 on a dirt track off a made road near
  Vesuvius, the road itself 0.9. There the made road bent back about 118°
  while the route went on onto the track, so by angle alone the made road
  looked like a road off, not the way a driver would run on: a sharp drop in
  drivability marks the turn instead.
- **[game]** A road can bend through a junction node, with a side road off
  it (San Francisco): the roads in and out of the node within about 45° of
  straight through it. Read as the head of a T, it got a row straight ahead,
  past the side road's mouth, blocking nothing; the side road off the
  outside of the bend is the one to block.
- **[game]** A route that crosses itself (a figure of eight in San
  Francisco) can share a stretch of road through a busy junction on both
  passes. Barriers planned for one pass then block the other.

### The route map

What the mod's own route map (`trace.lua`: the line a route's first clean
run drove) is like, for finding a route's turns.

- **[guess]** Simplifying to 2 m (since the route-map change from 4 m)
  should keep a turn at a junction that 4 m smoothed into the bends either
  side of it. Not yet confirmed in game.
- **[game]** Simplified to 4 m, the line keeps the corners of the roads. A
  corner driven round shows as two or three bends 10 to 20 m apart, and a
  long bend on a winding road as bends 30 to 40 m apart. Added up, they
  give the turn: 61° at a corner where single bends measured 37° and 46°.
- **[game]** A circuit's map starts and ends at the start line, so a turn
  there is cut in two between its last stretch and its first. Read it as a
  loop to see it.
- **[game]** The line is the car's, not the road's centre: it cuts corners,
  and where its straight stretches before and after a rounded bend meet can
  be well off the road. The point of the line nearest that is on the road.
- **[game]** In game coordinates the line matched the road graph to within a
  few metres. Converted with one fixed scale from a point 15 km away, it was
  off by about 10 m; convert near where it's used.

### Vehicles

- **[source]** The route map's points are converted to game coordinates
  with no altitude (`geo.toGame(lat, lon, 0)`), so their height means
  nothing: take heights from the road graph's nodes. A row that took its
  height from a turn of the map stood about 130 m underground, out of sight.
- **[game]** `veh:getSpawnWorldOOBB()` gives the car's bounding box:
  `getCenter()`, `getHalfExtents()`, `getAxis(i)`. The axes aren't
  necessarily numbered forward/right/up, so project them onto the car's
  forward and right directions. The box is a little bigger than the car
  itself.
- **[source]** `getInitialLength()`, `getInitialWidth()` and
  `getInitialHeight()` also exist; `veh:getDirectionVector()` is forward.
- **[source]** `veh.partConfig` is the path of the config the car was
  spawned from (`vehicles/bastion/sport_gt_A.pc`), and isn't a `.pc` path
  when parts were changed and not saved.
- **[source]** `core_vehicles.getVehicleDetails(vehId)` returns:
  - `current`: `{key, pc_file, position, color, config_key}`;
  - `model`: includes `Name` and `Brand`;
  - `configs`: includes `Configuration` and `Name`, which is model name plus
    configuration, e.g. "Bastion Sport GT (A)".

  Config keys are only unique within a model.
- **[source]** `spawn.safeTeleport` resets the vehicle, so it fires
  `onVehicleResetted`.
- **[source]** The vehicle controller's `setFreeze` "enables the transmission
  lock"; the wiki says that during a scenario countdown the drivetrain is
  held so the car can't move forward or back even with throttle and brake,
  while most other actions still work. We use `controller.setFreeze(1)` /
  `(0)` (queued on the vehicle) to hold the car from Start to GO.
  **[guess]** a vehicle reset clears it, so it's set again after our own
  placement's reset. Not yet checked in game.

- **[source]** A vehicle's controls are in its `electrics.values` as
  `<control>_input` (`vehicle/input.lua` writes each input there):
  `throttle_input`, `brake_input`, `steering_input`, `clutch_input`,
  `parkingbrake_input`; the gear as `gearIndex`. The GE side reads them by
  queueing vehicle Lua that calls back with `obj:queueGameEngineLua`.
  `controller.setFreeze(1)` holds the car still and inputs still register.
- **[source]** Changing the player's car (as the vehicle selector does):
  `core_vehicles.replaceVehicle(model, { config = config })`, the config
  name alone (`sport_gt_A`) or a `.pc` path; `prepareConfigData` turns a
  bare name into `/vehicles/<model>/<config>.pc`. It rebuilds the car in
  place: the same object id, near where it was (`cling`), entered again if
  it was the player's. So it's not `onVehicleSwitched` (though entering it
  again may fire that with the same id): it hooks `onVehicleReplaced(vehId)`
  straight away, then `onVehicleSpawned(vehId, veh)` once the new car has
  spawned. A config that's gone (a removed mod car, a deleted config) falls
  back to the model's default, so check `FS:fileExists('/vehicles/...pc')`
  first. `spawnNewVehicle` spawns another car instead of replacing.
- **[source]** The game's loading icon (a large clock on a dark background
  over the screen): `guihooks.trigger('app:waiting', true)`, then `false`
  to remove it; its traffic spawner shows it while the cars spawn. We show it
  for the car changeover. **[game]** The UI draws it a while after it's
  asked: replacing the car two frames later, the game froze for the spawn
  first and the icon came after, so we wait 0.5 s.
- **[game]** A car replaced in place (`replaceVehicle`) fires neither
  `onVehicleSpawned` nor `onVehicleMapmgrUpdate` (the GE hook the vehicle
  Lua's `mapmgr` queues once it has the road map, which the traffic spawner
  waits on): waiting on them, the icon stayed up until our 15 s fallback.
- **[game]** Instead we ask the car: a command queued on it
  (`veh:queueLuaCommand`) runs once its vehicle Lua is running, and calls
  back with `obj:queueGameEngineLua`. Before replacing, the old car's
  vehicle Lua gets a global set, and the pings only answer without it, so
  the first answer comes from the new car: a replaced car's vehicle Lua is a
  new state. It answered about 0.3 s after `replaceVehicle`.

### The camera

- **[source]** The game's `commands` module (`ge/server/commands.lua`) is
  what the camera key uses: `commands.isFreeCamera()` (the active camera is
  `free`), `commands.setFreeCamera()` (the free camera where the view is
  now) and `commands.setGameCamera()` (back to the car's own camera).
  `commands.toggleCamera()` does the same plus a "free camera" message and
  the `onCameraToggled` hook (`{cameraType = 'FreeCam' | 'GameCam'}`), which
  the mod fires itself when it switches.
- **[source]** To put the free camera somewhere: `commands.setFreeCamera()`,
  then `core_camera.setPosRot(0, x, y, z, rx, ry, rz, rw)` (the big map's
  exit does the same), with the rotation from `quatFromDir(dir, up)`, `dir`
  from the camera to what it should look at.
- **[source]** A mod can add a camera mode: a file in
  `lua/ge/extensions/core/cameraModes/` returning a constructor, which
  `core_camera` finds by listing that folder (the list is reloaded when a
  file there is added). One with `isGlobal = true` exists once, without a
  car, and is switched to with `core_camera.setGlobalCameraByName(name,
  withTransition, customData)` (passing `customData` to its
  `setCustomData`); `commands.setGameCamera()` (`setGlobalCameraByName(nil)`)
  leaves it. Its `update(data)` reads `MoveManager` (`yawRelative`,
  `pitchRelative`, `yawLeft`/`yawRight`, `pitchUp`/`pitchDown`, `left`/`right`,
  `forward`/`backward`, `zoomIn`/`zoomOut`) and sets `data.res.pos`, `rot`
  and `fov`. The rally editor's `pacenoteOrbit` orbits a fixed point this way.
- **[source]** With a car, BeamNG.Earth's `pose()` stays the car's while
  the free camera is on (`camera` is false), and its world keeps following
  the car; `camera` is true only with no car (or in a map view frame).
- **[source]** Slow motion: `simTimeAuthority.setInstant(speed)` (1 normal,
  0.25 a quarter; `set` eases to it instead), `simTimeAuthority.get()` the
  speed asked for. The game's crash camera (`freeroam/crashCamMode.lua`)
  keeps the speed it found, drops to 0.15 with the UI hidden
  (`ui_visibility`) and its own camera, then puts them back. A sprint's
  finish does the same at 0.25 (from the line, through its side-on shot). `onUpdate`'s real-time dt still runs
  at full speed. Not yet checked in game.

### Props

- **[source]** The Metal Ramp is a vehicle, jbeam `metal_ramp` (listed in
  `util/precompileVehicles.lua`; the "A Run For Life" mission places it from
  a pool of prop vehicles and tells it apart by `veh.jbeam`). So it's spawned
  like any vehicle: `core_vehicles.spawnNewVehicle('metal_ramp', {pos, rot,
  autoEnterVehicle = false})`, and removed with the object's `delete()`.
  BeamNG.Earth spawns its parked buses the same way, setting them on the
  ground with `be:getSurfaceHeightBelow`.
- **[game]** A vehicle is spawned at its reference node, not its middle:
  the Metal Ramp set down at a point stood off to one side and back from
  it. To centre one, read its box once spawned (`getSpawnWorldOOBB()`) and
  move it by the difference between the box's centre and `getPosition()`.
- **[game]** Static props are `TSStatic` objects:
  `createObject('TSStatic')`, `setField('shapeName', 0, path)`,
  `setPosition`, `registerObject(name)`, then
  `scenetree.MissionGroup:addObject(o)`; removed with `delete()`.
  BeamNG.Earth makes its gas station props this way, with
  `collisionType` `'Collision Mesh'` (or `'None'`), `decalType` `'None'`
  and `canSave = false`.
- **[game]** Another level's models load in BeamNG.Earth's level with
  their textures, by full path (`/levels/west_coast_usa/art/shapes/...`).
  `FS:findFiles(folder, '*', -1, true, false)` lists a folder's files.
- **[game]** A `TSStatic` made mid-game isn't solid until
  `be:reloadCollision()`, which rebuilds the whole world's collision.
  Tried with a bus stop: solid afterwards, with no noticeable hitch. The
  cost grows with what's loaded; BeamNG.Earth's notes mention rebuilds of
  several seconds on Windows, and it batches its own
  (`beamngEarth/roads.markCollisionDirty`, internal, not its API).
- **[game]** The chevron barrier for turns:
  `/art/shapes/race/s_concrete_arrow_barrier.dae`. It's in the game's
  common art folder, not a level's, so it doesn't depend on another level
  being installed. Unturned, its faces look along the game's y axis, and
  seen from the -y side the arrows point to +x. Both faces show the same
  arrows, so turning it 180° round its upright axis makes them point the
  other way: one model marks both left and right turns.
- **[game]** A more generic concrete barrier, for blocking side roads:
  `/art/shapes/race/s_concrete_race_barrier.dae`, in the same common art
  folder. Its slightly angled red lines hint at a direction, flipped on the
  reverse like the arrow barrier's arrows, so it can be turned 180° to
  match the route's direction.
- **[game]** In BeamNG.Earth the game's +y isn't true north (its world
  frame is turned with the origin), so a prop's rotation comes from the
  route's direction in game coordinates, not from compass points. (In Los
  Angeles the two were within 0.1° of each other.)
- **[game]** To turn a `TSStatic`, `setPosRot` with the game's
  `quatFromDir(vec3(dx, dy, 0), vec3(0, 0, 1))` points its +y along
  (dx, dy), as for the camera. A quaternion built by hand,
  `{0, 0, -sin(yaw / 2), cos(yaw / 2)}` for a yaw clockwise from +y, turned
  it the other way: rows on east-west roads stood back to front and those on
  diagonal roads askew.
- **[game]** The arrow barrier is 3.07 m long (`getWorldBox():getExtents()`
  once made, along its unturned x).
- **[game]** Standing a prop on the ground: `be:getSurfaceHeightBelow` from
  a few metres above. Once the prop's collision is built the search finds
  the prop itself, so measure once, when it's made, and keep that height
  when it's moved.
- **[game]** A `TSStatic` moved or deleted keeps its collision where it
  was until the next `be:reloadCollision()`. A barrier made just after
  others had moved, before the rebuild, measured the ground on top of an old
  one's collision and stood 1.1 m up. Make no new prop where one stood until
  the collision has been rebuilt.
- **[game]** Props stood level, each at the ground's height under its
  middle, step like stairs in a row on a sloping road: next to each other
  they're at different heights.
- **[guess]** To tilt a prop to the ground along it, measure the ground under
  both its ends too (a little in from them, clear of a neighbour already
  solid) and give `quatFromDir(forward, up)` an up tilted by the slope: up =
  its length (sloped) crossed with its facing (level). Not yet confirmed in
  game.
- **[game]** The first barrier of a row by a bank beside the road (San
  Francisco) floated above the road.
- **[guess]** One of its ground readings (under its middle or an end)
  caught the bank, and its height and tilt followed it. Where the readings
  aren't a plain slope, standing it level at the lowest of them should keep
  it down. Not yet confirmed in game.
- **[game]** With 27 arrow barriers placed, each `be:reloadCollision()`
  took under 0.01 s and caused no hitch.
- **[source]** Race and signage models in West Coast USA
  (`/levels/west_coast_usa/art/shapes/`), each with a `.cdae` collision
  mesh:
  - `race/`: `sign_arrows`, `sign_checkpoint`, `sign_finish`,
    `barrelmarker_L`, `race_rally_gate`, `race_rally_gate_finish`, the
    `ut_race_caution_tape_barricade_*` and `ut_race_mesh_barricade_*`
    pieces (straight and curved).
  - `objects/`: `sign_chevron_L` / `_R`, `arrowboard_L` / `_R`,
    `constructionbarrier_arrows`, `jerseybarrier_3m`, `jerseybarrier_end`,
    `s_gm_barrier_concrete_01` / `_02`, `bollard_yellow`,
    `bollard_hoop_grey` / `_red`, `s_gm_barrier_bollard_medium`,
    `hr_tirestack_blue` / `_white`, `marker_light_red` / `_amber` /
    `_green`.
  - The level's own races place theirs from prefabs:
    `quickrace/<race>.prefab` (with `_forward` and `_reverse`) and
    `gameplay/trackLayers/dockyards/00N/mainPrefab.prefab.json`.

### Drawing (`debugDrawer`)

- **[game]** `drawCylinder(bottom, top, radius, ColorF(r, g, b, a))` draws
  translucent cylinders; a 100 m one shows from about 1 km away, at night and
  in fog.
- **[source]** `drawSquarePrism(from, to, Point2F(a, b), Point2F(a, b),
  colour)` draws a box between two points; which of `a` and `b` is the
  height isn't confirmed (the game's road-graph drawing passes
  `(0.6, roadWidth)`).
- **[source]** `drawTextAdvanced(pos, String(text), ColorF, true, false,
  ColorI)` draws a label.

### Race markers

- **[source]** The game's races draw their checkpoints with
  `scenario/race_marker` (`ge/extensions/scenario/race_marker.lua`).
  `createRaceMarker(true, type)` makes one the caller looks after (not in
  its own list): `marker:setToCheckpoint{pos, radius, normal, fadeNear,
  fadeFar, minAlpha}` places it, `setMode(mode)` colours it,
  `update(dt, dtSim)` each frame fades it and turns it, `clearMarkers()`
  deletes its objects. The flowgraph's single marker node uses it this way.
- **[source]** Types are the files in `scenario/raceMarkers/`:
  `sideColumnMarker` (the default), `cylinderMarker`, `ringMarker`,
  `overhead`, `sideMarker`, `sideHologramMarker`, `singleHologramMarker`,
  `attention`, `noneMarker`.
- **[source]** `sideColumnMarker` is three `TSStatic` objects: a column
  either side (`art/shapes/interface/single_faded_column.dae`), at the
  centre ± `radius` across `normal`, and a curved base
  (`art/shapes/interface/sideMarker/checkpoint_curve_base.dae`) scaled to
  `radius`. Without a `normal` the pair turns to face the camera. The
  columns thicken with distance (0.125 m, or 3% of the distance), grow
  from about 1 m to 21 m tall between 60 and 180 m away, and start 10 m
  below `pos`; the whole marker fades from see-through close up to more
  solid by 50 m (`fadeNear`, `fadeFar`).
- **[source]** Its modes and colours: `default` red (1, 0.07, 0), `next`
  near black, `start` and `lap` green (0.4, 1, 0.2), `final` blue
  (0.1, 0.3, 1), `recovery` yellow, `branch` orange, `hidden`. A mode change
  fades over 0.3 s; `modeInfos` can be changed per marker.
- **[source]** The markers only draw. A race decides when a checkpoint is
  passed itself (`gameplay/race/pathnode.lua`, `intersectCorners`): with a
  `normal`, a corner of the car crossing the plane through the centre
  within a sphere of `radius` (a flat disc, either way); without, a corner
  entering the sphere.

### The minimap

- **[source]** BeamNG 0.40's minimap (the one BeamNG.Earth uses) is drawn
  in Lua through imgui by `ui_apps_minimap_minimap`. Every frame it calls
  the hook `onDrawOnMinimap(td)`, so any extension can draw on top
  (BeamNG.Earth's research notes, and the 0.40.5 stubs in
  beamng-lua-atlas).
- **[source]** `ui_apps_minimap_utils` has the helpers: `worldToMapXY(x,
  y)`, `simpleCircle(pos, fill, outline, radius)` and `simpleLine(pos1,
  pos2, fill, outline)` on its gameplay markers layer, their
  `...WithEdgePointer` forms (an arrow on the map's edge while the point,
  or the line's middle, is off the map), and `drawEdgePointer`. Positions
  are world `vec3`s; colours the game's `color(r, g, b, a)`, 0..255 packed
  into one number. The game's race markers node draws each checkpoint this
  way: a line for one with a `normal`, else a circle, with an edge pointer.

### Fonts

- **[source]** The game's older UI page (where AngularJS apps like ours run,
  `entrypoints/main/main.css`) registers these with `@font-face`: Open Sans
  (and Bold, Extrabold), Squada One, Digital (`Segment7Standard.otf`, a
  seven-segment stopwatch font), Roboto (Bold, Condensed), Play (Bold), News
  Cycle (Bold), Overpass and Noto Sans (several weights, plus JP, KR, SC,
  TC), and one monospaced font: **Noto Sans Mono**
  (`/ui/common/NotoSans/NotoSansMono-VariableFont_wdth,wght.ttf`, weights
  100 to 950, widths 75% to 125%). We tried it, at weight 900, for the big
  timer; Digital (`/ui/common/Segment7Standard.otf`) is used there instead.
- **[source]** Roboto Mono ships too (`/ui/common/RobotoMono-*.ttf`, Thin to
  Bold with italics) but isn't registered: an app would need its own
  `@font-face`. Overpass Mono is registered only by the newer Vue UI
  (`--fnt-mono: "Overpass Mono", "Noto Sans Mono"`), from its build output,
  which may move between versions.
- **[source]** The registered names to use: `Open Sans Extrabold` (the
  countdown over the screen), `Squada One`, `Play Bold`, `Noto Sans` at
  `bold`, and `Roboto Condensed`, whose only registered file is the regular
  weight (registered as 300).
- **[source]** The generic `monospace` falls back to the player's system
  font (Consolas or Courier New on Windows), so it may not match the game.

### Sounds

- **[source]** `Engine.Audio.playOnce('AudioGui', 'event:UI_CountdownGo')`
  plays one of the game's own sounds once. `'AudioGui'` is the channel for
  interface sounds; the second argument names the sound. An optional third
  argument takes settings, e.g. `{volume = 1, pitch = 1, unique = true}`
  (the editor's menu click). From a UI app, the same call can go through
  `bngApi.engineLua(...)`.
- **[source]** The countdown sounds are `event:UI_Countdown1`, `2`, `3` and
  `event:UI_CountdownGo`. The game's scenarios
  (`ge/extensions/scenario/scenarios.lua`) play them as the race countdown
  shows each number, numbered upwards while the countdown goes down:

  | Shown | Sound |
  |---|---|
  | 3 | `event:UI_Countdown1` |
  | 2 | `event:UI_Countdown2` |
  | 1 | `event:UI_Countdown3` |
  | GO | `event:UI_CountdownGo` |

  The scenario passes each call as a Lua string with its message to the
  RaceCountdown app (`ScenarioFlashMessage`), which runs it as the number
  appears. Other countdowns (the flowgraph and rally countdown nodes, the
  crash test) play `UI_Countdown1` for every number and `UI_CountdownGo` at
  the end, so the three are probably variations of one beep. Not yet heard
  in game.
- **[source]** The checkpoint sound: the game's race system
  (`ge/extensions/gameplay/race/race.lua`, behind its time trials and
  missions) plays `event:UI_Checkpoint` on the interface channel when a
  checkpoint is reached, a lap is completed or the race is finished (and on
  a rolling start), once per event; its hotlapping
  (`ge/extensions/core/hotlapping.lua`) uses it too. The older scenario
  waypoints (`ge/extensions/scenario/waypoints.lua`) play
  `event:>UI>Missions>Checkpoint` instead. We use `event:UI_Checkpoint`.
  Not yet heard in game.

### UI apps (AngularJS)

- **[source]** Apps are directives on the `beamng.apps` module, with
  `app.json`, `app.html` and `app.js` in `ui/modules/apps/<Name>/`. They talk
  to Lua with `bngApi.engineLua(...)` (arguments through
  `bngApi.serializeToLua`) and get events from `guihooks.trigger` as
  `scope.$on`.
- **[game]** Opening the world map or the system menu takes the apps down,
  and the game creates them afresh on return, losing anything kept only in
  the app. Keep it in Lua.
- **[source]** `UiUnits` is a global (`window.UiUnits`), not an injected
  service. `UiUnits.buildString('length', metres, decimals)` follows the
  game's Unit system → Length setting (`uiUnitLength`), and formats numbers
  for the player's language.
  - Metric: mm, cm, m, then km from 1000 m.
  - Imperial: in, ft, then mi from 3 yards.

  It also has a `unit` filter for templates.
- **[game]** That `UiUnits` formatting works in game, for both metric and
  imperial.
- **[game]** An inline SVG icon renders fine in an app; we used it for the
  gear button.
- **[game]** A native `<select>` shows in an app, but its drop-down opens
  empty: the game's UI doesn't draw the list. Use a list of our own (Import's
  file list does).
- **[source]** Hiding the whole UI, as the game's hide UI key does:
  `ui_visibility.set(false)` (the CEF UI, apps included, and imgui), back
  with `set(true)`; `ui_visibility.get()` says whether it's showing. The
  start cutscene uses it, putting back what it found. Not yet checked in
  game.

### Input actions (key bindings)

- **[source]** The game reads every `*.json` in
  `lua/ge/extensions/core/input/actions/` (`core/input/actions.lua`,
  `readFromActionsFile`), so a mod adds bindable actions with its own file
  there, beside the game's (`gameplay.json`, `rallyMode.json`, ...). Each
  entry: `"name": { "cat", "ctx", "order", "title", "desc", "onDown" }`
  (also `onUp`, `onChange`). `ctx: "tlua"` runs `onDown` in GE Lua;
  `"vlua"` in the player's vehicle. `title` and `desc` can be plain text
  (the game's own use translation keys). Prefix the name so other mods
  don't clash.
- **[source]** `cat` picks the section in Options > Controls > Bindings;
  the list is fixed in `core/input/categories.lua` (`vehicle`, `general`,
  `gameplay`, `camera`, `menu`, `slowmotion`, `replay`, `editor`, `debug`,
  ...), so a mod can't add its own. The rally mode's actions use `gameplay`
  and a "Rally: ..." title prefix.
- **[source]** An action is unbound until the player binds it. Default
  bindings come from `settings/inputmaps/<device>*.json` (`keyboard*.json`
  and so on; `core/input/bindings.lua`, `getInputmapPaths`, which finds
  every file with that prefix), with the player's changes saved as `.diff`
  files over them, so a mod could ship a `keyboard_<mod>.json` with a
  default key (not done: the key might clash with the game's or another
  mod's).
- **[source]** Loaded extensions are globals (`common/extensions.lua`), so
  `onDown` can call `if earthTimeTrial then earthTimeTrial.f() end`, safe
  while the mod isn't loaded (the mod's own actions call
  `extensions.earthTimeTrial.f()`, in
  `lua/ge/extensions/core/input/actions/earthTimeTrial.json`).

### Points of interest: the big map and nearby activities (not implemented)

Looked into listing our routes among the game's own points of interest (the
big map's list and the prompt for activities where the car stops). Not
planned for now; notes kept for later.

- **[source]** One list per level, built by
  `gameplay_rawPois.getRawPoiListByLevel(level)`: it calls the hook
  `onGetRawPoiListForLevel(levelIdentifier, elements)` on every extension
  and keeps the result until `gameplay_rawPois.clear()` (which bumps a
  generation number; markers and their quadtree are rebuilt from it). Gas
  stations, drift spots, missions and spawn points (`core_levels`) add
  themselves this way. An entry, as `freeroam/gasStations.lua` makes one:
  `{ id, data = { type = ... }, markerInfo = { bigmapMarker = { pos, icon,
  name, description, thumbnail, previews, quickTravelPosRotFunction },
  <world marker type> = { pos, ... } } }`. `data` needs an `id` or a
  `missionId`.
- **[source]** `bigmapMarker` puts it on the big map and in its list
  (`freeroam/bigMapPoiProvider.lua`); a `data.type` the map doesn't know
  goes under "other", shown by `formatPoiForBigmap` with its name,
  description and pictures; `quickTravelPosRotFunction` makes it
  quick-travelable.
- **[source]** The world marker types are a fixed list in
  `gameplay/playmodeMarkers.lua`: `missionMarker`, `parkingMarker`,
  `zoneMarker`, `walkingMarker`, `gasStationMarker`, `driftLineMarker`,
  `invisibleTrigger` (each a module under `gameplay/markers/`). We can't add
  our own; we'd use `missionMarker` with our own `data.type`. Mission markers
  show only with the game's "show mission markers" setting (or in career):
  `visibleBySetting = "showMissionMarkers"`.
- **[source]** Stopping inside a mission marker (`markerInteraction.lua`,
  at parking speed) opens the activity prompt: it gathers the buttons with
  the hook `onActivityAcceptGatherData(elemData, activityData)`, where
  `elemData` is the markers' `data` tables. We'd add, for our type,
  `{ icon, heading, preheadings, props, buttonLabel, buttonFun, sorting }`
  with `buttonFun` loading the route (as `gasStations.lua` does for
  refuelling).
- **[source]** In BeamNG.Earth's level the list's positions go stale: they
  are game coordinates, kept until `clear()`, and every rebase moves the
  origin. We'd call `gameplay_rawPois.clear()` on `onBeamNGEarthRebased`
  and `onBeamNGEarthTeleported`, which regathers every extension's entries,
  and add only routes whose start is within a few km of the car (through
  `toGame`). BeamNG.Earth already wraps `core_levels.onGetRawPoiListForLevel`
  in its level so its own spawn points don't log errors each time the list is
  gathered (its PR 542); the gas stations' `clear()` makes that happen often.
- **[guess]** Unknown: whether the stock big map works in BeamNG.Earth's
  level (it has its own world map on the same key), whether the game's route
  planning to a marker works there, and the icon name for a time trial
  (drift spots use `mission_drift_triangle`).
- **[guess]** If done: first big map entries only (`bigmapMarker`, cleared on
  rebase and teleport; quick travel through our own Teleport), then a
  mission marker at each start with a "Drive <route>" activity button.

### Files

- **[source]** `jsonReadFile(path)` and `jsonWriteFile(path, data, pretty)`
  work relative to the user folder (`settings/...`); `FS:findFiles(dir,
  '*.json', 0, false, false)`, `FS:fileExists`, `FS:removeFile`.
- **[game]** Files written under `settings/earthTimeTrial/` survive mod
  updates.
- **[source]** Lua can only write inside the user folder (its paths are
  relative to it); there's no way to write to the player's home folder or
  anywhere else. `writeFile(path, text)` writes text as it is.
- **[guess]** `Engine.Platform.exploreFolder('/settings/...')` opens a
  user-folder path in the system's file browser, as the game's own Open
  user folder button does. Export's Open folder uses it (in a pcall,
  logging if it fails); not yet tried in the game.

### Reloading during development

- **[game]** Replacing the mod's zip while the game runs, then pressing F5,
  leaves every app showing "Unknown app: ..."; a restart fixes it.
- **[guess]** The game keeps the zip mounted and reads from where its files
  were at mount time, so a replaced zip gives garbage. A mod in
  `mods/unpacked/<name>/` is read from disk and shouldn't have this problem.
  F5 reloads the UI and Ctrl+L reloads the game's Lua.

## Sources

- BeamNG.Earth: <https://github.com/TecnaGamer/BeamNG.Earth> (its PR 542 on
  spawn point POIs; `docs/ADDONS.md`,
  `mod/beamng_earth/lua/ge/extensions/beamngEarth/core.lua`, `api.lua` and
  `gps.lua`, `ui/ui-vue/mods/beamngEarth/mapstops.js`)
- A public copy of the game's UI code:
  <https://github.com/SchankIND/ui> (`ui-vue/src/bridge/libs/UIUnits.js`,
  `modules/apps/CameraDistance/app.js`, `lib/int/utilities.js`,
  `modules/apps/RaceCountdown/app.js`)
- A public copy of the game's Lua: <https://github.com/SchankIND/lua>
  (`ge/extensions/gameplay/rawPois.lua`, `freeroam/bigMapPoiProvider.lua`,
  `gameplay/playmodeMarkers.lua`, `gameplay/markerInteraction.lua`,
  `gameplay/markers/missionMarker.lua`, `gameplay/markers/invisibleTrigger.lua`,
  `freeroam/gasStations.lua`, `gameplay/drift/freeroam/driftSpots.lua`,
  `ge/extensions/core/vehicles.lua`, `ge/extensions/scenario/scenarios.lua`,
  `ge/extensions/flowgraph/nodes/gameplay/countdown.lua`,
  `ge/extensions/gameplay/crashTest/crashTestCountdown.lua`,
  `ge/extensions/gameplay/race/race.lua`, `ge/extensions/core/hotlapping.lua`,
  `ge/extensions/scenario/waypoints.lua`, `ge/server/commands.lua`,
  `ge/extensions/core/input/actions.lua`, `bindings.lua`, `categories.lua`
  and `actions/*.json`, `common/extensions.lua`)
- BeamNG 0.40.5 Lua stubs and docs:
  <https://github.com/Tim0219800/beamng-lua-atlas> (`map.lua`, `vehicle.lua`,
  `core/vehicles.md`)
- Other mods' use of `getSpawnWorldOOBB`, `drawSquarePrism` and more:
  <https://github.com/RLS-Modding/rls_career_overhaul>,
  <https://github.com/my-name-is-samael/BeamJoy>
- The vehicle controller's `setFreeze`:
  <https://documentation.beamng.com/modding/vehicle/vehicle_system/controller/main/vehiclecontroller>
  and the wiki's countdown freeze:
  <https://wiki.beamng.com/Freezing_the_vehicle_during_countdown>
