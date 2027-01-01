#!/usr/bin/env python3
"""Plays a SYFER game without Roblox and shows what the player sees, for sessions with no Studio (the cloud).

    python cloud-play.py GAME_FOLDER "until PLAY 20" "tap PLAY" "wait 2" "shot start" "hold D 1.5" "film 0.5" "wait 5"

It runs the game's own server and client scripts in Lune against a small stand-in for Roblox, does the steps in order,
and draws pictures with the real fonts. It is not Roblox: see factory/CLOUD_PLAY.md for what differs.

Steps:  wait SECONDS | key NAME | hold NAME SECONDS | down NAME | up NAME (names from Enum.KeyCode)
        tap WORDS (a button that says or is called that) | tap X,Y | drag X,Y X,Y SECONDS
        until WORDS SECONDS | screen (lists what can be read and pressed) | shot NAME | film SECONDS (a picture every so often)
        probe FILE.luau (your own client script; `script` holds hands, run, line, shot and screen)
"""
import argparse
import hashlib
import io
import json
import os
import pathlib
import platform
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.request

CACHE = pathlib.Path(os.environ.get("SYFER_PLAY_CACHE", pathlib.Path.home() / ".cache" / "syfer-cloud-play"))
HERE = pathlib.Path(__file__).resolve().parent / "cloud_play"
SCREENS = {"phone": ("touch", 844, 390, 0), "small": ("touch", 667, 375, 0), "tablet": ("touch", 1180, 820, 0), "pc": ("keyboard", 1280, 720, 58), "gamepad": ("gamepad", 1280, 720, 58)}


def once(name, what, fill):
    """A folder in the tool's own cache, filled the first time, so nothing else on the machine changes."""
    home = CACHE / name
    if not home.exists():
        print(f"Getting {what} (once)...", flush=True)
        CACHE.mkdir(parents=True, exist_ok=True)
        fresh = pathlib.Path(tempfile.mkdtemp(dir=CACHE, prefix="new-"))
        fill(fresh)
        try:
            fresh.rename(home)  # in one move, so two plays starting together never see half of it
        except OSError:
            shutil.rmtree(fresh, ignore_errors=True)
    return home


def own_python():
    """Pillow, numpy and moderngl."""
    return once(f"python-{sys.version_info.major}.{sys.version_info.minor}", "the picture tools", lambda to: subprocess.run(
        [sys.executable, "-m", "pip", "install", "-q", "--disable-pip-version-check", "--target", str(to), "numpy", "pillow", "moderngl"], check=True))


# What the Factory's factory/cloud/setup.sh installs, for a cloud machine where that has not run.
PWSH, PWSH_SHA256 = "7.6.11", "8c0150127a24e1d2058b725d205fde9c64217934f9ff7bb1b5e14ccc68a2d798"


def powershell():
    found = shutil.which("pwsh") or shutil.which("powershell")
    if found:
        return found
    if (sys.platform, platform.machine()) != ("linux", "x86_64"):
        sys.exit("--save needs PowerShell (pwsh).")

    def fill(to):
        with urllib.request.urlopen(f"https://github.com/PowerShell/PowerShell/releases/download/v{PWSH}/powershell-{PWSH}-linux-x64.tar.gz", timeout=60) as reply:
            pack = reply.read()
        if hashlib.sha256(pack).hexdigest() != PWSH_SHA256:
            sys.exit("The PowerShell download is not the one the Factory checked.")
        with tarfile.open(fileobj=io.BytesIO(pack)) as files:
            files.extractall(to, filter="data")
        (to / "pwsh").chmod(0o755)
    return str(once(f"pwsh-{PWSH}", "PowerShell for the saves", fill) / "pwsh")


def project_for(game, a):
    """The Rojo project to play. One without the bundled art gets it added, as the PC's play launcher does."""
    level = a.level
    name = a.project
    if not name:
        tries = [f"level{level}.test.project.json", f"level{level}.project.json"] if level else ["test.project.json", "default.project.json"]
        name = next((n for n in tries if (game / n).exists()), None)
        if not name:
            sys.exit(f"No Rojo project to play here: looked for {' and '.join(tries)}")
    source = json.loads((game / name).read_text(encoding="utf-8-sig"))
    art = game / "art" / "preview" / f"level{level or 0}.project.json"
    storage = source.get("tree", {}).get("ReplicatedStorage", {})
    assets = next((v for k, v in storage.items() if k.endswith("Assets") and isinstance(v, dict)), None)
    if art.exists() and assets is not None and "ArtPreview" not in assets:
        assets["ArtPreview"] = {"$path": art.relative_to(game).as_posix()}
    return source


