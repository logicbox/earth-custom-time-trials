# Changelog

What's new in each release of Time Trials for BeamNG.Earth, newest first.
Entries collect under Unreleased as changes are made; a release turns them
into its own section (`## [X.Y.Z] - date`), whose text becomes the release's
notes on GitHub. See latest [Releases](../../releases/latest).

## [Unreleased]

## [1.1.0] - 2026-11-30

### Added
- Gates: a new kind of checkpoint, chosen per route with the **Simple |
  Gates** tabs when making or editing it. A gate is a line across the road,
  drawn with BeamNG's own race markers: green for the start, red for the
  next gate, blue for the finish, with the gate after the next one shown
  too. Drive through between its columns to pass it. Changing a saved
  route's kind asks first, as it clears the route's times and map.
- Checkpoints on the minimap: the next one in its colour, with an arrow on
  the minimap's edge while it's off the map, and the one after paler. Gates
  show as a line across the road, simple checkpoints as a dot.

### Changed
- A tidier route form: the route's name and a **Circuit** box (was "Make a
  circuit") on one line, just above the list of checkpoints.
- The help page has a tip on Simple and Gates, and names our BeamNG.Earth
  thread on Discord.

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
