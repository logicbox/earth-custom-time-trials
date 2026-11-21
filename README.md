# Earth Time Trial

A BeamNG.drive mod for time trials on any real-world road streamed by
[BeamNG.Earth](https://github.com/TecnaGamer/BeamNG.Earth). Make a route by
dropping checkpoints in-game, drive it against the clock, and beat your best time.

Needs BeamNG.Earth with modding API 1.7 or later. See [docs/DESIGN.md](docs/DESIGN.md)
for the design, and [docs/RESEARCH.md](docs/RESEARCH.md) for what we've learned
about BeamNG.drive and BeamNG.Earth along the way.

## Layout

- `mod/` is the mod itself, zipped as-is: `lua/` (the `earthTimeTrial` GE
  extension and its modules), `ui/` (the Time Trial UI app) and `scripts/`
  (loads the extension).
- `tests/` has plain Lua tests for the parts that don't need the game.
- `tools/build.py` builds the zip.

## Build

```
python tools/build.py              # dist/earthTimeTrial.zip
python tools/build.py --install    # and copy it into the game's mods folder
```

`--install` finds the game's user folder on its own; pass `--mods-dir` or set
`BEAMNG_USERFOLDER` if it can't. The version comes from `VERSION`.

## Test

```
luajit tests/run.lua               # all specs
luajit tests/run.lua session       # specs whose file name matches
```

The specs use a busted-style subset, so `busted tests/` works too if you have
it (run from the repo root with `mod/lua/ge/extensions/?.lua` on the path).

CI (`.github/workflows/ci.yml`) runs the specs, syntax-checks the Lua and JS,
and uploads the built zip on every push.