def build(game, a, out):
    # Rojo reads paths from the project's own folder, so the changed copy sits beside the original for a moment.
    copy = game / f"cloud-play-{os.getpid()}.project.json"
    place = out / "game.rbxl"
    try:
        copy.write_text(json.dumps(project_for(game, a)), encoding="utf-8")
        subprocess.run([shutil.which("rojo") or "rojo", "build", copy.name, "-o", str(place)], cwd=game, check=True, stdout=subprocess.DEVNULL, stderr=None)
    finally:
        copy.unlink(missing_ok=True)
    return place


SERVE = """$ErrorActionPreference = 'Stop'; . ./scripts/common.ps1; . ./scripts/studio-saves.ps1
if (!(Test-Path -LiteralPath (Get-StudioSaveFolder $env:PLAY_SAVE -MayBeNew))) { New-StudioSave $env:PLAY_SAVE $env:PLAY_FROM }
Use-StudioSave $env:PLAY_SAVE; $server = New-StudioSaveServer 'cloud play'; Write-Host "SAVES $($server.Url)"
Start-StudioSaveLoop $server { $false }"""


def serve_saves(game, a, out):
    """The game's own playtest saves (scripts/studio-saves.ps1), in a folder of their own: never the person's."""
    if not (game / "scripts" / "studio-saves.ps1").exists():
        sys.exit("--save needs the game's scripts/studio-saves.ps1, which this game does not have.")
    shell = powershell()
    env = {**os.environ, "SYFER_STUDIO_SAVES": str(game / "build" / "cloud-play-saves"), "POWERSHELL_TELEMETRY_OPTOUT": "1", "PLAY_SAVE": a.save, "PLAY_FROM": a.save_from}
    server = subprocess.Popen([shell, "-NoProfile", "-Command", SERVE], cwd=game, env=env, stdout=subprocess.PIPE, text=True)
    for line in server.stdout:
        if line.startswith("SAVES "):
            return server, line.split()[1]
    sys.exit("The save server did not start.")


def attribute(text):
    """ReplicatedStorage.SkipYourself:PlaytestUnlockAll=true -> where, which attribute, and its value."""
    where, _, rest = text.partition(":")
    name, _, value = rest.partition("=")
    if not where or not name or not value:
        sys.exit(f"--set takes Path.To.Thing:Attribute=value, not {text}")
    try:
        value = json.loads(value)
    except ValueError:
        pass
    return {"path": where, "name": name, "value": value}


