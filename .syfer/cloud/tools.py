"""SYFER Factory Core: installs the Roblox tools pinned in rokit.toml on a Linux cloud machine (factory/CLOUD.md).

Rokit finds each release through GitHub's API, which refuses anonymous callers past 60 requests an hour per address, and
cloud sessions share their addresses. This downloads the same release assets by their plain download links instead and
puts each tool where the game's scripts look for it (~/.rokit/bin/<tool>, as Rokit would, or $SYFER_HOME/.rokit/bin where
the environment sets SYFER_HOME because its home is read-only). A tool already there at the
pinned version is kept. An asset whose SHA-256 is recorded below is checked; any other is reported as unverified.

    python3 .syfer/cloud/tools.py [rokit.toml]
"""

import hashlib
import io
import os
import re
import stat
import subprocess
import sys
import tomllib
import urllib.request
import zipfile
from pathlib import Path

# GitHub repository -> (release tag, Linux x86_64 asset). Add a tool here before pinning it in a game's rokit.toml.
ASSETS = {
    "rojo-rbx/rojo": ("v{v}", "rojo-{v}-linux-x86_64.zip"),
    "johnnymorganz/stylua": ("v{v}", "stylua-linux-x86_64.zip"),
    "kampfkarren/selene": ("{v}", "selene-{v}-linux.zip"),
    "lune-org/lune": ("v{v}", "lune-{v}-linux-x86_64.zip"),
    "upliftgames/wally": ("v{v}", "wally-v{v}-linux.zip"),
}
# SHA-256 of assets checked when they were added (GitHub's release asset digests).
KNOWN = {
    "rojo-rbx/rojo@7.7.1": "00feb4fa0829a1dd72b49df2639da519a352bfe13cadcd83969e2ba2bb5693c4",
    "johnnymorganz/stylua@2.5.2": "bcb0d855e91f102f28a370e850f8566b3b44b79e6274d806ea5246837c0fd5ab",
    "kampfkarren/selene@0.32.0": "d3773393578580074386e69337d35b7acddfbaa9fc38964c07fa3e28436ade9b",
    "lune-org/lune@0.11.1": "39859282ce677fce19e6eb45c37596a90a25c324c95b4e7e02d428b6cae294a1",
}


def installed_version_matches(binary, version):
    try:
        out = subprocess.run([str(binary), "--version"], capture_output=True, text=True, timeout=30).stdout
    except (OSError, subprocess.SubprocessError):
        return False
    return re.search(r"(?<![\d.])" + re.escape(version) + r"(?![\d.])", out) is not None


def download(url):
    request = urllib.request.Request(url, headers={"User-Agent": "syfer-cloud-tools"})
    for attempt in range(3):
        try:
            with urllib.request.urlopen(request, timeout=120) as response:
                return response.read()
        except OSError as error:
            if attempt == 2:
                raise RuntimeError(f"could not download {url}: {error}") from error
    return b""


def install(name, spec, bin_dir):
    repository, _, version = spec.partition("@")
    key = repository.lower()
    if key not in ASSETS or not version:
        raise RuntimeError(f"{name} = {spec}: no Linux asset is known for it; add it to ASSETS in .syfer/cloud/tools.py")
    target = bin_dir / name
    if installed_version_matches(target, version):
        return f"{name} {version} (kept)"
    tag, asset = (part.format(v=version) for part in ASSETS[key])
    data = download(f"https://github.com/{repository}/releases/download/{tag}/{asset}")
    digest = hashlib.sha256(data).hexdigest()
    expected = KNOWN.get(f"{key}@{version}")
    if expected and digest != expected:
        raise RuntimeError(f"{asset}: SHA-256 {digest} is not the recorded {expected}; nothing was installed")
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        members = [m for m in archive.namelist() if Path(m).name == name]
        if len(members) != 1:
            raise RuntimeError(f"{asset} should hold one file named {name}; it holds {archive.namelist()}")
        payload = archive.read(members[0])
    partial = target.with_suffix(".partial")
    partial.write_bytes(payload)
    partial.chmod(partial.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
    os.replace(partial, target)
    return f"{name} {version}" + ("" if expected else " (unverified: no recorded SHA-256)")


def main(argv):
    manifest = Path(argv[1] if len(argv) > 1 else "rokit.toml")
    tools = tomllib.loads(manifest.read_text(encoding="utf-8")).get("tools", {})
    bin_dir = Path(os.environ.get("SYFER_HOME") or Path.home()) / ".rokit" / "bin"
    try:
        bin_dir.mkdir(parents=True, exist_ok=True)
    except OSError as error:
        print(f"Roblox tools: none installed: {bin_dir} is not writable ({error.strerror}); set SYFER_HOME to a writable folder")
        return 1
    results, failed = [], False
    for name, spec in tools.items():
        try:
            results.append(install(name, spec, bin_dir))
        except RuntimeError as error:
            failed = True
            results.append(f"{name} FAILED: {error}")
    print("Roblox tools: " + ", ".join(results))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
