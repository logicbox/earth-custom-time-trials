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

## 2. Goals and non-goals

### Goals for v1

- Works on the BeamNG.Earth map, anywhere on the planet it can stream.
- Point-to-point sprints, and circuits for hot lapping (lap after lap until
  the player stops).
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
| `ready()`, `inWorld()` | Only detect passing a checkpoint while the world is loaded around the player and no teleport is under way. |
| `pose()` | The car's `lat`, `lon` and `alt` (metres above the WGS84 ellipsoid) for **Add from vehicle**. |
| `toGame(lat, lon, h)`, `toGeo(x, y, z)` | Convert between route coordinates and game coordinates in the current frame. |
| `onBeamNGEarthRebased` hook, `rebasing()` | Know when the floating origin moved (`purpose` is `'rebase'` when driving on, `'teleport'` for a teleport), and skip the frames in between. |
| `onBeamNGEarthTeleported` hook | Cancel a run in progress. |
| `gps()` | The GPS destination's `lat`/`lon` for **Add from GPS**. |
| `gpsSet(lat, lon, name)`, `gpsClear()` | **Navigate to start**: set the route's start as the GPS destination. During a run, point the GPS at the next checkpoint and clear it when the run ends (section 7). |
| `teleport(lat, lon, name)` | **Teleport**, followed by `onBeamNGEarthWorldReady` before placing the car (section 6.7). It takes no heading, so the mod turns and places the car itself. |
| `notify(text, seconds)` | Short on-screen messages (run cancelled, route saved). |

Things we might use later: `gpsSetRoute` (up to 11 waypoints) to show a whole
route on the GPS, `speedLimit()` and `weather()` for run conditions, and
`addonOptions(id)` to keep our settings on the Add-ons page.

## 4. Player experience

Players only ever see the word "checkpoint" (the start and finish are
checkpoints too). That a checkpoint is a cylinder is an implementation
detail (section 6.3) and never appears in the UI.

Everything inside the mod (route files, the Lua code, this document) uses
metres. Distances shown to the player follow the game's **Unit system →
Length** setting, formatted with the game's `UiUnits` as the stock apps do
(metric if it's missing); the app has no units setting of its own.

Hover tooltips don't show in the game's UI, so a long name cut short with …
just stays cut short.

The app's look in brief: dark panels, orange action buttons, and an inset
"screen" style (a darker recessed face with a faint glare) for the timer,
route list items, the route map and the forms.

### 4.1 HUD

**Layout and sizes.** The app's default box (`app.json`) is 356 x 500 px: a
320 px panel and a 36 px nav bar. Every panel is at least 139 px tall (a
folded running route), grows with what it shows up to 600 px or the app's
box, and beyond that its middle scrolls while the footer stays put. With a
dialog open the panel is at least 350 px tall. Dialogs are 260 px wide,
set off by an even dark glow; while one is open what's behind it, the
panel and the nav bar, is dimmed (the nav bar can't be pressed then).
Panel titles are in italic Open Sans Extrabold after two slanted orange
stripes.

**Nav bar.** Beside the panel, on the side facing the middle of the screen
(it follows the app if it's moved): Home (section 4.4), **+** (a new route,
4.2), the route list, and Settings (7), as tabs. One is always open, Home
by default; with a route loaded none is, and pressing one closes the
route. The buttons are disabled only once a run is started (the countdown
and the run) and while BeamNG.Earth isn't there yet. Cancel in a panel goes
to Home; saving a new route or closing a loaded one shows the route list.
The open tab is kept in the extension, so it survives the game recreating
the app. (Switching tabs drops a route being made or unsaved settings.)

**Footer.** Orange actions (Start, Restart, Save) on the left; Close (it
closes the route), Cancel, Abort and a circuit's Stop on the right, with
Edit before Close on the route's page. Close isn't shown from Start until
the run ends: Abort (a sprint) or Stop (a circuit) ends it first. After a
finished run Close goes back to the route's page rather than closing the
route. Mid-run the right-hand buttons are icons: a sprint's quick restart
(a replay arrow: back to the start, the run dropped, ready but not started:
after the teleport the world can take a while to stream in, so the player
presses Start), quiet and see-through while driving and lit orange once the
car has stopped (a crash, say), then Abort, a power symbol; a circuit's
Stop is the same power symbol, in orange.

**Status messages** ("Run aborted", "Route saved", ...) belong to the panel
they're first shown on: moving to another panel (the mode, the tab, Route
Records, or the run's route page, cancelled page or timing table) clears
the message.

**The timer.** Large and right aligned in the game's seven-segment font,
as big as fits a 10-hour time (602:05.9) at the default width: for a sprint
the time since GO, for a circuit the current lap's. Tenths only, cut off
rather than rounded (the list shows milliseconds). Times are short, with no
leading zeros except one before the point under a second (1:10.343,
12.345, 0.999). For 3 s (real time, `DELTA_SHOW`) after each checkpoint its
delta on the best takes the timer's place, green ahead, red behind (a
sprint against the best run, a circuit against the best earlier lap this
run at the same point; with nothing to compare against the timer stays).

**Folding.** A loaded route's panel is folded by default: just the timer
(and before Start, the hint). From Start, while running and finished, a
button opens it to the timing list and folds it again. Each run starts as
the player last left it; it opens by itself at the finish without that
counting as their choice. The choice is saved in the settings file
(`timesOpen`).

**The timing list.** Newest at the top, exactly six rows tall (empty rows
fill it out), scrolling back to earlier times: a row for the checkpoint
being driven towards with the distance to it, then a row per checkpoint
passed. Sprints: "Checkpoint 1 / 3", then "Split 1 / 3" once passed, with
the split (time since GO) and the delta on your best run there. Circuits:
"L2 Sector 1/3", the sector's own time, the lap time so far, and its delta
on the best earlier lap this run at the same point; on a lap's last sector
the completed lap's time, green if it's this run's fastest, purple if it
beats the lap record as it stood when the run began. With **Hide Sector
Times when Hot Lapping** (on by default) a circuit's list shows laps only:
the lap being driven ("Lap 3"), then each lap done, newest first, with its
time (coloured as above), its delta on the best earlier lap this run, and
the reset penalties added in that lap; the footer still shows the sector.
The number matches
the checkpoint's in-world label: a start, one checkpoint and a finish show
1/2 then 2/2; a circuit's last sector is the run back to the line. While
running, the footer's middle shows the split or sector being driven ("Split
n/N", "L2 Sector 1/3"), or for as long as a delta shows, the time just done:
the split or sector time, or at a circuit's line the lap time, purple for a
lap record. It's green ahead and yellow behind (the delta in the timer's
place stays red).

**The compass and course map.** From Start, a tab hangs under the panel's
outer edge with an arrow to the next checkpoint and the distance to it.
Clicking it opens the course map in a drawer between the panel and the
tab: the route page's map (section 4.3) without the height graph, fitted to
the drawer, with the car on it as an arrow (kept just inside the edge if
the car drives off the map). Until a clean run records the route's map, it
shows the checkpoints joined by a faint dashed line. Open or closed is
saved in the settings file (`mapOpen`). The panel keeps its size, so the
times still open; if the app's box is made shorter the map shrinks to fit.

**The route list** (the list tab), sorted by a pill top right (shown with
two routes or more): click to list the other orders, pick one to sort by it
ascending, click the pill again to reverse; it closes on any other click or
after 5 s with the mouse away. The orders, ascending first:
- **Nearest** (the default): the start's distance from the car
- **Distance**: the route's length (`estimatedDistance`), shortest first
- **Last Driven**: `lastDriven`, most recent first
- **Name**: A to Z, ignoring case
- **Type**: circuits, then sprints; by name within each

Routes with nothing to sort by go last either way; ties go by name. The
extension sorts the list (`routeStore.sortList`) and keeps the order while
the game runs (Nearest again on a new start). Each route shows its type,
its name, its length and checkpoint count ("14.6km · 3 checkpoints", or
"9.1km · 4 sectors" for a circuit; "–" without `estimatedDistance`) and how
far away its start is. Clicking it opens its page (section 4.3). A route is
deleted from Edit Route (section 4.2).

In-world: the next checkpoint drawn as a race marker, plus a darker one
for the checkpoint after it (section 6.5).

### 4.2 Making a route

1. Press **+** in the nav bar to open **Create Route**. A note says the
   first checkpoint is the start, added from your vehicle facing the way
   the route goes.