def main():
    ask = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ask.add_argument("game", type=pathlib.Path)
    ask.add_argument("steps", nargs="*")
    ask.add_argument("--steps-file", type=pathlib.Path, help="one step per line; # starts a comment")
    ask.add_argument("--level", type=int, default=0, help="play levelN's project, for a game with several places")
    ask.add_argument("--project", help="Rojo project to build (default: test.project.json if there is one)")
    ask.add_argument("--set", action="append", default=[], metavar="PATH:NAME=VALUE", help="set an attribute before the game starts, as the PC launchers do")
    ask.add_argument("--save", help="play on this named playtest save, which lasts from one play to the next")
    ask.add_argument("--save-from", default="blank", help="what a new save starts as (Skip Yourself: blank, level, unlocked, captain, or another save)")
    ask.add_argument("--place", type=pathlib.Path, help="play this built .rbxl instead")
    ask.add_argument("--screen", choices=SCREENS, default="phone")
    ask.add_argument("--size", help="another size, as 844x390")
    ask.add_argument("--out", type=pathlib.Path, help="where the pictures go (default: build/cloud-play in the game)")
    ask.add_argument("--fps", type=int, default=60)
    ask.add_argument("--limit", type=int, default=240, help="stop after this many real seconds")
    ask.add_argument("--times", action="store_true", help="show which of the game's handlers took the most time")
    ask.add_argument("--no-pictures", action="store_true", help="play and check only: faster, and needs no picture tools")
    ask.add_argument("--keep", action="store_true", help="keep the scene files")
    a = ask.parse_args()
    draw = None
    if not a.no_pictures:
        sys.path[:0] = [str(HERE), str(own_python())]
        import draw
    game = a.game.resolve()
    out = (a.out or game / "build" / "cloud-play").resolve()
    out.mkdir(parents=True, exist_ok=True)
    for old in out.glob("[0-9][0-9][0-9]-*"):  # only this tool's own pictures from the last play
        old.unlink()
    steps = list(a.steps)
    if a.steps_file:
        steps += [s.strip() for s in a.steps_file.read_text(encoding="utf-8").splitlines() if s.strip() and not s.strip().startswith("#")]
    place = a.place.resolve() if a.place else build(game, a, out)
    sets, server = [attribute(s) for s in a.set], None
    if a.save:
        server, url = serve_saves(game, a, out)
        sets.append({"path": "ReplicatedStorage." + next(k for k in project_for(game, a)["tree"]["ReplicatedStorage"] if not k.startswith("$") and not k.endswith("Assets")), "name": "PlaytestSaves", "value": url})
    device, w, h, inset = SCREENS[a.screen]
    if a.size:
        w, h = (int(v) for v in a.size.lower().split("x"))
    widths = CACHE / "widths-2.json"  # 2: measured from the woff2 files
    if draw and not widths.exists():
        measured = draw.widths()
        if draw.missing:
            print(f"  Some fonts could not be fetched or read ({', '.join(sorted(draw.missing))}): letters are drawn plainly and may be wider or narrower.")
        else:
            widths.write_text(json.dumps(measured))
    job = out / "job.json"
    job.write_text(json.dumps({"place": str(place), "out": str(out), "device": device, "view": [w, h], "inset": inset, "fps": a.fps, "times": a.times, "run": int(time.time()) if a.save else None, "limit": a.limit,
                               "steps": steps, "set": sets, "options": {"none": True}, "widths": json.loads(widths.read_text()) if widths.exists() else {}}))
    # From the game's folder, where its tool versions are pinned.
    try:
        code = subprocess.run([shutil.which("lune") or "lune", "run", str(HERE / "play.luau"), str(job)], cwd=game).returncode
    finally:
        if server:
            server.kill()
    if code:
        return code
    report = json.loads((out / "play.json").read_text(encoding="utf-8"))
    pictures, scenes = [], sorted(out.glob("[0-9][0-9][0-9]-*.json"))
    try:
        painter = draw.Painter() if draw and scenes else None
    except Exception as why:  # the play itself is still worth reading
        painter = None
        print(f"\nNo pictures: OpenGL did not start here ({why}). On Linux it needs Mesa's libEGL (factory/cloud/setup.sh installs it).")
    for scene in scenes if painter else []:
        img = draw.picture(painter, scene)
        img.save(scene.with_suffix(".png"))
        pictures.append((scene.stem, img))
        if not a.keep:
            scene.unlink()
    if pictures:
        draw.sheet(pictures).save(out / "000-sheet.png")
    print(f"\n{len(pictures)} picture{'' if len(pictures) == 1 else 's'} in {out}" + ("  (000-sheet.png shows them all)" if pictures else ""))
    for title, key in (("Script errors", "problems"), ("Not in this stand-in", "gaps")):
        items = report[key] if isinstance(report[key], list) else []
        if items:
            print(f"\n{title}:")
            for item in items[:15]:
                print(f"  x{item['count']} from {item['at']:.1f}s  {item['text'][:700]}")
    warns = [c for c in report["console"] if c["level"] == "warn"] if isinstance(report["console"], list) else []
    for c in warns[:10]:
        print(f"  warn {c['at']:.1f}s [{c['realm']}] {c['text'][:300]}")
    if a.times:
        for where, took in sorted(report["times"].items(), key=lambda item: -item[1])[:15]:
            print(f"  {took:6.2f} s  {where}")
    print(f"\nPlayed {report['played']:.1f} s of the game in {report['seconds']:.0f} s. Details: {out / 'play.json'}")
    return 1 if report.get("failed") or report["problems"] else 0


if __name__ == "__main__":
    sys.exit(main())
