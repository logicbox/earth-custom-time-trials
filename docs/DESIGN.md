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
| `pose()` | The car's `lat`, `lon` and `alt` (metres above the WGS84 ellipsoid) for **Add from car**. |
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

Hover tooltips (an HTML `title`) don't show in the game's UI, so they're no
help to the player: a long name cut short with … just stays cut short.

Players only ever see the word "checkpoint" (the start and finish are
checkpoints too). That a checkpoint is a cylinder is an implementation
detail (section 6.3) and never appears in the UI.

Everything inside the mod (route files, the Lua code, this document) uses
metres. Distances shown to the player follow the game's own **Unit system →
Length** setting: the UI app formats them with the game's global `UiUnits`
(`UiUnits.buildString('length', metres, decimals)`, as the stock apps do), so
metric players see m and km and imperial players ft and mi. The app never
hardcodes metric or imperial, and has no units setting of its own. If
`UiUnits` isn't there, it falls back to metric.

### 4.1 HUD

A UI app with:

- the main time, large and right aligned (tenths only, cut off rather than
  rounded, to keep the updates light; the list below shows milliseconds): for
  a sprint the time since GO, for a circuit the current lap's time. It's in
  the game's own seven-segment font, Digital, like a stopwatch, spaced out a
  little and as big as still fits a 10-hour time (602:05.9) on one line at
  the app's default width (68 px). Its colon and point are drawn as small
  squares (inline SVG), slanted like the font's segments (Digital's own
  colon is a bar and its point cramped). It sits in a box made to look a
  little like a screen, subtly: a darker face set into the panel (inset:
  shaded inside along the top and left; outside, a dark rim along the top
  and a faint light lip along the bottom; corners rounded 6 px) and a faint diagonal glare across
  its upper part, as if it reflected the light (a white gradient at about
  4-9% opacity over the digits). The box is no taller than the digits'
  line, so the folded panel keeps its 139 px
- times are shown short, with no leading zeros except one before the point
  under a second: 1:10.343, 1:05.300, 12.345, 1.233, 0.999 (the big timer the
  same in tenths: 1:10.3, 1.2, 0.9); time columns are right aligned with
  even-width digits
- `Checkpoint n / N` (sprints) or `Ll Sector n/N` (circuits, e.g. `L2 Sector 1/3`): the
  number of the checkpoint being driven towards, matching its in-world label.
  A sprint with a start, one checkpoint and a finish shows 1/2 from GO, then
  2/2 on the way to the finish. A circuit numbers the stretches of each lap,
  the run back to the start/finish line being the last: start/finish, 1, 2
  shows Sector 1/3, 2/3, 3/3, then 1/3 again on the next lap
- a running list, newest at the top: a row for the checkpoint being driven
  towards with the distance to it, then a row for each checkpoint passed,
  newest first. Sprints: "Checkpoint 1 / 3" for the one being driven
  towards and "Split 1 / 3" once it's passed,
  the split (time since GO) and the delta on your best run at that checkpoint.
  Circuits: "L2 Sector 1/3", that sector's own time, the lap time so far,
  and the delta of that against the best lap time at the same point in any
  earlier lap this run (none in the first lap; on the last sector it's the
  lap time against the best earlier lap). On each lap's last sector row the
  lap time so far is the completed lap's time (nothing in the list is bold);
  the fastest lap
  so far this run is green there, or purple if it beats the lap record as it
  stood when the run began (a first ever record too). The list is drawn as a
  table: every other row a light band, starting clear (the first row, the
  checkpoint being driven towards or the total, has none), exactly six rows tall (filled out with empty rows when there are fewer,
  so no row is ever cut off), scrolling back to earlier times; a new row
  keeps the top in view, unless the player has scrolled down, when the rows
  they're looking at stay put
- a loaded route's panel is folded by default: just the timer (and before
  Start, the hint), at the panels' shared minimum height. From Start (the
  countdown, so it can be opened before GO), while running and finished, a
  double chevron button at the bottom left opens it to the detailed timing
  (the checkpoint / sector rows, or the result) at the usual height, and
  folds it again (the chevron points down to open, up to fold). Each run
  starts as the player last left it with that button (folded the first
  time), and it opens by itself at the finish, so the result shows, without
  that counting as the player's choice. Which it is is kept in the
  extension, so it stays put when the game recreates the app, and the
  player's choice is saved in the settings file (`timesOpen`), so it lasts
  between play sessions. The timer sits
  in a box of its own, evenly spaced between the title and what follows