2. Add checkpoints with **Add from vehicle** (the car's position and heading)
   or **Add from GPS** (the destination set on BeamNG.Earth's world map, so
   checkpoints can be placed without driving there; greyed out until a new
   destination is set). The start can only be added from the car, because
   its heading is the way the car faces after **Teleport**. Later
   checkpoints store a heading too, unused (0 for GPS ones). Add from vehicle
   can also be bound to a key or button: **Time Trial: add checkpoint from
   vehicle** in the game's Controls bindings (Gameplay), unbound by default.

   The checkpoints are listed with their name (**Start**, **CP n**), their
   position (in the link blue, but not a link: the row opens its edit), how
   far the car is from it (a grey car and the distance, kept up to date as it
   drives; blank in the free camera), roughly how far along the route they
   are (straight lines, "~1.5km"), a "no height yet" icon on a GPS checkpoint still waiting for
   its altitude, and a remove button (after a confirmation; later ones are
   renumbered; the start only once it's the only one). On a circuit the
   list ends with a faded **Lap** row back to the start. Driving along the
   route, an **Insert Checkpoint** row (chevrons pointing in) shows
   between the two checkpoints of the leg the car is on (a circuit's last:
   before Lap); it inserts a checkpoint at the car there. The leg is the one
   the car adds least distance to (car to each end, less the leg), of those
   it's alongside (so none past a sprint's last checkpoint); none when
   that's more than half the leg (and 50 m) or the car is within 10 m of any
   checkpoint (or inside a wider one). As the car passes a checkpoint the
   list scrolls to show it, the row and the checkpoint after. Only the list
   scrolls, in whatever height is left; it shows a new checkpoint
   as it's added. For more room the list breaks out of the panel over the
   tab bar's column (below its buttons), on whichever side the tab bar is,
   in the panel's own see-through colour, with room right of its
   scrollbar. Once a GPS
   checkpoint is added, a warning says GPS routes need a test drive for
   their terrain height.

   **Mapped as it's made** (a new route, not an edit): once the start is
   added from the vehicle, the route's map is recorded as the car drives
   (section 6.9), and on a route of gates its plan of the barriers is kept
   too (section 6.11), as a run's first clean lap would. "Recording route
   map" shows top right meanwhile, in the yellow of the run's note, in
   Import's place (importing would leave the route being made). Each
   checkpoint added from the vehicle after the start is where the map may
   end. **Save** gives the route its map: a sprint's ends at its last
   checkpoint (what was driven after it is left out); a circuit's only once
   the car is back within the start's width, the lap done. Anything that
   changes the course behind the car or moves it other than by driving
   cancels it, with a notification ("Route map cancelled: a checkpoint was
   edited"): a checkpoint edited so it moves, deleted, inserted or added
   from the GPS, the start moved (a circuit's flag), a reset, a teleport
   (from a checkpoint's edit or the world map), or a jump of more than
   `trace.JUMP`. The route's first clean run maps it then, as before.
   Deleting every checkpoint and adding a new start begins it again.

   **The way through**: a yellow arrow, flat, `renderer.ARROW_LIFT` (1 m)
   above each gate's base, half its width long, points the way the gate is
   driven through, so it can be checked from the third-person camera or the
   edit's eye; on a Simple route only the start has one, along its heading
   (the other checkpoints are passed either way). A draft moved from the car
   shows its own (`renderer.drawArrow`, drawn with the debugDrawer as the
   barriers' debugging arrows are).

   The footer's middle shows "Distance: ~4.2km" (to the last checkpoint, or
   round the lap for a circuit; hidden with no checkpoints), saved as
   `estimatedDistance`. Editing a route with a recorded map, while its
   checkpoints and type are as saved, it shows the map's measured length
   instead, with no ~.

   Clicking a checkpoint's row (an orange tab shows on hover) opens a
   dialog headed by the draft's position as a link (a teleport pin first)
   to **Teleport** the car there (BeamNG.Earth's teleport, then turned to its
   heading; its question shows over the dialog, which comes back after),
   then its position (typed, or from the car or the GPS) and an
   **Advanced** section with its **Altitude** (empty: measured when the car
   comes near), **Heading** and **Width** (3 to 60 m). A value that isn't
   valid shows why in yellow and disables **Update**. A typed or GPS
   position has no altitude yet; the start can't be moved to the GPS. Moved
   from the car, the draft shows in the world as a temporary marker until
   **Update** or **Cancel**. The draft is kept in the extension, so it
   survives the game recreating the app.

   **Advanced checkpoint editing** (a route of gates): the edit opens over
   the list's room and the Save / Cancel footer instead, in solid black, the
   rest of the app dimmed. While it's open the panel stretches to the app's
   full height, so the edit runs from the list's top to the app's bottom at
   any app size. Its top row has the checkpoint's name, its position as the
   teleport link and how far the car is from it; at its bottom, **Update** and
   **Cancel**. Between them, scrolling when the app is too short for it:
   **Update from vehicle** (the gate facing the way the car does) and **Update
   from GPS** (facing as it did), quiet see-through buttons, then a
   **Checkpoint Fine-tuning** fieldset:
   - **Rotate**, **Move** (with a reset to where it was), **Width** and
     **Height**, a 2 x 2 table of pointer buttons round a number field
     each. A press nudges the draft 0.1 m or 0.1 degrees; held, the step
     grows (doubling every 0.6 s, capped: 5 degrees, 1 m, 0.5 m). Moves
     follow the gate's heading, so rotating then moving goes the new way.
     The gate is drawn at its draft as it changes (`recorder.nudgePoint`).
   - An **eye**, top right: looks at the gate with the mod's own orbit
     camera (`earthTimeTrialLook`), facing the way the gate faces from 15 m
     behind and 10 m up; the mouse and turn keys circle it, W/S and the
     zoom move closer or further, and it follows the gate as it moves.
     Pressed again, or the edit closing, the player's own camera comes back.
   - A **padlock** beside it (on by default, disabled unless the eye is
     looking): off, it frees the camera to the free camera where it is; on
     again, it locks back on the gate.
   - The checkpoint further from the car than checkpoints are drawn (2 km):
     the eye and controls are disabled, with "Gate out-of-range" at the
     fieldset's bottom left.

   **Update** is disabled until the draft differs from the checkpoint
   (`recorder.pointDiffers`); **Cancel** drops it.

   Editing a circuit, each checkpoint but the start also has a small
   button with a green circle (the map's start) before its remove button. It asks to **Make this checkpoint the start** ("Will
   reorder checkpoints, remove lap times and require a re-mapping");
   **Update** turns the loop round so that
   checkpoint comes first, the order round it unchanged (S, 1, 2, 3 with 2
   chosen: 2, 3, S, 1). The new start keeps its heading if it was placed
   from the car; one from the GPS (no heading) is pointed towards the next
   checkpoint. Like any change, it's only saved with **Save**, which then
   clears the times and the route map, as the course has changed.
3. Name the route and press **Save**: it's saved and its page opens.
   **Save** is disabled while there's nothing to save: a new route with
   no checkpoints and no name; a saved route as it was saved (its
   checkpoints, positions, altitudes, headings and widths included, its
   name, Circuit box and kind of checkpoint; `recorder:differsFrom`).
   **Cancel**, or another tab in the nav bar, with unsaved changes
   (whenever Save is enabled) asks first:
   **Unsaved changes**, "Discard your changes?", "The route stays as it was
   last saved." (editing) or "This route won't be saved." (a new route),
   with a red **Discard** and **Cancel**.
   - By default it's a sprint, and the last checkpoint is the finish.
   - **Circuit**, a box on the same line as the name, makes the start the
     finish line too. A circuit is hot lapped until you press **Stop** (no
     lap count), and needs at least three checkpoints
     (`recorder.CIRCUIT_MIN`); removing one below that makes it a sprint
     again.
   - The kind of checkpoint, two tabs on top of the name and Circuit
     form (its top left corner square under them; the form sits under the
     Add buttons, straight above the list of checkpoints), the chosen one
     in the form's own dark colour with a thin orange line along its top, so
     it joins the form: **Gates** (the default, and the first tab: lines
     across the road, drawn with the game's race markers: sections 6.3 and
     6.5) or **Simple** (cylinders, passed from any direction). It's
     `cpType` in the file (`routeStore.NEW_ROUTE_CP_TYPE` for a new route; a
     route saved without one loads as Simple). While
     making a route of gates its checkpoints are drawn as gates already.
     Right of the tabs, in small grey, "Last Checkpoint **437m**": how far
     the car is from the last checkpoint in the list, along the ground, in
     the game's units, kept up to date as it drives (to the metre), so the
     next one can be placed an even distance on for even sectors or splits;
     nothing before the first checkpoint.
     Changing it on an edit changes the course, so Save clears the times and
     the map as for any course change. So changing it asks first (**Change
     checkpoints**, "Change to Gates?", **Change** / **Cancel**): on a saved
     route, when it moves away from the route's saved kind ("Saving will
     clear this route's times, splits, history and route map."); on a new
     route, once it has checkpoints ("Checkpoints already placed may need
     moving: …", a gate lying across the road at its checkpoint's heading, a
     simple checkpoint being a circle passed from any direction). Back to the
     saved kind, or with no checkpoints yet, it changes at once.

**Import and Export.** Create Route has an **Import** pill top right, Edit
Route four round buttons, icons only (their names kept as hidden labels):
**Reset Map** (a turn back), **Clone** (two sheets), **Export** (an arrow out
of a tray) and a red **Delete** (a white X). Reset Map, greyed out on a route
with neither, asks first, then clears the route's map and its plan of the
barriers in the route's file at once (its times, and the edit, are kept),
so its next clean run makes them again (`M.resetRouteMap`). Clone asks first, then copies the route as saved
(with its route map, not its times) under a name no route has ("Name (2)",
as Import names it) and opens Edit Route on the copy. Clone's and Export's
dialogs start with a warning in yellow when there are unsaved changes,
which they don't include. Delete asks first ("Delete *name*?": its best
times, splits, run history and route map go too, which can't be undone),
then deletes the route's file and its times, drops the edit and shows the
route list.
- **Import Route**: paste a route's JSON, or pick a file from the import
  folder (section 5.3) to fill the box, then **Import**. The app parses the
  JSON ("Not valid JSON: …") and the extension checks the route strictly
  (section 5.3), naming the first problem in red ("Checkpoint 2: width must
  be a number from 3 to 60"). A sound route is saved as a new route and its
  page opens.
- **Export Route**: **Include the route map** (if it has one), then
  **Export** shows the saved route's JSON (not unsaved changes), compact and
  in a set order, with **Copy** to put it on the clipboard and **Save to
  file** to write it, as shown, to the export folder (section 5.3), named
  after the route. It then says where it went ("Saved as Col de Turini.json
  in the game's user folder, settings/earthTimeTrial/export/") with an
  **Open folder** link that opens that folder in the system's file browser.

**Editing a route**: **Edit** on the route's page opens the same panel as
**Edit Route**, with a warning that changing checkpoints clears the route's
times and map when saved. **Save** writes it back under its own id and
opens its page. If the course changed (checkpoint positions or widths, how
many, the start's heading, a gate's heading, the kind of checkpoint, or
sprint / circuit; not altitudes or the name: `recorder:changesCourse`),
Save asks first (**Course changed**: saving clears the route's times, map
and barriers), then deletes its times and route map and the message says
so; otherwise both are kept. Nothing is written until **Save**; **Cancel** goes back to the
route's page.

Each checkpoint is 8 m wide by default (a little over two US lanes), stored
per checkpoint. Checkpoints have no direction: they count from whichever
way the car arrives. A GPS point has only a latitude and longitude, and its
terrain usually isn't loaded yet, so a checkpoint added from the GPS gets
its altitude when the car comes near (section 6.6); until then it's drawn
at the car's height and counts at any height.

### 4.3 Running a route

1. Pick a route from the list.
2. **The route's page.** If you're far from the start, how far and which
   way ("Start is 2.4 km NE"), then **Navigate to start** (sets the
   BeamNG.Earth GPS), **Teleport** (BeamNG.Earth's teleport; the car is then
   turned to the start's heading and set down behind the start line,
   section 6.7) and **Records** (the Route Record page, below). Near the
   start only **Records** shows, beside the first line. Then "Drive into the
   checkpoint, stop, then press Start.", or once there, "Press Start when
   you're ready.". In the world, every checkpoint of the route within range
   is drawn meanwhile, so the course can be seen (section 6.5).

   Under these, in a screen, the route's map and height graph (section 6.9).
   The map: the route north up, fitted to the width, the start a green dot,
   numbered checkpoints, a sprint's finish a chequered square, and on a
   circuit a chevron midway along each sector showing the way round (where
   there's room). A checkpoint with no altitude yet is shown in red (on the
   course map too). A scale bar top left and "N ↑" top right. Under it the
   length ("14.9km", or "7.0km lap"), the height gained and lost ("↗ 45 m ↘
   1258 m") and the height range; then the height graph, with the
   checkpoints marked. Without a map yet, a note says it's recorded on the
   route's first clean run (a new route is mapped as it's made: section
   4.2). While a run records it, "Recording route map"
   shows in place of the route's type; on a mapped Gate route, while a run
   keeps a plan of its barriers (or before Start, when it will: section
   6.11), "Planning barriers" does.
3. **Drive into the start and stop.** Nothing starts on its own (after a
   teleport the world can take a while to stream in). **Start** is enabled
   while the car is in the start and nearly stopped. Pressing it:
   - on the route's first Start since it was loaded, with **Enable
     Cutscenes**, plays the intro first (section 6.10), the car held still
     in the start; pressing Start again, or the camera key, skips it;
   - puts the car just behind the start line, centred, as after
     **Teleport** (section 6.7), so every run starts from the same place
     (with **Reset Vehicle Position at Start**, on by default; without it
     the car stays where it stopped, in the start);
   - makes the first checkpoint the next one (and points the GPS at it if
     that setting is on);
   - after a 1 s pause (`startDelay`), runs a 3-2-1-GO countdown, shown huge
     and faint over the middle of the screen with the game's own countdown
     sounds, on game time (pausing pauses it), the car **staged**;
   - holds the car still until GO, so there's no false start (section 6.7).
4. **The clock runs from GO.** A marker shows the next checkpoint, with an
   arrow when it's off screen. With **GPS to the next checkpoint** (on by
   default) the GPS points at the next checkpoint from Start, moving on as
   each is passed, and is cleared when the run ends or the route is closed
   or changed; a destination the player set is only replaced, never
   cleared.
5. Each checkpoint passed adds a row to the timing list (section 4.1).
6. **The end.** A sprint finishes at its last checkpoint. A circuit is
   lapped until **Stop**; a lap in progress then doesn't count. Each lap is
   saved as it's completed (section 5.3).
   - Sprint: **Total** at the top with its delta on your previous best,
     purple if it's a new best; then the checkpoint rows. Beating a previous
     best also shows "PB!" over the screen for 2 s (`PB_SHOW`), like the
     countdown (the same faint white; not on a first run).
   - Circuit: **Best lap** (this run's fastest) with its delta on the lap
     record as it stood when the run began, purple if it's a new record;
     then a row per completed lap. There's no total time.
   - A first attempt is a new best with nothing to compare: purple, no
     delta.
   - With **Enable Cutscenes**, a sprint's finish drops straight into slow
     motion, then cuts to a side-on shot (section 6.10).

   **Restart** (or the restart key) goes again: after a finished sprint it
   teleports straight back to the start; after hot lapping it goes back to
   approaching the start. **Close** goes back to the route's page.

**Resets are allowed.** A reset during a run doesn't cancel it: the run
carries on from where the car comes back, with a 5 s penalty added to the
clock at once for each (`resetPenalty` in the session's defaults, in Lua).
The penalty shows in red in the timer's place ("+5.00") for as long as a
checkpoint's delta would (`DELTA_SHOW`), until the next checkpoint's delta
replaces it. In the timing list, the split's (sprint) or sector's (circuit)
row shows the penalties added while it was driven, in red after its label,
in whole seconds ("+5", "+10" for two); they aren't stored or totalled
anywhere else. Checkpoints between where the car was and where it comes back
still have to be driven through. A reset during the countdown cancels.

**TODO:** tell a reset that didn't repair the car (flipping it upright,
say) from one that did, and add no penalty for it. To be researched: the
car's damage before and after the reset (a repair clears it), how far the
car moved, or what the game's own recovery code reports.

A run is **cancelled** (no time saved) on a vehicle change, a teleport, the
abort key, or a reset during the countdown. Missing a checkpoint doesn't
cancel: the marker keeps pointing back to it, and later ones don't count
until it's passed.

**The Route Record page** (titled **Sprint Records** or **Lap Records**),
from **Records**, in place of the route's page: the route's name, with
"Total Attempts **n**" (a circuit: "Total Laps **n**") right-aligned on the
same row, then large, a trophy with the best time and the car that set it
(the fastest of any car: a sprint's best run, a circuit's lap record), then
the newest 50 times (`RECORDS_SHOWN`; the history keeps them all), in rows
like the timing list: a restart icon, the time, the car and when ("26/11
16:05"). **Back** returns to the route's page. The figures are read from
the times file when it opens (`routeStore.recordsOf`); it closes with the
route.

**Restart with a record's car.** The best time and each row have a grey
replay icon: it closes Route Records, puts the player in that car and
config, takes it to the start and leaves it ready there, without starting.
If it's the car already, it's just the teleport. Otherwise the car is
replaced in place (`core_vehicles.replaceVehicle`), with the game's loading
icon up meanwhile (`app:waiting`). The replace fires neither of the game's
spawn hooks, so the mod marks the old car's vehicle Lua first and then asks
it every 0.25 s (`CAR_PING_EVERY`) whether it's the new one; once it
answers, the icon goes and the car is teleported to the start (after 15 s,
`CAR_WAIT`, it goes on anyway). A car that isn't installed any more shows
a dimmed "block" icon instead, which does nothing.

### 4.4 Home

What the app shows first: a faint blank timer screen (000:00.0) fading into
the panel, with the logo over it (**Time Trials**, "for **BeamNG.Earth**"),
the number of routes and the version ("12 routes · v1.1.0"), and four
buttons: **New** (as the + tab), **Routes** (as the list tab), **Nearest**
(loads the route whose start is nearest the car; greyed out with no
routes) and a square collapse button, an arrow to the edge (→|) pointing
to the side of the screen the app is on. With the app on the left the row
is reversed, so the collapse button is always on that side. Collapsing
hides the panel, leaving only the nav bar at the app's screen-edge side,
rounded all round with no tab lit; any of its buttons opens the panel
again at that tab (Home included). It stays collapsed between play
sessions (`collapsed` in the settings file). Under it hangs a small black tab with
the app's mark (TT in white over an orange line), flush with the bar's
screen-edge side (the bar square on that bottom corner); clicking it opens
Home. It has no hover.

A **?** in a circle floats top right of Home: it opens the help page, a few
short tips under Make a route (first, the two kinds of checkpoint: Gates,
race gates you drive between, the default, or Simple, circles you drive
into; then Add from vehicle, Add from GPS and Insert Checkpoint, Checkpoint
Fine-tuning, Circuit, GPS routing), Drive it, and Times and sharing
(records per vehicle, restarting with a record's vehicle, key bindings,
Export and Import), then Help:
"Need help, or found a bug? Visit our BeamNG.Earth thread on **Discord**
[copy] or **GitHub** [copy]." Each [copy] puts that link on the clipboard (`M.LINKS`, through the
game's `setClipboard`) and reads [copied] for 2 s. All in an inset screen
that scrolls when it doesn't fit. **Back** (or the Home tab, which stays lit) goes back
to Home. The route list's distances and order refresh every 5 s
while the list or Home shows, and after a teleport. It's the panels' shared
minimum height.

### 4.5 Panels at a glance

Every panel the app shows, and the modes and sub-panels within each. The
names in code are in brackets (`mode` and `tab` from the extension's state,
the run's `state`).

- **Nav bar** (beside the panel): Home, +, Routes, Settings; disabled during
  the countdown and the run (section 4.1)
- **Unavailable** (`mode: unavailable`): BeamNG.Earth missing or too old
- **Home** (`tab: home`, section 4.4)
  - Time Trials intro, with New / Routes / Nearest / collapse
  - Help (`tab: help`, its ? button): a few tips; Back to Home
  - Collapsed (`collapsed`): the nav bar alone, with the TT tab under it,
    until a tab (or the TT tab) is pressed
- **Routes** (`tab: routes`, section 4.1)
  - Sort pill and its menu: Nearest, Distance, Last Driven, Name, Type
  - The route list, a type badge on each row
  - Empty state (no routes yet)
- **Cutscenes** (section 6.10): during the intro the page shows only the
  route's name
- **Settings** (`tab: settings`, section 7)
  - Driving, Checkpoints and Props sections (and Dev in a dev build); Save
- **Recording** (`mode: recording`, section 4.2)
  - **Create Route** (`tab: new`): intro note, Add from vehicle / Add from
    GPS, the Gates | Simple tabs over the route name and Circuit box, the
    checkpoint list; "Recording route map" top right while it's mapped as
    it's made;
    Save / "Distance: ~n" / Cancel
  - **Edit Route** (`tab: edit`): the same, with the warning that times and
    the map are cleared, and the measured or estimated distance; Reset Map,
    Clone, Export and Delete top right
- **Run** (`mode: run`, a loaded route, section 4.3)
  - **Route Record**, titled Sprint / Lap Records (from the route page's Records): the route's
    total attempts (or laps), its best time and every run, each with a
    restart icon; Back
  - **Approach** (the route page): Edit, intro, Navigate to start /
    Teleport, the route map, its figures and height graph (or "No route map
    yet"); Start / Edit / Close
  - **Staged** (the countdown): the timer screen, the timing list (folds),
    the compass tab and its map drawer
  - **Running**: the timer (or a delta for a moment), the timing list (the
    next checkpoint, then splits or sectors), the footer's "Split n/N" /
    "Ln Sector n/N" (or the split, sector or lap time for a moment), a
    sprint's quick restart and Abort, or a circuit's Stop, the compass tab
    and its map drawer
  - **Finished**: the result in the timing list (a sprint's total, or a
    circuit's laps); Restart / Close (back to the route page)
  - **Cancelled**: why the run was cancelled; Close
- **Dialogs** (over any panel)
  - **Confirm**: Delete route, Teleport to a checkpoint, Reset route map,
    Save an edit that changes the course
  - **Edit checkpoint**: its position from the vehicle, the GPS or typed in;
    Advanced: altitude, heading, width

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
│    ├── recorder       turn button presses into checkpoints     │
│    ├── session        state machine and timing                 │
│    ├── checkpointDetector  has the car entered a checkpoint?   │
│    ├── heights        measures checkpoint altitudes near car   │
│    ├── trace          records the route map (a run, or making) │
│    ├── barriers       blocks wrong turns with barriers (exp.)  │
│    ├── transfer       routes as JSON: export, check an import  │
│    ├── settings       the player's settings (JSON)             │
│    ├── renderer       draws checkpoints, labels and arrows     │
│    ├── raceMarkers    checkpoints as the game's race markers   │
│    ├── minimapMarks   the checkpoints on the game's minimap    │
│    └── geo            WGS84 <-> game coordinates (adapter)     │
│                             │                                  │
│                             ▼                                  │
│  BeamNG.Earth (separate mod): beamngEarth_api v1.7+            │
└────────────────────────────────────────────────────────────────┘
```

All game logic lives in one Game Engine (GE) Lua extension with internal
modules. The UI is a thin view: it sends commands and shows the state it is
told. Anything the player types in it (the route name and circuit box while
making a route, unsaved settings) is sent to the extension as it changes and comes back in the
state, because the game can recreate the app at any time and it would lose
anything kept only in the app. No vehicle-side Lua is needed for v1, since GE Lua can read the player
vehicle's position, velocity and direction each frame.

### 5.2 The `geo` adapter

Everything outside `geo` works in two kinds of coordinates:

- **Route coordinates**: WGS84 latitude, longitude and altitude in metres.
  Used for storage.
- **Game coordinates**: BeamNG `vec3` in the current frame. Used for drawing
  and checkpoint tests.

`geo` exposes:

```lua
geo.isAvailable()                 -- API present, version 1, minor >= 7
geo.ready()                       -- api.ready() and not api.rebasing()
geo.toGame(lat, lon, alt) -> vec3 -- api.toGame
geo.toGeo(vec3) -> lat, lon, alt  -- api.toGeo
geo.originEpoch() -> integer      -- bumped by onBeamNGEarthRebased
```

`geo` is a thin wrapper over `beamngEarth_api` (section 3.1), so we don't need
our own map projection. `originEpoch` lets the session cache game positions of
nearby checkpoints and recompute them only when the origin moves. The API's own
advice is to convert again after every rebase, not to keep game coordinates.

Keeping `geo` as the only file that talks to BeamNG.Earth means a second
adapter for normal BeamNG maps, where route coordinates are just level
coordinates, would make the rest of the mod work on any map.

### 5.3 Data files

Stored under the user folder so they survive mod updates:

```
<userfolder>/settings/earthTimeTrial/
  routes/<routeId>.json
  times/<routeId>.json
  import/<name>.json        routes to import (Create Route's Import lists them)
  export/<name>.json        routes saved from Export's Save to file
```

Route file:

```json
{
  "format": 1,
  "id": "3f1c9a2e",
  "name": "Col de Turini descent",
  "type": "sprint",
  "cpType": 1,
  "createdAt": "2026-11-19T16:00:00Z",
  "createdWith": { "mod": "0.1.0", "game": "0.40.x", "earth": "x.y" },
  "estimatedDistance": 812,
  "lastDriven": "2026-11-19T16:18:00Z",
  "checkpoints": [
    { "lat": 43.9772, "lon": 7.3895, "alt": 1607.0, "heading": 152.0, "width": 8.0 },
    { "lat": 43.9701, "lon": 7.3934, "alt": 1520.4, "heading": 0.0, "width": 8.0 }
  ],
  "trace": {
    "recordedAt": "2026-11-19T16:20:00Z",
    "length": 14912, "climb": 45.2, "descent": 1258.3, "minAlt": 385.1, "maxAlt": 1598.4,
    "points": [[43.977201, 7.389512], [43.976955, 7.389844]],
    "heights": [1598.4, 1597.9],
    "checkpoints": [0.2201, 0.5003, 0.7398]
  },
  "barriers": {
    "planner": 1, "madeAt": "2026-11-19T16:20:00Z",
    "sets": [
      { "cp": 2, "type": "onward", "lat": 43.97012, "lon": 7.39352, "alt": 1520.1, "heading": 241.5, "count": 3 }
    ]
  }
}
```

- `id` is random, so renaming doesn't break best times.
- The first checkpoint is the start. For a sprint the last checkpoint is the
  finish. For a circuit the first checkpoint is also the finish line, crossed
  at the end of every lap; there's no lap count (older files' `laps` is
  ignored).
- `estimatedDistance` is the route's length in whole metres (one lap for a
  circuit). Until the route has a map it's the straight lines from the start
  through each checkpoint, and for a circuit back to the start, written at
  every save (`recorder:estimatedDistance`); once a clean run records the
  map, it's the length that run measured (section 6.9). Routes saved before
  it have none. The route list's **Distance** order uses it.
- `lastDriven` is when a run on the route last started (the timer started on
  crossing the start line, finished or not), as an ISO time in UTC; the file
  is saved then. None until the route's first run. Saving an edit copies the
  value across from the file as it is, so editing never changes it, even when
  the edit clears the times. Not shown; the route list's **Last Driven**
  order uses it.
- `cpType` is the kind of checkpoint the route uses, by number
  (`routeStore.CP_TYPES`): 1, Simple, upright cylinders (section 6.3); 2,
  Gates, lines across the road square to each checkpoint's heading, drawn
  with the game's race markers (`routeStore.CP_GATES`; sections 6.3, 6.5).
  Chosen in the route form (section 4.2). A route without one is taken as 1
  when it's loaded, and written with it on its next save; a route with any
  other value is invalid.
- `width` is the checkpoint cylinder's diameter in metres.
- `heading` is a direction in degrees clockwise from true north, from 0 up to
  (not including) 360; 0 if missing. The start's is the car's heading when it
  was added, and after **Teleport** the car is set down facing it
  (section 6.7). Other checkpoints store the car's heading too (0 for GPS
  checkpoints); a route of gates lays each gate across its checkpoint's
  heading. Saving a route of gates gives a checkpoint with none (from the
  GPS and not set by hand in Advanced, or 0) the bearing from the checkpoint
  before it (the start: towards the next), so its gate lies across that line
  (`recorder:gateHeadings`); a heading set by hand is kept. On a Simple
  route they're unused. Values outside the range are wrapped into it
  (360 reads as 0, -10 as 350); one that isn't a number makes the route
  invalid.
- A checkpoint added from the GPS has no `alt` and `"needsAlt": true` until
  the car comes near and its altitude is measured, or drives through it on a
  run (section 6.6).
- `trace` is the route map (section 6.9), once a clean run has recorded
  it; none until then, and an edit that changes the course drops it:
  - `points` is the line as `[lat, lon]`, simplified (section 6.9).
  - `heights` is the altitude in m at 100 evenly spaced distances from the
    start to the end (the finish, or the lap's end).
  - `checkpoints` is how far along the route each checkpoint between the
    start and the end was passed, as a fraction of `length`.
  - `length`, `climb` (the smoothed rises added up) and `descent` (the falls)
    are in m; a map without `descent` (recorded before it was kept) has it
    worked out from `heights` when shown; `minAlt` and `maxAlt` are the
    smoothed altitude's lowest and highest.
- `barriers` is the plan of the barriers along the route map (section
  6.11), once a clean run has made one. It's only kept with the map: an edit
  that changes the course drops it with the map. `planner` is the version
  of the planner that made it (`barriers.PLANNER`); a plan by any other
  version is ignored and made again by the next clean run. `build` is the
  dev build that made it, if one did: a dev build with **Debug Barriers**
  on only uses its own plans (so each test build plans again without
  `planner` going up), and a release none of a dev build's. With it off, a
  dev build uses the planner's plan whichever build made it, and stores new
  plans with no `build`, as a release would. Each of `sets` is one row of barriers:
  - `cp` is the checkpoint nearest it (1 is the start), so rows can be
    found and edited by checkpoint later.
  - `type` is why it's there (`barriers.ROW_TYPES`, section 6.11), for
    filtering later.
  - `lat`, `lon` and `alt` are the row's middle, `heading` the compass
    direction its arrows point (the barriers lie along it), and `count` how
    many barriers it has, each its model's length (`barriers.LENGTHS`, else
    `barriers.LENGTH`), end to end.
  - `curve`, only on a bent row (a gentle bend's `bendOutside`), is the
    degrees each barrier turns from the one before, clockwise along its
    arrows.
- `format` lets us migrate old files later. A new field that's optional
  (`trace`, `barriers`) doesn't change it: a file without one reads as
  having none.

Exported route (Edit Route's Export; `transfer.lua`): the route file less
what belongs to one game only (`id`, `lastDriven`), and without `trace` and
`barriers` unless **Include the route map** was ticked. Import takes the same (a route
file as it is too: its `id` and `lastDriven` are dropped) and checks it as
strictly as it would be saved, refusing anything unknown, missing or out of
range: `format` 1; `name` 1 to 80 characters; `type` sprint or circuit; `cpType` 1 or 2 (1 if missing); at
least two checkpoints, three for a circuit; each checkpoint's `lat` (-90 to
90) and `lon` (-180 to 180), an `alt` (-9000 to 9000 m) or `needsAlt: true`
(not both), and an optional `heading` (any number, wrapped into 0..360;
0 if missing) and `width` (3 to 60 m; the default if missing);
`createdWith` with only `mod`, `game` and `earth`, as text; and a `trace`
with its required fields, 2 to 20,000 `[lat, lon]` points, 2 to 1,000
heights, and no more checkpoint fractions (0 to 1) than there are
checkpoints between its start and end; and `barriers` only with a `trace`:
a whole `planner` from 1, an optional `madeAt` and `build` as text, and at
most 2,000 `sets`, each with a `cp` that's one of the route's checkpoints, a
known `type`, `lat`, `lon` and `alt` in range as for a checkpoint, a
`heading` (wrapped into 0..360), a whole `count` from 1 to 20 and an
optional `curve` from -90 to 90. An older version
of the mod refuses an export with `barriers` (an unknown field); one
without the map still imports. The route gets a new id, and a name no route has
already (the case doesn't count): taken, it gets the next count after the
highest there is, " (2)", " (3)" and so on, replacing a count it already
ends in rather than adding another ("Turini (2)" comes in as "Turini (3)",
never "Turini (2) (2)"). Its `estimatedDistance` is worked out again (the map's length, or the straight
lines between its checkpoints). The import folder holds exported routes to
import from files: Import lists what's in it each time it opens (picked from
a list of the app's own, floating under its button as a select's would and
scrolling past six files: a `<select>`'s drop-down doesn't show in the
game's UI). A file whose route is imported is deleted from the folder (one
picked, then typed over or pasted over, is no longer the file's and stays).
The extension makes the folder when it loads if it isn't there (after
the default routes, as making it makes the user folder), so it's ready to
drop files in.

Save to file names its file after the route, with characters a file name
can't have (`/ \ : * ? " < > |`) as "-", no leading or trailing dots or
spaces, and at most 80 characters (`routeStore.FILE_NAME_MAX`). A name
already in the export folder gets " (n)" as an imported route's does, so no
file is overwritten. Only the user folder can be written (RESEARCH.md,
Files), so exports can't go anywhere else.

Files in either folder are read by name: any name ending `.json` (commas
and the like are fine), but nothing that leads out of the folder.

Default routes ship in the mod, as exported routes (JSON files) in
`lua/ge/extensions/earthTimeTrial/routes/`: data, not code (the game loads
only `.lua` files from the extensions folder), zipped in with the rest of
`mod/` by the build. When the extension loads and the mod's user folder
(`settings/earthTimeTrial/`) doesn't exist yet, its first run or after the
folder's been deleted, each file there is imported as Import does (checked
the same, a new id, a name no route has); a file that isn't a sound route
is skipped and logged to `beamng.log`. Saving them makes the folder, so they
only go in once. With no folder of defaults, or no files in it, nothing
happens.

Times file:

```json
{
  "format": 1,
  "routeId": "3f1c9a2e",
  "fastestRun": {
    "sunburst2/rally": {
      "name": "Hirochi Sunburst Rally",
      "total": 182.437,
      "splits": [31.20, 77.91, 140.03, 182.437],
      "date": "2026-11-19T16:20:00Z",
      "config": "vehicles/sunburst2/rally.pc"
    }
  },
  "fastestLap": {
    "sunburst2/rally": { "name": "Hirochi Sunburst Rally", "time": 59.402, "date": "2026-11-19T16:20:00Z", "config": "..." }
  },
  "history": [
    { "vehicle": "sunburst2/rally", "name": "...", "total": 190.112, "date": "..." },
    { "vehicle": "sunburst2/rally", "name": "...", "lap": 59.402, "date": "..." }
  ]
}
```

Records are per car: the model and config it was spawned from, taken from its
config path (`vehicles/bastion/sport_gt_A.pc` is `bastion/sport_gt_A`), so
different configs of a model, and same-named configs of different models,
keep separate records; comparing a pickup with a race car isn't useful. Each
record and history entry also keeps a readable `name` from the game's vehicle
info (`core_vehicles.getVehicleDetails`: the config's `Name`, e.g. "Bastion
Sport GT (A)", else the model's). A car whose parts were changed and not saved
as a config has no config path: its times aren't recorded, and the app says
so while approaching the start and at the finish. The car is read again at GO
(and after a reset or a vehicle change), so a setup changed before Start
counts. (Files from before used the model alone, e.g. `bastion`; those
records are simply not found now.) History keeps every run.

`fastestRun` is for sprints: the fastest run per car. `fastestLap` is for
circuits: the lap record per car. Circuits have no best total. Each hot lap
is saved the moment it's completed: a `{ vehicle, name, lap, date }` history
entry, and the lap record if it's faster. A finished sprint adds a
`{ vehicle, name, total, date }` entry.

## 6. Core logic

### 6.1 Session state machine

```
            load route
  IDLE ───────────────────▶ APPROACH ──(Start pressed)──▶ STAGED
   ▲                                                        │
   │                                                        │ countdown done
   │                                                        ▼
   │◀───────(abort)───────── FINISHED ◀──(last checkpoint, or Stop)── RUNNING
   │                                                        │
   └─────(teleport, vehicle change, reset in countdown)─ CANCELLED
```

- **APPROACH**: the start drawn (and the first Start of a loaded route can
  play the intro, section 6.10, before STAGED); HUD shows distance and direction to it. The **Start** button is enabled while the car is inside
  the start cylinder with speed under 1 m/s.
- **STAGED**: Start was pressed. The car is set down behind the start line
  (with **Reset Vehicle Position at Start**) and held still, the start is hidden, the first checkpoint is next, and
  after a 1 s pause the countdown runs.
- **RUNNING**: clock runs; we test the next checkpoint every frame. A reset
  adds the reset penalty (5 s) and the run carries on. A circuit
  stays here lap after lap, saving each lap as it's done, until **Stop**.
- **FINISHED**: a sprint reached its last checkpoint (write its result), or a
  circuit was stopped (its laps are already saved); show the summary and offer
  restart. Close goes back to APPROACH (the route's page), without a
  teleport; the route stays loaded.
- **CANCELLED**: show why for a moment; go back to APPROACH for the same
  route, where the player presses **Start** again. Aborting (the player's
  own choice) skips this and goes straight back to APPROACH, where "Run
  aborted" shows above the hint until Start is pressed.

### 6.2 Timing

- Advance the clock with the simulation time step from the GE update hook,
  not wall-clock time. That way pausing stops the clock and slow motion
  doesn't give a better time.
- When the car enters a checkpoint between two frames, interpolate the exact
  time using where on the segment it touched the cylinder. At 200 km/h and 60 fps the
  car moves about 1 m per frame, so without this our times would be off by up
  to ~17 ms.
- Show times to the millisecond, store full precision.

### 6.3 Passing a checkpoint

A checkpoint is an upright cylinder centred on its point: `width` across
(8 m by default) and standing on the ground at the checkpoint's altitude.

Clipping a checkpoint counts. Each frame we take the car's footprint (its
bounding box seen from above: a rectangle its length and width, turned with
the car) as it moves from last frame's position `p0` to this frame's `p1`, and
count the checkpoint as passed when:

1. any part of the footprint gets at least 10 cm inside the cylinder's circle
   in the horizontal plane (or already was), from any direction, and
2. the car's height at that moment is no more than 5 m below the
   checkpoint's altitude (`HEIGHT_TOL`; roads on lidar terrain aren't always
   where you expect) and no more than 100 m above it (`HEIGHT_ABOVE`, the
   checkpoint's own height), so a jump through it counts but a road high
   over it doesn't. A checkpoint still waiting for its altitude accepts any
   height. Being in the start, to press **Start**, keeps ±5 m.

The time is the moment within the frame when the footprint first got 10 cm
in. (The game's bounding box is a little bigger than the car itself; 10 cm
makes sure the car visibly clips the checkpoint.)
Testing the whole move, not just where the car ends up, catches a fast car at
a low frame rate that goes right through the cylinder in one frame. If the
game can't give the car's size, the car's position alone has to enter.

The start is the exception: to press **Start**, the car's position itself
must be inside the start (it's then set down behind the start line). On a
circuit, crossing the
start/finish line to finish a lap uses the footprint like any other
checkpoint.

Only the next expected checkpoint is tested.

**Gates** (a route with `cpType` 2) are lines instead of circles: through
the checkpoint's point, square to its `heading`, `width` long, with the same height
limits (`checkpointDetector`, a frame's `gate` direction).
A gate counts when any part of the footprint gets 10 cm over the line within
the gate's width (overlapping its ends by 10 cm), from either side; driving
along beside the line, however close, doesn't. Across, the footprint's
whole extent is used, a little generous for a car crossing at a slant. The
time is the moment within the frame it first got 10 cm over. To press
**Start** at a gate start, the car's position must be within its width,
from 10 m behind the line to 2 m past it (`START_BEHIND`, `START_AHEAD`).

Passing a checkpoint plays the game's own checkpoint sound
(`event:UI_Checkpoint` through `Engine.Audio.playOnce` on the interface
channel, as the game's race system plays it for its checkpoints, laps and
finish): every checkpoint, a sprint's finish and a circuit's start/finish
line included, once each.

### 6.4 Origin shifts and teleports

BeamNG.Earth tells us about both, so we don't have to guess from how far the
car jumped:

- While `api.rebasing()` is true, skip the checkpoint test and keep `p0` as it
  is. During those frames the vehicles are already in the new frame but the
  API's conversions are still in the old one.
- On `onBeamNGEarthRebased` with `purpose = 'rebase'`, bump `originEpoch`,
  recompute the game positions of cached checkpoints, and convert `p0` to the new
  frame (via `toGeo` before, `toGame` after). The run carries on.
- On `onBeamNGEarthRebased` with any other `purpose`, or on
  `onBeamNGEarthTeleported`, cancel the run.
- Also cancel on the game's vehicle-switch hook. Its vehicle reset/recovery
  hook doesn't cancel a run (section 4.3: resets are allowed), but does
  during the countdown.
- As a backstop, if the car moves more than `max(50 m, speed × dt × 3)` in one
  frame with no rebase in progress, nothing is tested across the move, and
  the run is cancelled unless the game reports a reset within 0.5 s (the
  reset hook can come just before or just after the frame that sees the car
  move). The app reports it as a vehicle reset.

### 6.5 Drawing checkpoints

Checkpoints are the game's
own race markers (`scenario/race_marker`, through `raceMarkers.lua`), the
ones its built-in races use: a Simple route's as its **cylinder marker**, one
cylinder `width` across with a ring at its foot, and a route of gates as its
side columns (see **Gates** at the end of this section). The one to go for
is red, the one after it dark grey, a sprint's finish blue and a circuit's
line green; once Start is pressed the start itself is no longer drawn. On
the route's page every checkpoint within 2 km is drawn, so the course can be
seen before setting off: the start green, a sprint's finish blue and the
rest dark grey. The markers fade by themselves: a cylinder is see-through
close up and more solid by 70 m away. Labels (START, `n/N`, LAP n, FINISH)
are drawn at eye level only with the **Show Checkpoint Labels** setting (off
by default).

Markers are objects in the world, not drawings, so they're made once and
kept: each frame the renderer declares the checkpoints to show, and
`raceMarkers` makes the new ones, moves or recolours the ones that changed
(a rebase moves every checkpoint's game position, so its marker follows on
the next frame), remakes one whose kind changed, removes the rest and
updates them all; a frame that shows none leaves none behind. They're all
removed when the extension unloads and when the level ends. The first error
making or updating one is logged to `beamng.log`.

**While making a route**, the start is green, a sprint's finish blue and
the rest red, all labelled, and a checkpoint being moved from the car shows
where it would go as a marker of its own (red, the start's green). Each
gate, and a Simple route's start, has a flat yellow arrow 1 m up showing the
way through (section 4.2, `renderer.drawArrow`).

**The finish of a sprint** is drawn like any checkpoint (passed the
same way, section 6.3), with a chequered flag inside it: a chequer of 0.5 m
black and white boxes, 8 across and 6 up, the top left one black (4 x 3 m,
10 cm thick; `renderer.FLAG_COLS`, `FLAG_ROWS`, `FLAG_CELL`), its centre
2.3 m above the finish's altitude (`renderer.FLAG_HEIGHT`; raised by the
finish ramp's height when there is one, section 6.10), turned to face the
car (square to the car's direction), and faint while the finish is the
checkpoint after next. `debugDrawer` has no
objects to parent, so it's a parent transform done by hand: the chequer is
laid out once in the flag's own frame (across and up from its centre), and
each frame only that frame (its centre and across direction) is worked out.
Circuits keep their start/finish checkpoint.

**Gates.** A route of gates uses the race markers' side column marker: a
column either side of the gate, `width` apart, across the gate's heading,
and a curved base between them, in the colours above. The columns thicken
with distance by themselves. A sprint's chequered flag is hung along the gate.
Only gates within 2 km of the car are shown.

**On the minimap.** The checkpoints are marked on the game's minimap too
(BeamNG 0.40's, which BeamNG.Earth uses), as its own races mark theirs, at
any distance (`minimapMarks.lua`): a gate as a short line between its
columns, a cylinder as a dot. In a run the one to go for is marked in its
colour (a gate's red, blue for a sprint's finish, green for a circuit's
line), with an arrow on the minimap's edge pointing at
it while it's off the map; the one after is grey, as its marker, full size
and as clear, with its own (grey) edge arrow, since it's often off the map;
the one to go for is drawn over it. On the route's page the start is marked with
its arrow and the rest paler (grey); while making a route every checkpoint is marked in
its marker's colour, with no arrows. The minimap draws itself and calls the `onDrawOnMinimap` hook each
frame; the marks are collected each of our frames while drawing and drawn
from there with the minimap's own helpers (`ui_apps_minimap_utils`), so a
frame that marks nothing leaves nothing. Without the minimap nothing is
drawn. The first error drawing them is logged to `beamng.log`.

Redrawing every frame means origin shifts and streaming never leave stale
objects behind, and there is no cleanup to get wrong. If it looks too much like
a debug tool, v2 can spawn real objects.

Checkpoints are only drawn within 2 km of the car. Beyond that the HUD arrow is
enough.

### 6.6 Checkpoint altitudes

A checkpoint added from the car takes the car's altitude. One added from the
GPS has none at first, because its terrain usually isn't loaded yet. Asking
for the ground height from a fixed guess doesn't work: a downward search that
starts below the road (on any road higher than the guess) finds nothing, or
the flat game floor, which reads as an altitude near 0 m. That put an early
version's checkpoints hundreds of metres underground, invisible and impossible
to trigger.

So, once a second while a route is loaded and the world is ready:

- For each checkpoint within 150 m of the car, if it needs an altitude, search
  down for the ground from 100 m above the car (`be:getSurfaceHeightBelow`).
- Accept the result only if it's plausible for the checkpoint's distance from
  the car: within 50% of that distance, plus 20 m, of the car's altitude.
  Otherwise keep waiting and try again.
- A saved altitude that fails the same test is measured again, and replaced
  only if a measurement that passes the test differs from it by more than
  5 m (`REMEASURE_TOL`), so routes saved with a bad altitude repair
  themselves. It's never dropped: on a steep road with hairpins the car can
  be close to a checkpoint and well below or above it, with its altitude
  still right (the measurement then agrees, or fails the test itself).
- When anything changes, save the route.

And whenever the car drives through a checkpoint that still has no altitude
during a run (the start at GO, each checkpoint and the finish as it's
passed), that checkpoint takes the car's altitude there, as **Add from vehicle**
does, and the route is saved (logged to `beamng.log`). So a checkpoint never
keeps `needsAlt` once it's been driven through, even if the measurement
above never succeeds for it.

### 6.7 Placing the car at the start

BeamNG.Earth's public `teleport` takes no heading, so after **Teleport to
start** (and Restart after a sprint), once `onBeamNGEarthWorldReady` says the
world is there and it's ready, the mod places the car itself. Pressing
**Start** places the car the same way, after driving in too, before the
countdown begins, so every start is from the same spot:

1. Take the start line (section 4.3: across the front edge of the start; a
   gate start's line is the gate itself; square to the start's `heading`, checkpoint 0's: the car's heading when
   the start was added; 0, north, if missing) and the car's footprint (its
   bounding box from above, section 6.3).
2. Work out where the car goes: facing along the heading, centred across the
   start, with the front of its footprint 25 cm behind the start line
   (`checkpointDetector.START_GAP`, in Lua). The footprint is a little bigger
   than the car, so the bumper itself is a bit further back. The footprint's
   centre isn't at the car's position, so its offset is turned to the new
   heading first.
3. Set the car down there, turned to the heading, in one call, the way
   BeamNG.Earth sets the car down after its own teleport (`spawn.safeTeleport`
   with `quatFromDir`, which drops the car onto the ground). After a
   teleport, that's the only move besides BeamNG.Earth's own.

From Start until GO the car is held still with the game's own countdown
freeze: the vehicle controller's `setFreeze(1)`, as the game's scenarios use
for their countdowns, which locks the transmission so the car can't move
while the engine still revs. It follows the run's state every frame, so
every way out of the countdown (GO, a cancel, closing the route, switching
cars) lets the car go (`setFreeze(0)`), and so does unloading the mod. Our
placement's reset clears the freeze, so it's applied again when that reset
comes in.

After **Teleport to start** (and Restart after a sprint), the car is held
the same way where it's set down, so it can't roll away on a steep road,
until the player does anything with it: throttle, brake, steering, clutch,
handbrake (any of them moving more than 0.05 from where they were when the
hold began, `HOLD_TOUCH`) or a gear change. While held, the car reports its
controls every 0.1 s (`electrics.values`' `throttle_input`, `brake_input`,
`steering_input`, `clutch_input`, `parkingbrake_input` and `gearIndex`).
Pressing **Start** hands over to the countdown's hold; a cancel, a restart,
the player's own reset, switching cars or closing the route ends it too.

`safeTeleport` resets the car, which fires the game's reset hook. The reset
that follows our own placement (within 1 s) isn't treated as the player's:
it would cancel the countdown that pressing Start begins.

If the start line or the footprint isn't available, the car is just turned where it
stands (the heading converted to a game direction at the car, allowing for
the small angle between true north and the game's north away from the
origin).

No message follows: the car is at the start, and the app's own hint says what
to do next.

### 6.8 Moving GPS checkpoints onto the road

With the `roadSnapGps` setting (off by default; experimental), a checkpoint
added from the GPS, or moved there in its edit dialog, is put on the centre
line of the nearest road instead of exactly at the destination
(`roadSnap.lua`), as BeamNG.Earth's own navgraph places points:

1. The game's road graph, where the world has streamed in round the
   destination (it only holds the roads near the car): the destination
   projected onto the nearest road segment (`map.findClosestRoad`), if
   that's within 20 m (`roadSnap.SNAP_MAX`).
2. Otherwise BeamNG.Earth's planned GPS route to the destination: its last
   point is where OSRM put the destination on the road, used if within
   150 m (`ROUTE_MAX`) and the route is this destination's. While the route
   is still being planned, the app asks to try again in a moment.
3. Otherwise the checkpoint stays at the destination.

It's the centre line of the road, not of a lane: the graph has a road's
middle and its width, not its lanes. The app's message says what happened
("Moved 12 m onto the road", "No road close by: ..."). The destination
itself is remembered (not saved), so **Add from GPS** still waits for a new
one.

### 6.9 The route map

A route's map and height graph come from its first clean run, or, for a
new route, from making it (below) (`trace.lua`, pure Lua). From GO, each frame, the car's position
(BeamNG.Earth's `pose`: lat, lon, alt) is kept every 10 m travelled, by
distance, not time, so the points are evenly spaced at any speed, and again
at each checkpoint passed. It runs to the finish (a sprint) or the end of
the first lap (a circuit). Nothing is kept if the run isn't clean: a reset
(which otherwise lets a run carry on), a jump of more than 50 m between two
frames (a teleport), the run cancelled or aborted, Start pressed
again, or a circuit stopped before its first lap is done; nor if it's under
50 m. The next run tries again; once a route has a map, runs don't record.

At the end it's boiled down:
- the line simplified with Douglas–Peucker in local metres: no point within
  2 m of the line between its neighbours (`trace.SIMPLIFY`; 4 m before,
  which could smooth a junction's turn away: maps recorded then keep their
  4 m line until recorded again). A twisty 15 km road comes to a few
  hundred points, a straight to two.
- the altitude smoothed over 50 m either side, so bumps don't count as
  climbs: the climb is its rises added up and the descent its falls, and
  it's kept at 100 evenly
  spaced distances for the graph
- where each checkpoint between the start and the end was passed, as a
  fraction of the length

It's saved in the route file, as `trace` (section 5.3), and the length it
measured replaces the route's `estimatedDistance`; "Route map recorded" shows. The extension sends the route page the line
and the route's checkpoints in local metres round the line's centre
(`trace.forUi`), not during a run; the app fits them to the panel, north up.

**While making a new route** (section 4.2) the same trace is kept from the
start placed from the car, a mark at each checkpoint added from the car,
and each of those remembered as where it may end (`trace:endHere`). On
Save, a sprint's is cut back to its last checkpoint (`trace:cut`, what was
driven after it dropped) and finished there; a circuit's is finished where
the car is if that's within the start's width, else not kept. It's then
boiled down as above and saved with the route ("Route saved: *name* (map
recorded)"), with its plan of the barriers on a route of gates (section
6.11). What cancels it is in section 4.2; the log says why ("New route: map
cancelled (vehicle reset)").

An edit that changes the course deletes the map (section 4.2), and the next
clean run records it again; **Reset Map** on Edit Route clears it (and the
barriers' plan) on purpose; deleting a route deletes its map.

`beamng.log` notes each step, so a missing map can be traced: when a route
is loaded, whether its map loaded (and how many points) or why not (none yet,
unreadable, no points, too few points); when a run's map is
saved, or not kept (a jump, or too short), or couldn't be saved; and when an
edit clears it.

During a run, the compass tab's course map (section 4.1) draws the same map
with the car on it: the car's lat/lon put into the map's metres
(`trace.onMap`), its heading the bearing to a point 10 m ahead of it. A
route with no map yet shows its checkpoints' markers joined by a faint dashed
straight line (`trace.fromCheckpoints`).

### 6.10 Cutscenes

With **Enable Cutscenes** (section 7). The shots are plain maths in
`cutscene.lua` (tested), its constants at the top for tuning; the
extension shows them through its own hidden global camera mode
(`core/cameraModes/earthTimeTrialCutscene.lua`: an eye, a point to look at
and a field of view, `FOV` 55°), keeping the eye at least 0.8 m above the
ground (`CUT_ABOVE_GROUND`). Which side each shot comes from, and by how
much, is random, from the cutscene's own random numbers seeded from the
clock (the game never seeds `math.random`).

**The intro**, on a route's first Start since it was loaded (not on
restarts), the car held still in the start:
1. Shot 1 (`SHOT1`, 5 s): from high above and behind the car (`HIGH_BACK`
   / `HIGH_UP`, 20 m / 20 m), 15° to 35° off to one side, looking down at
   it, craning down and in to `LOW_BACK` / `LOW_UP` while swinging 15°
   round (`SWING1`), the view rising towards the horizon only as far as
   keeps the car in frame (`KEEP`).
2. Shot 2 (`SHOT2`, 3 s): a cut to close in (`NEAR` 5.5 m from the car's
   middle, `NEAR_UP` 1.2 m up) at a front three-quarter, 40° to 60° off head
   on, swinging round to 10° to 20° off it: nearly, not quite, head on.

Then the player's camera comes back (the free camera where it was, if it
was free) and the countdown begins. Pressing Start again, or switching
camera, skips it; closing the route, switching vehicles or leaving the
level ends it.

The game's UI stays on: during the intro the app hides its own panel and
every other element on the page (`opacity: 0`, which a child can't undo as
it can `visibility`), and from 2 s (`TITLE_AT`) until the cut to shot 2
shows the route's name over the middle of the screen, in the countdown's
font at a tenth of the screen's height, faint white, wrapping in the
middle of the screen. The game's minimap is drawn in Lua through imgui,
not on the page, so its drawing function (`ui_apps_minimap_minimap.onUpdate`)
is taken off for the intro and put back as it was.

**A sprint's finish**: the game drops at once to quarter speed (`SLOWMO`,
`simTimeAuthority`; "PB!" shows as usual), and after 2 s (`SIDE_AFTER`)
cuts to a side-on shot for 4 s (`SIDE_SHOT`): beside the car, 3 m out from
its side (`SIDE_GAP`, close so it's less likely to be inside a building),
level with its middle (`SIDE_UP`), keeping that offset as the car rolls
on, looking at it. Then normal speed and the car's camera come back (also
on Restart, Close or the route closing). All in real seconds. Circuits
have neither.

### 6.11 Barriers (experimental)

With **Enable Barriers** (section 7), on a Gate route only (its `cpType`; a
Simple route, or one saved before checkpoint types, has none). At a turn
where the way on isn't clear, rows of the game's concrete arrow barrier
(`/art/shapes/race/s_concrete_arrow_barrier.dae`, RESEARCH.md, Props) stand
across the roads a driver could run on into, their arrows pointing the way
the route goes; optionally, rows on the outside of sharp bends and across
every road off the route too. With a route loaded (before Start too, so
they're seen on the way to it) and while making or editing one (while the
form's type is Gates). `barriers.lua`: the planning is pure Lua on plain
tables (tested, `tests/barriers_spec.lua`, with real roads in
`tests/barriersRoads.lua`), the game's parts (the road graph, the objects,
the collision rebuild, the ground) coming in through `setGame`; its
constants are at the top for tuning.

**Where the turns are.** With the route map (section 6.9), every turn of
its line of at least `TURN_MIN` (45°): bends of the line within
`CORNER_JOIN` (40 m) of each other, the same way, are one turn. Without a
map, each checkpoint, its turn worked out from the checkpoints either side.
A turn's junction is found on BeamNG.Earth's road graph by shape, not by its
links (RESEARCH.md, The road graph): a node with three or more roads near
the line, else the bend itself; the roads leaving it are where the graph's
pieces near it cross a circle `ARM_RADIUS` (18 m) round it, grouped by
direction (pieces within `ARM_JOIN`, 25°, are one road: a divided road's
sides), and only those joined to the road the route drives. A slip road
sharing the arm the route arrives or leaves by, but clear of the line where
it crosses the circle (by its own half width and `ON_ROAD`, 3 m), is a road
of its own.

**What's blocked at a turn**, each row across a road's mouth, `MOUTH_GAP`
past the widest road's edge, as wide as the road it stands across (its own
link's width, `inRadius`/`outRadius`, not the junction node's, which is as
wide as its widest road), at most `MAX_PER_ROAD` (6) barriers, each row a
`type` (`barriers.ROW_TYPES`):
- `onward`: the road straight on (within `STRAIGHT_ON`, 30°).
- `bendExit`: roads between straight on and the road taken: the outside
  of a hairpin or sharp bend. Roads further round the other way than
  `FAR_SIDE` (40°) are left open: nobody runs on into them.
- `tHead`: with no road straight on, a row straight ahead past the far side
  of the road turned onto (the head of a T).
- `bendSide`: where the roads in and out run within `BEND_THROUGH` (45°)
  of straight through the junction (a bend through it, not a T), no head
  row; instead a row across a side road off the outside of the bend, if it
  leaves within `SIDE_MAX` (115°) of straight on.
- `offTrack`: turning onto a road `ROUGHER` (0.3) less drivable than the
  one arrived on (a dirt track off a made road), the roads about as drivable
  as the one arrived on are blocked whatever their angle, their arrows
  pointing to the track.
- `bigJunction`: junctions of a turn within `BIG_JUNCTION` (30 m) of each
  other are one big junction, with one long row of up to `MAX_LONG` (8)
  straight ahead past the turn instead, as wide as the road surface there.
- Roundabouts (a closed loop of one-way roads, round enough and at most
  `RING_MAX` 500 m round): `ringArm` across each road off that the route
  passes, `ringPast` across the ring past where the route leaves it; and
  where it joins, `ringIsland`, a row on the island straight ahead (an
  island `RING_ISLAND_MIN`, 4 m, or more in radius; placed by its size,
  small, medium from `ISLAND_MEDIUM` 10 m, big from `ISLAND_BIG` 25 m), or
  `ringBehind` across the ring behind (a smaller one, that can be driven
  over).

Rows are left out where a barrier end is within `LINE_CLEAR` (2.5 m) of the
route's line, on top of another row (`ROW_OVERLAP`, 2 m), or more than
`MAX_ROWS` (3) at a turn; and a turn where another part of the route (more
than `OTHER_GAP`, 150 m, along it) passes within `CROSS_NEAR` (25 m) gets
none: the route crosses itself there, and barriers would block its other
part.

**Bend barriers** (`bendOutside`, optional: **Bend Barriers**). At a turn
of the route's map of at least `BEND_MIN` (40°), unless it's gentle for its
turn (`BEND_GRADUAL`), a row on its outside, straight ahead of the way in,
showing the way it turns: `BEND_COUNT` (2) barriers, or up to `BEND_MAX` (3)
on a gentle bend (`BEND_GENTLE`, 20 m round or more), there turned round
with the road, at most `BEND_CURVE_MAX` (20°) each from the next. Its face
`BEND_BACK` (1 m) back from the road's edge, or at the edge where the ground
drops `BEND_DROP` (1.5 m) or more beyond it; none where the road carries on
more than `BEND_REACH` (40 m) ahead.

**Exit barriers** (`sideExit`, optional: **Exit Barriers**). At every
junction the route's line runs through, the game's concrete race barrier
(`/art/shapes/race/s_concrete_race_barrier.dae`, 3.07 m long) across every
road off it but the two the route takes, its lines pointing the way the
route goes on: `EXIT_FEWER` (1) fewer barriers than a row straight on across
that road would have, at least one and at most `EXIT_MAX` (3). One-way roads
are blocked either way (a time trial needn't keep to the rules of the
road); tracks aren't (only roads at least `EXIT_DRIVE`, 0.3, drivable). A
road is left open:
- joining from behind: where its row stands, the road runs back
  `EXIT_LEAN` (5°) or more past square to both the way the route arrives
  and the way it leaves (the row's arrows would lean that far away from the
  route). Judged by the road, not the arrows: for a road nearly straight
  back, which way they point is a toss-up. Both ways: at a turn, a road on
  its far side is square to the one and well behind the other;
- leaving on the side arrived from, within `EXIT_BACK_SIDE` (90°) of the road
  arrived on, and further out (`EXIT_OUT_FROM` to `EXIT_OUT_TO`, 10 to 30 m
  past `ARM_RADIUS`) running within `EXIT_ALONGSIDE` (35°) of it: a slip
  road curving round to join from behind;
- where its row would have a barrier end within `LINE_CLEAR` of the route's
  line (where the line runs off its road's middle, the road it's on can be
  taken for another);
- where another row's barrier, not an optional one's, stands within
  `EXIT_COVERED` (4 m): a turn's rows block it already;
- at a junction another part of the route passes (as for a turn).

**Standing them.** Barriers are `TSStatic` objects, each on the ground
(`be:getSurfaceHeightBelow`, from `GROUND_ABOVE`, 3 m, above where it's
planned, down to `GROUND_REACH`, 5 m, below; measured when it's made, and
again if its plan moves it more than `REGROUND_MOVE`, 4 m), tilted to
follow the ground along it, or level at the lowest of its three
measurements where the ground isn't a plain slope or is steeper than
`TILT_MAX` (15°). The log counts those with no ground found under them. A
static made mid-game is only solid after `be:reloadCollision()`, which
rebuilds the whole world's collision, so changes are batched into one
rebuild once nothing has changed for `REBUILD_AFTER` (0.5 s): at once for a
change within `REBUILD_NEAR` (200 m) of the car, else at most every
`REBUILD_FAR_EVERY` (5 s), so barriers coming in far ahead don't hitch the
game. A new barrier where one stood before waits for the rebuild
(RESEARCH.md, Props).

Barriers stand within the player's **Barrier Distance** of the car (300 to
900 m, 600 m by default: `SHOW_RANGE`; never past `RANGE`, 900 m, nor the
level's visible distance), kept until `RANGE_KEEP` (100 m) further; the
graph only holds the roads near the car, which BeamNG.Earth drops past
about 960 m. Exits are planned as they're driven only within `EXIT_RANGE`
(300 m). Planned again every `PLAN_EVERY` (1 s), and at once after a rebase,
keeping a plan made with the car nearer.

**A route's stored plan.** Working the turns out each time costs time
and depends on which roads have loaded, so a route keeps its plan, in its
route file as `barriers` (section 5.3), made by its first clean run with
a map, or while a new route is made (below). From GO on a Gate route's run
with no plan by the current planner (`barriers.PLANNER`, raised when a
release's planner moves or adds barriers; in a dev build with **Debug
Barriers** on, by this build too: section 5.3), barriers on or
off, each turn, roundabout and junction is planned once, with the car
within `SAVE_NEAR` (200 m) of it, so its roads are there; on the run
recording the map (section 6.9), from the map so far, once `SETTLED`
(100 m) of it has been driven past the turn. Optional rows are planned and
kept whatever their settings, so they're there when turned on. Each row is
kept relative to the checkpoint nearest it, so a rebase moves it with the
checkpoints; a row kept twice (within `SET_SAME`, 1 m, the same type, facing
the same way) is kept once. At the clean run's end (a sprint's finish, a
circuit's first lap; after the map's saved) the plan is checked against the
whole map: rows where the route crosses itself are left out, rows kept
before the map past them was settled are checked again, and if every turn
of the map was planned (one needing no barriers counts), the rows are saved
as sets, their positions and the way their arrows point in lat, lon and
compass degrees. Otherwise nothing is saved, barriers are planned as
they're driven, and the next clean run tries again. A reset, cancel or
restart drops the plan being kept. "Planning barriers" shows on the run's
panel while one's kept (section 4.3).

While a new route is made and mapped as it's made (sections 4.2 and 6.9), a
plan is kept the same way from the map so far, whatever the kind of
checkpoint chosen; on Save it's checked against the whole map as at a
run's end and stored with the route if it's a route of gates (`storePlan`,
shared with a run's `keepBarriers`). Cancelling the map drops it.

A route with a plan stands its sets as they are within range, planning
nothing; a set only once the road graph has a road within `STORED_ROAD`
(25 m) of it, so its ground has loaded to stand it on. Editing it too,
until the edit changes the course (which drops the plan with the map).
With **Enable Barriers** off, nothing is stood, and a route's plan is left
in its file, unused; a run still keeps a plan, so it's ready when they're
turned on. A route switched to Simple keeps its plan, unused.

`beamng.log` says what happened at each turn and junction as it changes
(its turn, roads, rows and why, and roads left open), where the plan came
from, and whether a run's plan was stored. With **Debug Barriers** (a dev
setting, section 7) the same show on screen, each barrier's arrows and its
turn's label are drawn over it, and the roads round each turn and
checkpoint near the car are saved to
`settings/earthTimeTrial/barriers_debug.json`, to replay a turn outside the
game.

### 6.12 The finish ramp (experimental)

With **Enable Finish Ramp** (section 7, on by default), a sprint's finish has
the game's Metal Ramp (`metal_ramp`, a prop spawned as a vehicle) on its
line to jump, whether or not cutscenes are on; with them, the jump lands in
the finish's slow motion (section 6.10). `finishRamp.lua`: it's spawned once
the car, heading for the finish, is within `SPAWN_WITHIN` (300 m) of it (by
then the ground there has streamed in, so it lands on the road), facing the
way the route arrives (a gate's heading, else the finish's own, else from
the checkpoint before), its centre `PAST_LINE` (4 m) past the line less its
own length, `LIFT` (5 cm) above the ground; not while the finish waits for
its altitude. Once spawned its length and height are measured; the height
raises the finish's chequered flag (section 6.5). It's removed when the run
ends (restart, a new run, the route closed, the level ending), and when the
settings are saved with it off. In a dev build, **Place Ramp at Finish when
Editing** puts it on a sprint's finish while making a route, placed as in a
run.

## 7. Settings

Saved in `settings/earthTimeTrial/settings.json` (missing or unreadable values
fall back to the defaults). The same file keeps what the app was last left
showing, so it lasts between play sessions: `timesOpen` (the timing list
opened with its button), `mapOpen` (the compass tab's map) and `collapsed`
(the app minimised to its nav bar), all false
at first. Those aren't settings and aren't in the dialog
(`settings.UI_DEFAULTS`). The gear button in the app's nav bar opens a
settings dialog in the app's panel, like the one for making a route:

Set into the panel like the timer's screen (the same dark inset face,
shading, rim, lip and glare), in three sections, **Driving**,
**Checkpoints** and **Props** (and **Dev** in a dev build),
a line under each but the last, each setting's grey note
wrapping to fit:

- Driving: **Enable GPS route for next checkpoint** (on; the GPS follows
  mapped roads), with "Can be unreliable off-road and on tracks" below in
  smaller grey: `gpsToNextCheckpoint`
- Driving: **Reset Vehicle Position at Start**, with "Lines your vehicle up
  behind the start line" below in smaller grey (on): `placeCarAtStart`. Pressing
  **Start** sets the car down behind the start line (section 4.3). Setting
  it down can upset some cars, so it can be turned off; the car is then held
  where it stopped. **Teleport** still places the car either way.
- Driving: **Hide Sector Times when Hot Lapping**, with "Lap times only in
  the timing list" below in smaller grey (on): `hideSectorTimes`. A
  circuit's timing list shows lap rows only (section 4.1, the timing list).
- Driving: **Enable Cutscenes**, with "Route intro and a slow-motion sprint
  finish" below in smaller grey (on): `freeCameraAtFinish` (the key kept
  from the free camera at the finish it replaced, so the choice carries
  over). The intro on a route's first Start, and the slow motion and
  side-on shot at a sprint's finish (section 6.10).
- Checkpoints: **Show Checkpoint Labels** (START, 1/5, FINISH in a run), with
  "Always shown when making routes" below in smaller grey (off): `showLabels`
- Checkpoints: **Default Checkpoint Width**, a number field rather
  than a box, its name and field lined up with the boxes' labels, in metres
  (8 m; whatever the game's units, as every height, width and distance typed
  in the app): `checkpointWidth`, 3 to 60 m
  (`settings.RANGES`; out of range the field turns red with the range beside
  it and isn't taken). Checkpoints added from then on (Add from vehicle, Add
  from GPS, on Create or Edit Route) get this width; ones already placed
  keep theirs.
- Checkpoints, last: **Use Road Graph**, marked *Experimental* in yellow, with "Moves GPS
  checkpoints onto the nearest road's centre" below in smaller grey (off):
  `roadSnapGps` (section 6.8)
- Props: **Enable Barriers**, marked *Experimental* in yellow, with
  "Concrete barriers across wrong turns (Gate routes)" below in smaller grey
  (on): `barriers`. Barriers across the roads off a Gate route's turns
  (section 6.11); off, none are stood, and routes' stored plans are unused
  (a run still keeps one).
- Props, under it and indented (greyed out with it off): **Bend Barriers**,
  with "Show the way round sharp bends" below (on): `bendBarriers`, the rows
  on the outside of sharp bends; and **Exit Barriers**, with "Block every
  road off the route" below (on): `exitBarriers`, the rows across every
  road off the route (section 6.11). Off, those rows are still planned and
  kept, just not stood.
- Props: **Barrier Distance**, a number field like Default Checkpoint
  Width, lined up with it, in metres (600 m), with "How far ahead barriers
  appear (300-900m)" below, the range from `settings.RANGES`; greyed out
  with barriers off: `barrierDistance`,
  kept in whole metres, 300 to 900 m (`settings.RANGES`). Barriers stand
  within this of the car (section 6.11).
- Props, last: **Enable Finish Ramp**, marked *Physics Object* in yellow,
  with "A jump ramp on a sprint's finish line" below (on): `finishRamp`. The
  Metal Ramp on a sprint's finish, with or without cutscenes (section 6.12).
- Dev, only in a dev build (any version but a release's plain X.Y.Z;
  `settings.DEV_KEYS`, read as off in a release): **Place Ramp at Finish
  when Editing** (off): `devRampWhenEditing`, the Metal Ramp on a sprint's
  finish while making a route; and **Debug Barriers**, with "Labels, arrows,
  on-screen notes and barriers_debug.json" below (off): `devBarrierDebug`
  (section 6.11), `beamng.log`'s barrier lines written either way; and
  **Barrier Planner Version**, a number field, blank by default, with "Plan
  and store as a release with this version would; blank: this build only"
  below: `devBarrierPlanner` (0 when blank, 1 to 999). Set, runs use and
  store plans as that release's planner would (no `build`), to map routes
  for a release before it's out. Blank, a dev build plans as this build's
  planner: with **Debug Barriers** on, plans for this build alone; off,
  using and storing them as a release would (section 5.3).

Settings the mod no longer has (**Use Arrows** and **Use Debug Cylinders**,
removed in 1.5) are ignored when the file is read: only the keys in
`settings.DEFAULTS` and `UI_DEFAULTS` are kept.

**Save** (left) is enabled only when something differs from what's saved; it
saves and leaves the panel open. There's no Close: it's a tab like the
others, and going to another tab drops unsaved changes. As with the route form, the unsaved values are kept in the
extension, so opening the map or a menu doesn't lose them.

Planned:

- countdown on/off and length (3 s)
- key bindings (abort, restart)
- show next-but-one checkpoint (on)

## 8. Project layout

```
earth-custom-time-trials/
  docs/DESIGN.md
  mod/                                  # zipped into earth-custom-time-trials.zip
    lua/ge/extensions/earthTimeTrial.lua
    lua/ge/extensions/earthTimeTrial/
      geo.lua  routeStore.lua  recorder.lua
      session.lua  checkpointDetector.lua  heights.lua  renderer.lua  raceMarkers.lua  minimapMarks.lua  settings.lua
      finishRamp.lua  roadSnap.lua  trace.lua  transfer.lua  cutscene.lua  barriers.lua
      routes/                           # default routes (exported JSON), imported on the first run
    ui/modules/apps/EarthTimeTrial/
      app.html  app.js  app.json
    scripts/earthTimeTrial/modScript.lua   # loads the extension
    lua/ge/extensions/core/input/actions/earthTimeTrial.json
    lua/ge/extensions/core/cameraModes/earthTimeTrialLook.lua   # the gate edit's orbit camera
    lua/ge/extensions/core/cameraModes/earthTimeTrialCutscene.lua   # the cutscenes' camera
  tests/                                # plain Lua, run outside the game
    checkpointDetector_spec.lua
    heights_spec.lua
    session_spec.lua
    renderer_spec.lua
    raceMarkers_spec.lua
    minimapMarks_spec.lua
    settings_spec.lua
    finishRamp_spec.lua
    geo_spec.lua
    trace_spec.lua
    transfer_spec.lua
    cutscene_spec.lua
    barriers_spec.lua  barriersRoads.lua   # barriersRoads: real roads from the game, for the specs
  tools/
    build.py                            # zips mod/ into dist/
  CHANGELOG.md                          # what's new in each release
  .github/workflows/
    ci.yml                              # specs, syntax checks, the zip, on every push
    release.yml                         # a vX.Y.Z tag: checks, zip, GitHub release
```

`checkpointDetector`, `session` and the pure-math parts of `geo` don't touch any
game API, so we can unit test them with plain Lua (busted, or a tiny runner)
on CI. Only `renderer`, the UI and the `geo` adapter itself need the game to
test.

The build is a Python script (`tools/build.py`, standard library only) so it
runs the same on Windows and Linux. It zips `mod/` into
`dist/earth-custom-time-trials.zip` with the game folders (`lua/`, `ui/`, `scripts/`) at
the top of the zip, as the BeamNG.Earth Add-ons page requires, and
`README.md`, `CHANGELOG.md` and `LICENSE` from the repo's root beside them
(loose files at a mod zip's top are harmless: the game only looks in its
folders). It also stamps
the mod version into the zip (`version.lua`: the version, when it was built
and the commit): `--version` if given, else `git describe` from the latest
`vX.Y.Z` tag (`0.2.0-4-gabc1234`), else `0.0.0-dev`. There's no version file:
the tag is the one source. With `--install` it copies the zip into the
game's `mods` folder for quick testing.

Releases are made by pushing a `vX.Y.Z` tag: the release workflow runs the
same checks as CI, builds the zip with the tag's version and publishes a
GitHub release with it attached (always `earth-custom-time-trials.zip`, so an update
replaces the old zip in `mods/`), its notes the version's section of
`CHANGELOG.md` with the README's Install section under them in a block
that opens on a click (`<details>`), so every release says how to install
it. A suffixed tag (`-beta.1`) is a pre-release; a tag with no
changelog section fails before anything is published. The changelog's
entries for a release are written when it's prepared, player-visible
changes only.


## 9. Milestones

**M1: First working version.** The whole core loop, playable end to end:
- route creation in the app's panel with **Add from car** and **Add from GPS**, removing checkpoints,
  and **Save** with **Circuit** (per-checkpoint width is stored but
  not adjustable in the UI for now)
- route list sorted by its sort menu (nearest first by default), with Drive and Edit; Delete on Edit Route
- **Navigate to start** and **Teleport to start**
- running sprints, and hot lapping circuits until **Stop**: start checkpoint
  and **Start** button, countdown, checkpoints drawn, checkpoint detection,
  timer in the HUD
- splits, result screen, and personal bests per vehicle saved to disk
- cancel rules (vehicle switch, teleport), resets allowed, and rebase handling

**M2: Polished v1.**
- live split deltas against your best (green/red)
- off-screen arrow to the next checkpoint
- settings (countdown, key bindings for abort/restart)
- run history and a splits table per route
- packaged zip with install steps
- share routes by copying a small JSON file or a code
- draw the route on the minimap
- a time penalty system for resets (done: 5 s a reset)
