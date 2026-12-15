# Changelog

What's new in each release of Time Trials for BeamNG.Earth, newest first.
Entries collect under Unreleased as changes are made; a release turns them
into its own section (`## [X.Y.Z] - date`), whose text becomes the release's
notes on GitHub. See latest [Releases](../../releases/latest).

## [Unreleased]

## [1.5.0] - 2026-12-15

### Added
- **Barriers** (experimental, Gate routes): concrete barriers now line the course, so it's clear which way to go and hard to take a wrong turn. Arrow barriers stand across the roads you shouldn't take at each turn, round roundabouts and on the outside of sharp bends; race barriers close off side roads along the way. A route works out where they go as it's mapped, then keeps them, so they're the same every time. They appear as you drive, within the Barrier Distance of your vehicle (300–900 m), and go when the run ends. Turn them on or off, along with Bend Barriers and Exit Barriers, under Settings, Props.
- **Map routes as you make them**: a new route records its map (and plans its barriers) from the start you place from your vehicle, so it's ready to race as soon as it's saved. Editing, deleting or inserting a checkpoint, adding one from the GPS, a reset or a teleport cancels it, and the route's first clean run maps it instead.
- **Reset Map**: a button on Edit Route clears a route's map and barriers, to make them again.

### Changed
- **Sprint restart button**: takes you back to the start without starting the run, so the ground can load first.
- **Metres only**: heights, widths and distances are typed in metres.

## [1.4.0] - 2026-12-09

### Added
- **Cutscenes**: a route's first Start plays an intro with the route's name; crossing a sprint's finish drops into slow motion, then a close side-on shot.
- **Restart with vehicle**: on Route Records, a record's replay icon swaps to its vehicle and goes to the start.
- **Sprint restart button**: a quick restart, lit once your vehicle has stopped.

### Changed
- **Enable Cutscenes**: replaces the Free Camera at Finish setting.
- **Gates**: now the default checkpoint type for new routes, listed first.
- **Mid-run buttons**: Abort and Stop are a power icon.
- **Close after a run**: goes back to the route's page rather than the route list.
- **Total Attempts**: Route Records shows how many runs the route has had (Total Laps for circuits).

### Fixed
- **Hot lap footer**: shows the lap time at the line (not sector), purple for a lap record.
- **Timer footer**: a slower time shows in yellow (not red).
- **Status messages**: a message such as Run aborted no longer stays on screen after you change panel.

## [1.3.1] - 2026-12-07

### Fixed
- **Advanced checkpoint editing**: fills the app's height; in a short app its controls scroll, with Update and Cancel always in view.
- **Advanced checkpoint editing**: Update from car and Update from GPS, as in the Simple edit dialog.
- **Edit checkpoint**: the warp link is back, at the top of the dialog.

## [1.3.0] - 2026-12-05

### Added
- **Advanced checkpoint editing**: For gate style routes, rotate, move, widen and raise. Look at and lock on functions (switches to external camera), allowing rotation and movement around the gate.
- **Insert Checkpoint**: while making a route, insert a checkpoint at the car between the two you're driving between.
- **Add Checkpoint from Vehicle binding**: bind a key or button to Add from car in the game's Controls (Gameplay).
- **Clone Route**: a button on Edit Route copies the route, then edits the copy.

### Changed
- **Create and Edit Route**: each checkpoint shows how far the car is from it; warp from its edit.

## [1.2.1] - 2026-12-03

### Added
- **Default Checkpoint Width** setting: the width new checkpoints get.
- **Last Checkpoint distance**: while making a route, how far you are from the last checkpoint.

### Fixed
- **Teleport to start**: the car is held still until you drive, so it can't roll away on a slope.
- **Minimised**: the app stays minimised next time the game loads.
- **Minimap**: the checkpoint after next shows in grey, with an edge arrow when off the map.

## [1.2.0] - 2026-12-02

### Added
- **Reset Car Position at Start**: turn off to start where you stopped.
- **Hide Sector Times when Hot Lapping**: a circuit's times show laps only.
- **Delete**: delete a route from Edit Route.
- **Checkpoint settings**: Use Debug Cylinders (Simple Only), and Use Arrows (experimental).

### Changed
- **Checkpoints**: Simple routes use the game's own cylinder markers.
- **Arrows**: off by default in a run; while making a route they point to the next checkpoint.

### Fixed
- **Checkpoints**: count when passed in the air.

## [1.1.1] - 2026-12-01

### Changed
- **Default routes**: Bosch Loop and Le Bushey use Gates.

### Fixed
- **Save**: disabled until there's something to save.
- **Cancel** and the nav bar: ask before discarding unsaved changes.
- **Checkpoint dialog**: warnings clear once a valid value is typed.

## [1.1.0] - 2026-11-30

### Added
- **Gates**: a new checkpoint type using BeamNG's race markers. Pick
  Simple or Gates when making a route.
- **Minimap markers**: the next checkpoint shows on the minimap, with an
  edge arrow when it's off the map.

## [1.0.1] - 2026-11-30

### Added
- Two new routes to start with: Coast Ridge Rd, California, and the
  Remarkables Descent, Queenstown.

### Changed
- The help page's Discord link now goes to our thread on the BeamNG.Earth
  Discord.

### Fixed
- The Get to the Volcano! (Mt Vesuvius) route.

## [1.0.0] - 2026-11-28

The first release.

### Added
- Make routes in the game: add checkpoints from your car or from the GPS
  destination on BeamNG.Earth's world map, then edit, move or remove them.
  Checkpoints added from the map get their height as you first drive by.
- Sprints (point to point) and circuits (hot laps until you stop). A
  circuit's start can be moved to any of its checkpoints.
- A stopwatch-style timer, splits at every checkpoint and deltas against
  your fastest run, unaffected by frame rate, pause or slow motion. "PB!"
  at the finish of a new best.
- Resets don't end a run: each adds a 5 s penalty, shown in red on the
  split it happened in.
- The free camera at a sprint's finish, back to the car after 10 s or on
  restart (Settings › Free Camera at Finish, on by default).
- Records per car, and a Records page for each route with its fastest time
  and its latest runs.
- Route maps and height graphs, recorded on your first clean run, on the
  route's page and in a course map you can open while driving.
- Navigate to a route's start with the GPS or teleport straight there; a
  compass and which-way arrows point you to the next checkpoint.
- Share routes as JSON: export (copy, or save to a file) and import (paste,
  or pick a file).
- Six routes to start with: Pikes Peak Highway, Route du Col de Turini,
  Get to the Volcano! (Mt Vesuvius), Bridal Veil Descent, and two
  circuits, Harry Bosch Loop in the Hollywood Hills and Le Bushey.
- A sorted route list: nearest, distance, last driven, name or type.
- A collapse button on the home panel, leaving just the nav bar.
- A help page of quick tips, from the ? on the home panel.
- Distances in metric or imperial, following the game's units setting.
