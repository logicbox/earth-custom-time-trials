#!/usr/bin/env python3
"""Watch the UI app's app.html and app.js and copy them to a folder on change.

For trying UI changes in the game without rebuilding the zip: point it at the
app's folder in an unpacked copy of the mod (or anywhere else). Both files are
copied once at the start, then again whenever either changes. Ctrl+C stops it.

    python tools/watch_ui.py "C:/Users/me/AppData/Local/BeamNG/BeamNG.drive/current/mods/unpacked/earth-custom-time-trials/ui/modules/apps/EarthTimeTrial"
"""

from __future__ import annotations

import argparse
import shutil
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP_DIR = ROOT / "mod" / "ui" / "modules" / "apps" / "EarthTimeTrial"
FILES = ("app.html", "app.js")


def stamp(path: Path) -> tuple[float, int] | None:
    """The file's modification time and size, or None while it's missing (an
    editor saving it may remove it for a moment)."""
    try:
        st = path.stat()
    except OSError:
        return None
    return st.st_mtime, st.st_size


def copy(name: str, dest: Path) -> bool:
    try:
        shutil.copy2(APP_DIR / name, dest / name)
    except OSError as err:
        print(f"{time.strftime('%H:%M:%S')}  could not copy {name}: {err}", file=sys.stderr)
        return False
    print(f"{time.strftime('%H:%M:%S')}  copied {name}")
    return True


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("dest", type=Path, help="the full path of the folder to copy them into")
    parser.add_argument("--interval", type=float, default=0.5, help="seconds between checks (default 0.5)")
    args = parser.parse_args(argv)

    dest = args.dest.expanduser()
    if not dest.is_absolute():
        parser.error("give the destination's full path")
    dest.mkdir(parents=True, exist_ok=True)

    seen: dict[str, tuple[float, int] | None] = {}
    for name in FILES:
        seen[name] = stamp(APP_DIR / name)
        if seen[name] is None:
            parser.error(f"{APP_DIR / name} not found")
        copy(name, dest)
    print(f"Watching {', '.join(FILES)} in {APP_DIR}; copying to {dest}. Ctrl+C to stop.")

    try:
        while True:
            time.sleep(args.interval)
            for name in FILES:
                now = stamp(APP_DIR / name)
                if now is not None and now != seen[name]:
                    # copied only once it's done changing (two checks alike), so a
                    # save in progress isn't copied half written
                    time.sleep(0.1)
                    if stamp(APP_DIR / name) == now and copy(name, dest):
                        seen[name] = now
    except KeyboardInterrupt:
        print("Stopped.")
    return 0


if __name__ == "__main__":
    sys.exit(main())