- from Start (the countdown included, so its map can be opened or closed
  before GO) and while running, a compass in a tab hanging under the panel's outer edge
  (its right when the app is on the right of the screen, its left when it's
  on the left), set in 8 px from it as the nav bar is from the panel's top,
  in a dark grey (#222; it lightens on hover) with a 2 px edge in the panel's own dark, no top edge, so it moves down
  when the panel opens: a
  strip as tall as the nav bar is wide (36 px) with an arrow pointing at the
  next checkpoint from where the car points, then the distance to it.
  Clicking the tab opens the course map (clicking again closes it; open or
  closed is kept in the extension and saved in the settings file,
  `mapOpen`, so it lasts between play sessions): a drawer in the
  tab's grey and dark edge under the panel, set in 8 px from both its sides
  (where the tab was), rounded at the bottom, with the tab now hanging under
  the drawer, set in 8 px from its outer edge (the same margin again) and 2
  px up over the drawer's bottom edge, so the two read as one. Inside its
  7 px padding the map sits in an inset screen, like the timer's: slightly
  darker, rounded 6 px, with a 1 px inset edge and inner shadows. It holds the
  route page's map, scale bar included, without the height graph (section 4.3),
  drawn to fit the drawer's own width and height (measured as it opens and
  every second, as the app's box can be resized), so a long or tall route
  uses the room there is: the recorded
  route, or until a clean run records one, the checkpoints' markers joined
  by a faint dashed line (white, 90% transparent; and back to the start for
  a circuit); and the car on it, a
  yellow arrow the way it points, updated with the HUD (driven off the
  map, it's held 10 px inside the map's edge on the side the car is, still
  pointing its way). The extension sends
  the map and the car's place on it only while the map's open. With the map
  open the panel keeps its size, so the times still open, and the map moves
  down with it, always inside the app's box. The box is 500 px high by
  default (app.json), room for the open times, the map and the tab; if the
  player makes it shorter, the map shrinks (keeping its shape) to fit, the
  tab staying whole
- while running, the footer shows in white, between its buttons, where the
  car is on the route: "Split n/N" (a sprint) or "Ll Sector n/N" (a
  circuit, its lap first: "L2 Sector 1/3"), the split or sector being
  driven. For as long as a checkpoint's delta shows (below), the time just
  done takes its place: the split since GO (a sprint) or the sector's own
  time (a circuit), to the millisecond, green when the delta is ahead, red
  behind, white with nothing to compare against
- the loaded route's name, top left, stays on one line, cut short with … if
  it's too long for the space beside its type
- for 3 s (real time, `DELTA_SHOW`) after each checkpoint (the finish and a
  circuit's line included), its delta on the best takes the timer's place,
  in the same font: signed to the millisecond (+0.210, -0.400; over 99 s to
  the hundredth, cut off, so it fits: +123.45), green ahead,
  red behind, the signs drawn as slanted bars like the colon. A sprint's
  delta is on the best run, a circuit's on the best earlier lap this run at
  the same point; with nothing to compare against (a first run, a first
  lap) the timer stays
- **Abort** while running a sprint; **Stop** while hot lapping a circuit
- a nav bar, always there, beside the panel: on the side facing the middle
  of the screen (to the panel's left when the app is on the right half of
  the screen, to its right when it's on the left; checked as the app loads
  and every second after, so it follows the app when it's moved), 36 px
  wide, its top 8 px below the panel's, touching the panel and rounded only
  on its outer side, with no outline. Its buttons are stacked edge to edge,
  each 36 x 31 px with no border (the open one brighter grey), each a
  little recessed (a soft inner shade along the edge that meets the panel), so the four
  of them (124 px) end about as far above the bottom of a folded running
  route's panel as the bar starts below its top: a
  house (Home: section 4.4; its tooltip has the add-on's name and version), **+** (a new route, section 4.2), a list (the route list) and
  a gear (the settings, section 7), with no padding round them. They work like tabs: pressing one opens it in the panel in place of
  whichever was open and shows it brighter grey; one is always open
  (pressing the open one does nothing), Home when none of the others is,
  as when the app first loads. With a route loaded none is open and the
  panel shows the route; pressing one closes the route and opens it. Only
  once a run is started (the countdown and the run itself), and while
  BeamNG.Earth isn't there yet (the waiting message, as tall as every other
  panel), are the buttons dimmed and disabled. Cancel in a panel
  goes to Home; saving a new route, or closing a loaded one, shows the route
  list. Which tab is open is kept in the extension, so it survives the game
  recreating the app. (Leaving a route being made or unsaved settings by
  switching tabs drops them, for now.) The app's default box (`app.json`) is
  356 x 500 px: the 320 px panel and the nav bar, tall enough for the opened
  timing with the course map under it
- the panel grows with what it shows: every panel at least as tall as a
  folded running route (139 px; a running route opened to its timing is as
  tall as its six-row table makes it), at most 600 px and never taller than the app's box (500
  px by default, set in `app.json`; resize it in the game's UI editor for
  more room). Beyond that its middle scrolls, with a slim pale scrollbar,
  and its footer buttons stay at the bottom
- each panel's title (Routes, Settings, Create Route, Edit Route, a
  dialog's) in italic Open Sans Extrabold, 16 px, after two slanted orange
  stripes, like a racing livery
- buttons in a footer that stays at the bottom of the app however it's sized:
  the orange actions (Start, Restart, Save) on the left; **Close** (with a
  ×; it closes the route), Cancel,
  Abort and a circuit's orange Stop on the right, and on the route's page
  **Edit** (a plain button with a pencil; section 4.2) before Close. Close
  isn't shown from Start
  until the run ends (the countdown included): Abort (a sprint) or Stop (a
  circuit) ends it first. The footer is 28.5 px: the buttons with 4.5 px
  above them, and no line over it
- the route list (the list tab), in the order its sort menu picks: a pill
  floated top right, opposite the "Routes" title (white text, the panel's
  grey, a light grey border; shown with two routes or more), with the order
  and a caret, up for ascending and down for descending. Clicking it lists
  the other orders under it; clicking one sorts by it, ascending, and
  clicking the pill again while open reverses the order. Any other click in
  the app closes the list, as do 5 s with the mouse away from it (it stays
  open while the mouse is over the pill or the list). The
  orders, ascending first:
  - **Nearest** (the default): distance from the car to the route's start,
    nearest first
  - **Distance**: the route's length (`estimatedDistance`), shortest first
  - **Last Driven**: `lastDriven`, most recent first
  - **Name**: A to Z, ignoring case
  - **Type**: circuits, then sprints; by name within each

  Routes with nothing to sort by (no car position, no `estimatedDistance`,
  never driven) go last either way; ties go by name, A to Z. The extension keeps
  the order and sorts the list (`routeStore.sortList`), so it lasts while the
  game runs; it's Nearest again when the game starts.

  Each route is a little screen set into the panel like the timer's (the
  same dark inset face, shading, rim, lip and glare, without a time), the
  whole of it to click; on hover it lightens a little and a small white
  sports car in profile, heading right, shows on the right.
  In it: a small icon in a rounded square for its type (a sprint: a dotted
  road from a start dot to a chequered flag; a circuit: a loop with a
  chequered start line), its name in bold (cut short with … if too long),
  under it in grey its length and checkpoints ("14.6km · 3 checkpoints", or
  "9.1km · 4 sectors" for a circuit, a lap's sectors counting the run back to
  the line as the HUD does; "–" for the length of a route saved before
  `estimatedDistance`), and on the right in grey how far away its start is.
  Clicking a route loads it, opening its page (section 4.3), where it can
  be edited. (Deleting a route isn't in the app for now; its dialog, "Delete
  <name>?" with a red **Delete**, warning that its times, splits, run history
  and route map go too, is kept for when it comes back.)

In-world: the next checkpoint drawn as a tall translucent column, plus a
fainter one for the checkpoint after it (section 6.5).

### 4.2 Making a route

1. Press the **+** in the app's nav bar.
2. The app's panel, **Create Route**, holds the route creation UI. Top
   right, opposite the title, an **Import** pill (an arrow down into a tray),
   like the route list's sort pill; **Edit Route** has an **Export** pill
   (an arrow up out of a tray) there instead. Each opens the standard
   dialog:
   - **Import Route**: "Paste an exported route's JSON to add it as a new
     route."; if there are files in the import folder (section 5.3), a list
     ("Or load one from a file…") whose pick puts that file's JSON in the
     box; a box the dialog's width (6 rows, small monospace) to paste it in;
     under it, if it couldn't be imported, why, in the danger red (#e0483f);
     and **Import** (greyed out until something's pasted) and **Cancel**.
     **Import** parses the JSON in the app ("Not valid JSON: …" if it isn't)
     and the extension checks the route (section 5.3: anything unknown,
     missing or out of range is refused, naming the first such thing and
     where, e.g. "Checkpoint 2: width must be a number from 3 to 60"); a
     sound route is saved as a new route ("Route imported: <name>") and its
     page opens.
   - **Export Route**: "Export this route as JSON, to keep a copy or share
     it. It can be pasted into Import on Create Route.", a tick box
     **Include the route map** (ticked; greyed out, with "This route has no
     route map yet.", for a route without one), and **Export** and
     **Cancel**. **Export** shows the route as saved (not any
     unsaved changes in the panel) as JSON in the same box (read only,
     selected to copy; its fields in a set order: name, type, cpType, createdAt,
     createdWith, estimatedDistance, checkpoints, format, then the map; lists of
     numbers and the map's points on one line each) under "Copy this JSON to keep or share it.", with **Copy** (it copies it to the clipboard and says
     **Copied** for 2 s) and **Close**.

   With a dialog open the panel is at least 350 px tall, so the tallest fits
   on a short panel. Under a
   grey note: "The first checkpoint is the start. Add it from your vehicle,
   facing the desired direction of your route." Add checkpoints with either
   button:
   - **Add from car** (a car icon): a checkpoint at the car's current
     position, with the car's heading.
   - **Add from GPS** (a GPS icon): a checkpoint at the GPS position
     currently set on the BeamNG.Earth world map (M key), so checkpoints can
     be placed without driving there. It's greyed out until a destination is
     set, and again after adding it, until a new one is set (or that
     checkpoint is removed); the extension tells the app when that changes.

   The first checkpoint is the start. It can only be added from the car (the
   **Add from GPS** button stays disabled until there is one), because its
   heading, the car's, is the way the car faces after **Teleport**.
   Checkpoints added from the car later store the car's heading too, but it
   isn't used or shown; GPS checkpoints get 0. Each heading saved is logged to
   `beamng.log`.

   The checkpoints so far are listed, each in its own light lozenge: its name
   (**Start**, then **CP n**),
   its position, roughly how far along the route it is (the straight lines
   from the start through each checkpoint added up, shown like ~1.5km:
   always in km or mi to 0.1 by the player's units),
   an icon for "No height yet" (an up-down arrow over a dashed
   line) on a GPS checkpoint still waiting for its altitude, a pencil to
   edit it, and a small red **×** that removes it once confirmed in the
   standard dialog ("Remove Checkpoint n?", or the start, with "Later
   checkpoints are renumbered." unless it's the last, and a red
   **Remove**); the ones after it are renumbered.
   The footer's centre shows the total in white between **Save** and
   **Cancel**, "Distance: ~4.2km" (to the last checkpoint, or for a
   circuit round the lap and back to the start; 0.0km with only the start;
   hidden until there's a checkpoint).
   It's saved with the route as `estimatedDistance`, for sorting routes later.
   Editing a route with a recorded map, while its checkpoints and type are
   as saved, it shows the length the map measured instead, with no ~
   ("Distance: 14.9km"); moving, adding or removing a checkpoint, or
   changing sprint / circuit, puts the ~ estimate back.

   Each checkpoint's name is a link: it opens the standard dialog, "Warp
   the car to Checkpoint n?" (or the start) with its position, and **Warp**
   teleports the car there with BeamNG.Earth's own teleport (the route being
   made is kept) and, once the world is ready, turns it to the checkpoint's
   heading where it stands (not for a GPS point, which has none, unless one
   was typed in); or **Cancel**.

   The pencil opens a small dialog in the middle of the panel, over a heavy
   dark backdrop: a field with the checkpoint's position (latitude,
   longitude in degrees) to type in, with a car and a GPS button beside it
   (icons only) to move it to the car or the GPS destination as when adding,
   and **Update** and **Cancel**. A typed or GPS position has no altitude yet (measured when
   the car comes near) and the start keeps its heading; from the car it
   takes the car's height and heading. The start can't be moved to the GPS,
   which has no heading. A position that isn't one says so, and Update waits
   for a good one. An **Advanced** section, folded away until its name is
   clicked (a chevron points right when folded, down when open), has the
   checkpoint's **Altitude** (in the player's units, m or ft; empty for none
   yet, measured when the car comes near), **Heading** (degrees from north,
   wrapped into 0..360; a heading typed here is used even for a typed or GPS
   position, the start's too) and **Width** (its diameter, in the player's
   units, 3 to 60 m; moving the checkpoint keeps it). The draft is kept in the
   extension, so it survives the game recreating the app. The dialog is generic (a title, a body by kind,
   an OK and a Cancel), and every dialog is 260 px wide (less if the panel
   is narrower). On a circuit the list ends with a **Lap** row:
   the start again, with the distance round the whole lap, and no ×,
   faded so it doesn't look like a checkpoint the player added. Only the
   list scrolls (the intro, the add buttons, the name and the circuit box
   stay in view), and when a checkpoint is added it scrolls to the end, so
   the new one shows; opened to edit a route, it starts at the top. A gap
   (8 px) separates it from the name field and **Make a circuit** below,
   which are set into the panel together like the timer's screen (the same
   dark inset face, shading, rim, lip and glare). The start can only be removed once it's the
   only one, since the next checkpoint would become a start without a
   heading. Once a checkpoint has been added from the GPS, a yellow line
   under the intro says "GPS routes need test driving to get terrain
   height".
3. Name the route and press **Save**: it's saved and its page opens
   (section 4.3).
   - By default the route is a sprint, and the last checkpoint is the finish.
   - Tick **Make a circuit** and the start doubles as the finish line. A
     circuit is for hot lapping: there's no lap count; you lap until you
     press **Stop**. A circuit needs at least three checkpoints, the start
     included (`recorder.CIRCUIT_MIN`): until then the box is disabled, and
     removing a checkpoint below that makes the route a sprint again.

**Editing a route**: **Edit** on the route's page (section 4.3; it closes
the route first) opens the same panel,
titled **Edit Route**, with the route's checkpoints, name and type, and the
same buttons and rules, except that its first line is a yellow warning:
changing checkpoints clears the route's times, splits, history and route map
when it's saved. **Save** writes it back under its own id and opens the
route's page again, as saved.
If its course changed (the checkpoints' positions or widths, how many there
are, the start's heading, or sprint / circuit; not altitudes or the name),
its times file (bests, splits, run history) and its route map (section 6.9)
are deleted, and the message says so; otherwise both are kept, and the
length the map measured stays its `estimatedDistance`. Edits to a checkpoint (its dialog's
Update) change only the route being edited: nothing is written until
**Save**; **Cancel** goes back to the route's page (where Edit was pressed),
and the list button to the list, without changing it. While editing, the list button shows as
the open tab.

Each checkpoint is 8 m wide (its diameter), a little over two 12 ft US road
lanes. The width is stored per checkpoint; it can be changed in a
checkpoint's edit dialog (Advanced).

Checkpoints have no direction: they count from whichever way the car arrives.

A GPS point (`api.gps()`) only has a latitude and longitude, and its terrain
usually hasn't streamed in when it's added, so a checkpoint added from the GPS
starts with no altitude and gets one when the car comes near (section 6.6).
Until then it's drawn at the car's height and counts at any height.

### 4.3 Running a route

1. Open the app, pick a route from the list (nearest first unless sorted otherwise).
2. The route's page. Its lines are spaced as paragraphs. If you're far from the
   start, it says how far and in which direction ("Start is 2.4 km NE"),
   then a row of orange action buttons with icons: **Navigate to start** (a
   navigation arrow; sets the BeamNG.Earth GPS) and **Teleport** (a dropped pin;
   BeamNG.Earth's own teleport), sharing the row's width. After a teleport the car is turned to the
   start's heading and set down just behind the start line (section 6.7).
   At the end of the row a button, clear with a grey edge, with a white
   trophy, **Records**: it opens the Route Record page (at the end of this section). Near the start, with no
   row, it's floated right of the first line instead.
   Then "Drive into the checkpoint, stop, then press Start." in grey, or
   once you're there, "Press Start when you're ready.".

   Under these, the route page shows the route's map and height graph
   (section 6.9; to be refined), set into the panel together like the
   timer's screen (the same dark inset face, shading, rim, lip and glare;
   6 px inside it at the top and bottom and 7 px at the sides, for more
   room for the map). The map: the route drawn as a white line
   with a dark edge, north up and fitted to the panel's width, the start a
   green dot, and on a circuit a thick white chevron, edged dark, midway
   along each sector, the way round (left out where a sector is under 40 px
   on the map, too short to fit one clear of its markers; a sprint has none,
   its finish shows its way), the
   checkpoints numbered orange dots (7.5 px across the radius, the numbers
   10.5 px), a sprint's finish a chequered square. A checkpoint with no
   altitude yet (`needsAlt`, section 6.6) is warning red instead: a red dot
   with a white number, a red start dot, or red and dark checks for the
   finish (on the compass tab's map too, where it turns back as soon as the
   altitude's set);
   "N ↑" top right, and a scale bar top left in the height labels' grey: a
   round length (1, 2 or 5 of a power of ten) up to 64 px long, labelled
   above its middle in m or km, or ft or mi by the player's Length setting ("2 km"). Under it
   a line of figures: the length ("14.9km", or
   "7.0km lap"), the height gained and lost ("↗ 45 m ↘ 1258 m": the rises
   added up, and the falls) and the
   height range ("385 m – 1598 m"), heights in m or ft by the player's Length
   setting. Then the height graph: height along the route as an orange area,
   with dashed lines and numbers at the checkpoints and its highest and
   lowest heights at the left. A route without a map yet says so in grey
   instead: "No route map yet: it's recorded on the route's first clean run
   (driven start to finish, or one full lap, with no resets)." While a run is
   recording it, "Recording route map" shows in yellow in place of the
   route's type, top right of the timer panel (from Start; it goes if a
   reset spoils the run).
3. Drive into the start and stop. Nothing starts on its own: after
   a teleport the world can take a while to stream in, so the player decides
   when to go. In the app it's only ever called the **Start**, never the
   start checkpoint. On the way to it, a sign inside it shows which way to
   go out of it (section 6.5); it goes once the car is in the start, where
   it would block the view. The app's **Start** button is enabled while the car is
   inside the start, nearly stopped; where its nose is doesn't matter.
   Pressing Start:
   - puts the car in the same spot as after **Teleport**, just
     behind the **start line** (across the front edge of the start, at
     right angles to its heading; not drawn) and centred (section 6.7),
     however it was driven in, so every run starts from the same place and
     every car's nose behind the same line;
   - hides the start, and makes the first checkpoint the next one (green,
     and the GPS points at it if that setting is on);
   - after a 1 s pause (nothing shown; `startDelay` in the session's
     defaults, in Lua), runs a 3-2-1-GO countdown with the car in
     **staged** state. The countdown isn't in the app: it's shown huge over
     the middle of the screen (85% of its height), in Open Sans Extrabold
     (one of the fonts the game's UI registers) in faint white (25%
     opaque, "GO!" with its letters drawn tight), never taking a click: 3, 2, 1, then "GO!" for 1 s (real
     time) after the start. The app's timer shows 0.0 meanwhile. It plays
     the game's own countdown sounds, as its scenarios play them: a beep for
     each of 3, 2 and 1 (`event:UI_Countdown1`, `2` and `3`, in that order) and
     `event:UI_CountdownGo` at GO, through `Engine.Audio.playOnce` on the
     interface channel. The countdown runs on game time, so pausing pauses
     it, and a countdown longer than 3 s is silent until 3;
   - holds the car still until GO, so there's no false start, while the
     engine still revs (section 6.7).
4. The clock runs from GO. A marker shows the next checkpoint, and a small arrow
   points to it when it's off screen. With the **GPS to the next checkpoint**
   setting (on by default), the BeamNG.Earth GPS points at the next checkpoint
   from when Start is pressed, moving on as each is passed (round and round when hot lapping),
   and is cleared when the run ends: at the finish, Stop, a cancel, a false
   start, a restart,
   or closing or loading a route. A destination the player set themselves is
   replaced once the run starts, and only a destination the run set is
   cleared.
5. Each checkpoint passed adds a row to the list (see 4.1; green for ahead,
   red for behind).
6. A sprint finishes at its last checkpoint. A circuit is hot lapped, lap
   after lap, until the player presses **Stop**, which ends it the same way;
   a lap in progress when Stop is pressed doesn't count. Each lap is saved the
   moment it's completed (section 5.3), so a crash or quitting loses at most
   the lap in progress. At the end:
   - Sprint: **Total** at the top, with its delta on your previous best,
     yellow, or purple if it's a new best; then the checkpoint rows as they
     were, newest first.
   - Circuit: **Best lap** at the top (this run's fastest), with its delta on
     the lap record as it stood when the run began, faster or slower; yellow,
     or purple if it's a new record. Below it, one row per completed lap in
     order from Lap 1 (from lap 2 with the delta on the lap before). The big
     timer shows the best lap. There's no total time for a circuit.
   - A first attempt is a new best with nothing to compare against: purple,
     with no delta. The same goes for the first lap record saved into a times
     file from before lap records were kept.

   Press Restart (or the restart key) to go again, or close the route. After
   a finished sprint, Restart teleports straight back to the start (as
   **Teleport**, placing the car behind the start line) for quick
   repeats; after a stopped hot lap, it goes back to approaching the start.

**Resets are allowed.** Resetting or recovering the vehicle during a run
doesn't cancel it: the run carries on from wherever the car comes back, with
a time penalty added to the clock for each reset. The penalty is 0 s for now
(`resetPenalty` in the session's defaults, in Lua); a proper penalty system
comes later. Nothing is passed across the move: a checkpoint between where
the car was and where it comes back still has to be driven through. A reset
during the countdown cancels, since the car may no longer be at the start.

A run is **cancelled** (no time saved) if the player switches vehicles,
teleports, or presses the abort key, or resets during the countdown.

Missing a checkpoint does not cancel the run. The next-checkpoint marker keeps pointing
back to it, and later checkpoints don't count until it's passed.

The Route Record page, titled **Sprint Records** or **Lap Records** (a
circuit), opened by **Records** on the route's page, in its place: the
route's name in bold; then large, an orange trophy (as tall as the digits,
level with them),
the best time and the car that set it (the fastest of any
car: a sprint's best run, a circuit's lap record; "No best time yet"
before there's one); then in a screen like the timer's the newest
times (50 for now, `RECORDS_SHOWN`; the history keeps them all), newest first: a sprint's run totals, a
circuit's laps, in rows like the timing list (every other one a light
band): the time, the car (cut short with … if too long) and when, in
local time ("26 Nov 16:05"; the year instead of the time if it's not this
year), or "No runs yet.". It fills the space there is and scrolls. The
footer has just a grey **Back**, to the route's page. The figures are read
from the times file when it opens (`routeStore.recordsOf`); the page is
kept in the extension, and closing or changing the route closes it.

### 4.4 Home

The Home panel, what the app shows first: a timer screen like a running
route's filling the panel inside its padding, showing a blank time,
000:00.0 (the longest the timer shows), in barely visible digits (white at
7%), with the panel's grey rising over it from the bottom (clear from 35%
down to 92% opaque at 78%) so what's over it reads clearly; over it, set in 8 to 10 px from the screen's edges, the logo, **Time
Trials** in Open Sans Extrabold (26 px, sized to match the line under it in
width) with "for **BeamNG.Earth**" below in small capitals (12 px; the name
is to be confirmed), and in line with it on the right the number of routes
and the version ("12 routes · v0.1.0"); and three buttons across the bottom
(on one line each):
**New route** (orange; as the + tab), **Routes** (as the list tab) and
**Nearest** (loads the route whose start is nearest the car, worked out
when it's pressed; greyed out with no routes). The route list's distances
and order are refreshed every 5 s while the list or Home shows, and after a
teleport. It fits the panels' shared minimum height.

### 4.5 Panels at a glance

Every panel the app shows, and the modes and sub-panels within each. The
names in code are in brackets (`mode` and `tab` from the extension's state,
the run's `state`).

- **Nav bar** (beside the panel): Home, +, Routes, Settings; disabled during
  the countdown and the run (section 4.1)
- **Unavailable** (`mode: unavailable`): BeamNG.Earth missing or too old
- **Home** (`tab: home`, section 4.4)
  - Time Trials intro, with New route / Routes / Nearest
- **Routes** (`tab: routes`, section 4.1)
  - Sort pill and its menu: Nearest, Distance, Last Driven, Name, Type
  - The route list, a type badge on each row
  - Empty state (no routes yet)
- **Settings** (`tab: settings`, section 7)
  - Driving, Creation and Experimental sections; Save
- **Recording** (`mode: recording`, section 4.2)
  - **Create Route** (`tab: new`): intro note, Add from car / Add from
    GPS, the checkpoint list, route name, Make a circuit;
    Save / "Distance: ~n" / Cancel
  - **Edit Route** (`tab: edit`): the same, with the warning that times and
    the map are cleared, and the measured or estimated distance
- **Run** (`mode: run`, a loaded route, section 4.3)
  - **Route Record**, titled Sprint / Lap Records (from the route page's Records): the route's best
    time and every run; Back
  - **Approach** (the route page): Edit, intro, Navigate to start /
    Teleport, the route map, its figures and height graph (or "No route map
    yet"); Start / Edit / Close
  - **Staged** (the countdown): the timer screen, the timing list (folds),
    the compass tab and its map drawer
  - **Running**: the timer (or a delta for a moment), the timing list (the
    next checkpoint, then splits or sectors), the footer's "Split n/N" /
    "Ln Sector n/N" (or the split or sector time for a moment), Abort
    (sprint) or Stop (circuit), the compass tab and its map drawer
  - **Finished**: the result in the timing list (a sprint's total, or a
    circuit's laps); Restart / Close
  - **Cancelled**: why the run was cancelled; Close
- **Dialogs** (over any panel)
  - **Confirm**: Delete route, Warp to a checkpoint
  - **Edit checkpoint**: its position from the car, the GPS or typed in;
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
│    ├── trace          records the route map on a clean run     │
│    ├── transfer       routes as JSON: export, check an import  │
│    ├── settings       the player's settings (JSON)             │
│    ├── turnHint       the turn after the next checkpoint       │
│    ├── renderer       draws checkpoints with debugDrawer       │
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
- `cpType` is the kind of checkpoint the route uses, by number: only 1,
  Simple (`routeStore.CP_TYPES`), for now; nothing depends on it yet. A route
  without one is taken as 1 when it's loaded, and written with it on its next
  save; an edit keeps it; a route with any other value is invalid.
- `width` is the checkpoint cylinder's diameter in metres.
- `heading` is a direction in degrees clockwise from true north, from 0 up to
  (not including) 360; 0 if missing. The start's is the car's heading when it
  was added, and after **Teleport** the car is set down facing it
  (section 6.7). Other checkpoints store the car's heading too (0 for GPS
  checkpoints), unused for now. Values outside the range are wrapped into it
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
- `format` lets us migrate old files later.

Exported route (Edit Route's Export; `transfer.lua`): the route file less
what belongs to one game only (`id`, `lastDriven`), and without `trace`
unless **Include the route map** was ticked. Import takes the same (a route
file as it is too: its `id` and `lastDriven` are dropped) and checks it as
strictly as it would be saved, refusing anything unknown, missing or out of
range: `format` 1; `name` 1 to 80 characters; `type` sprint or circuit; `cpType` 1 (1 if missing); at
least two checkpoints, three for a circuit; each checkpoint's `lat` (-90 to
90) and `lon` (-180 to 180), an `alt` (-9000 to 9000 m) or `needsAlt: true`
(not both), and an optional `heading` (any number, wrapped into 0..360;
0 if missing) and `width` (3 to 60 m; the default if missing);
`createdWith` with only `mod`, `game` and `earth`, as text; and a `trace`
with its required fields, 2 to 20,000 `[lat, lon]` points, 2 to 1,000
heights, and no more checkpoint fractions (0 to 1) than there are
checkpoints between its start and end. The route gets a new id, and a name no route has
already (the case doesn't count): taken, it gets the next count after the
highest there is, " (2)", " (3)" and so on, replacing a count it already
ends in rather than adding another ("Turini (2)" comes in as "Turini (3)",
never "Turini (2) (2)"). Its `estimatedDistance` is worked out again (the map's length, or the straight
lines between its checkpoints). The import folder holds exported routes to
import from files.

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
  "best": {
    "sunburst2/rally": {
      "name": "Hirochi Sunburst Rally",
      "total": 182.437,
      "splits": [31.20, 77.91, 140.03, 182.437],
      "date": "2026-11-19T16:20:00Z",
      "config": "vehicles/sunburst2/rally.pc"
    }
  },
  "bestLap": {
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

`best` is for sprints: the best run per car. `bestLap` is for circuits: the
lap record per car. Circuits have no best total. Each hot lap is saved the
moment it's completed: a `{ vehicle, name, lap, date }` history entry, and
the lap record if it's faster. A finished sprint adds a
`{ vehicle, name, total, date }` entry.

## 6. Core logic

### 6.1 Session state machine

```
            load route
  IDLE ───────────────────▶ APPROACH ──(Start pressed)──▶ STAGED
   ▲                                                        │
   │                                                        │ countdown done
   │                                                        ▼
   │◀──────(close/abort)──── FINISHED ◀──(last checkpoint, or Stop)── RUNNING
   │                                                        │
   └─────(teleport, vehicle change, reset in countdown)─ CANCELLED
```

- **APPROACH**: the start drawn, with the which-way sign inside it until
  the car is in the start; HUD shows distance and direction to it. The **Start** button is enabled while the car is inside
  the start cylinder with speed under 1 m/s.
- **STAGED**: Start was pressed. The car is set down behind the start line
  and held still, the start is hidden, the first checkpoint is next, and
  after a 1 s pause the countdown runs.
- **RUNNING**: clock runs; we test the next checkpoint every frame. A reset
  adds the reset penalty (0 s for now) and the run carries on. A circuit
  stays here lap after lap, saving each lap as it's done, until **Stop**.
- **FINISHED**: a sprint reached its last checkpoint (write its result), or a
  circuit was stopped (its laps are already saved); show the summary and offer
  restart.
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
2. the car's height at that moment is within ±5 m of the checkpoint's
   altitude. Roads on lidar terrain aren't always where you expect, but
   driving over the checkpoint on a bridge shouldn't count. A checkpoint still
   waiting for its altitude accepts any height.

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

Each checkpoint is drawn with the GE `debugDrawer` as a translucent cylinder,
`width` across and at least 100 m tall, so it stands out above trees and
buildings and the road stays visible through it. Its height follows the car,
so it still shows over hills and the horizon: its top is at least 20 m above
the car or its own base, whichever is higher, plus 8% of the horizontal
distance (`renderer.SIGHT_ABOVE`, `SIGHT_GRADE`), never more than 1.5 km
tall (`MAX_HEIGHT`). So it grows with distance (2 km away on the level: 180
m) and when the car is above it (on a ridge looking down into a valley). The
terrain between isn't known, since it only streams in near the car, so
this goes by the car and the distance alone. It also fades as the car closes in, so it doesn't
fill the view: its usual opacity until the car is 100 m from its edge, then
down to 10% opaque at 10 m and closer (`NEAR_FADE_START`, `NEAR_FADE_END`,
`NEAR_MIN_ALPHA`), never gone. Its which-way arrow fades the same way; its
label stays as it is, and a sprint's finish (its column and flag) doesn't
fade. It starts 2 m below the
ground so it doesn't float on a slope. During a run it has its label (START,
`n/N`, LAP n, FINISH) at eye level only with the **Show Checkpoint Labels**
setting (off by default); while making a route the checkpoints placed are
always labelled. The next checkpoint, the start included, is
green, and the one after it a fainter white. Once Start is pressed the start
itself is no longer drawn.

**The finish of a sprint** is its column like any checkpoint (passed the
same way, section 6.3), with a chequered flag inside it in place of the
which-way sign: a chequer of 0.5 m black and white boxes, 8 across and 6
up, the top left one black (4 x 3 m, 10 cm thick; `renderer.FLAG_COLS`,
`FLAG_ROWS`, `FLAG_CELL`), its centre
at the sign's height (2.3 m above the finish's altitude), turned to face the
car as the sign is (right on top of it, square to the car's direction), and
faint while the finish is the checkpoint after next. `debugDrawer` has no
objects to parent, so it's a parent transform done by hand: the chequer is
laid out once in the flag's own frame (across and up from its centre), and
each frame only that frame (its centre and across direction) is worked out.
Circuits keep their start/finish column.

**Which way next**: once the next checkpoint is within
250 m, a sign is drawn inside its column (the start's too, before Start,
for the way out of it, until the car is inside the start, where it would
block the view; none during the countdown; on a circuit it's back at the
start/finish each lap, as for any checkpoint), low enough to see from the cockpit
(its centre 2.3 m above the checkpoint's altitude, its lowest point 0.8 m
up): a white arrow of a 1.4 m cube and a pyramid tapering from 2.8 m to a point,
1.6 m long (both `drawSquarePrism`,
the call the columns and the finish flag use), so from the car it's a square with a
triangle on it. It points one of four ways for the turn after the
checkpoint, as the driver sees it: up for ahead, left, right, or down for
back. The turn is measured against the line the car is approaching on, so
the sign reads the same from any direction of approach (`turnHint.lua`). It
goes with its checkpoint, and there's none before a sprint's finish, which
has its chequered flag instead. The first error drawing it is logged to
`beamng.log`.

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
passed), that checkpoint takes the car's altitude there, as **Add from car**
does, and the route is saved (logged to `beamng.log`). So a checkpoint never
keeps `needsAlt` once it's been driven through, even if the measurement
above never succeeds for it.

### 6.7 Placing the car at the start

BeamNG.Earth's public `teleport` takes no heading, so after **Teleport to
start** (and Restart after a sprint), once `onBeamNGEarthWorldReady` says the
world is there and it's ready, the mod places the car itself. Pressing
**Start** places the car the same way, after driving in too, before the
countdown begins, so every start is from the same spot:

1. Take the start line (section 4.3: across the front edge of the start,
   square to the start's `heading`, checkpoint 0's: the car's heading when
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

A route's map and height graph come from its first clean run
(`trace.lua`, pure Lua). From GO, each frame, the car's position
(BeamNG.Earth's `pose`: lat, lon, alt) is kept every 10 m travelled, by
distance, not time, so the points are evenly spaced at any speed, and again
at each checkpoint passed. It runs to the finish (a sprint) or the end of
the first lap (a circuit). Nothing is kept if the run isn't clean: a reset
(which otherwise lets a run carry on), a jump of more than 50 m between two
frames (a teleport or warp), the run cancelled or aborted, Start pressed
again, or a circuit stopped before its first lap is done; nor if it's under
50 m. The next run tries again; once a route has a map, runs don't record.

At the end it's boiled down:
- the line simplified with Douglas–Peucker in local metres: no point within
  4 m of the line between its neighbours (a twisty 15 km road comes to a
  couple of hundred points, a straight to two)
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

An edit that changes the course deletes the map (section 4.2), and the next
clean run records it again; deleting a route deletes its map.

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

## 7. Settings

Saved in `settings/earthTimeTrial/settings.json` (missing or unreadable values
fall back to the defaults). The same file keeps what the app was last left
showing, so it lasts between play sessions: `timesOpen` (the timing list
opened with its button) and `mapOpen` (the compass tab's map), both false
at first. Those aren't settings and aren't in the dialog
(`settings.UI_DEFAULTS`). The gear button in the app's nav bar opens a
settings dialog in the app's panel, like the one for making a route:

Set into the panel like the timer's screen (the same dark inset face,
shading, rim, lip and glare), in two sections, **Driving** and
**Creation**, a line under each but the last, each setting's grey note
wrapping to fit:

- Driving: **Enable GPS route for next checkpoint** (on), with "Follows
  mapped roads; unreliable off-road or on tracks" below in smaller grey:
  `gpsToNextCheckpoint`
- Driving: **Show Checkpoint Labels**, with "START, 1/5, FINISH in a run;
  always when making routes" below in smaller grey (off): `showLabels`
- Creation: **Use Road Graph**, marked *Experimental* in yellow, with "Moves GPS
  checkpoints onto the nearest road's centre" below in smaller grey (off):
  `roadSnapGps` (section 6.8)

**Save** (left) is enabled only when something differs from what's saved; it
saves and leaves the panel open. There's no Close: it's a tab like the
others, and going to another tab drops unsaved changes. As with the route form, the unsaved values are kept in the
extension, so opening the map or a menu doesn't lose them.

Planned:

- default checkpoint width (8 m)
- countdown on/off and length (3 s)
- key bindings (abort, restart)
- show next-but-one checkpoint (on)

## 8. Project layout

```
time-trials-for-beamng-earth/
  docs/DESIGN.md
  mod/                                  # zipped into earthTimeTrial.zip
    lua/ge/extensions/earthTimeTrial.lua
    lua/ge/extensions/earthTimeTrial/
      geo.lua  routeStore.lua  recorder.lua
      session.lua  checkpointDetector.lua  heights.lua  renderer.lua  settings.lua
      turnHint.lua  roadSnap.lua  trace.lua  transfer.lua
      routes/                           # default routes (exported JSON), imported on the first run
    ui/modules/apps/EarthTimeTrial/
      app.html  app.js  app.json
    scripts/earthTimeTrial/modScript.lua   # loads the extension
    lua/ge/extensions/core/input/actions/earthTimeTrial.json
  tests/                                # plain Lua, run outside the game
    checkpointDetector_spec.lua
    heights_spec.lua
    session_spec.lua
    renderer_spec.lua
    settings_spec.lua
    turnHint_spec.lua
    geo_spec.lua
    trace_spec.lua
    transfer_spec.lua
  tools/
    build.py                            # zips mod/ into dist/
```

`checkpointDetector`, `session` and the pure-math parts of `geo` don't touch any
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

**M1: First working version.** The whole core loop, playable end to end:
- route creation in the app's panel with **Add from car** and **Add from GPS**, removing checkpoints,
  and **Save** with **Make a circuit** (per-checkpoint width is stored but
  not adjustable in the UI for now)
- route list sorted by its sort menu (nearest first by default), with Drive, Edit and Delete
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
- a time penalty system for resets (the penalty is 0 s for now)
