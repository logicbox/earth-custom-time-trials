# Working on Time Trials for BeamNG.Earth

## Git
- Ask before every commit, and before pushing. "Commit only" means don't push.
- No "Merge xxx/branch" lines in commit messages.
- Releases are tagged by the maintainer.

## Docs
- docs/DESIGN.md: don't update it with each change; bring it up to date
  in one go when preparing a release.
- CHANGELOG.md: don't add to it with each change; write the release's
  entries when preparing it. Player-visible changes only, a bold name and
  one short line each. Nothing minor or dev-only (build script options).
- docs/RESEARCH.md: only the mod's own research; keep its Contents index up
  to date.
- README.md: dev-only notes (like build options) go here, not in DESIGN.

## UI
- Show a screenshot or preview for UI changes.
- No inline styles.

## Code
- Ask about ambiguities.
- Tests (`luajit tests/run.lua`) use module constants, not hardcoded tuning
  values.
