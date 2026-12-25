"""SYFER Factory Core: installs the Roblox tools pinned in rokit.toml on a Linux cloud machine (factory/CLOUD.md).

Rokit finds each release through GitHub's API, which refuses anonymous callers past 60 requests an hour per address, and
cloud sessions share their addresses. This downloads the same release assets by their plain download links instead and
puts each tool where the game's scripts look for it (~/.rokit/bin/<tool>, as Rokit would, or $SYFER_HOME/.rokit/bin where
the environment sets SYFER_HOME because its home is read-only). A tool already there at the
pinned version is kept. An asset whose SHA-256 is recorded below is checked; any other is reported as unverified.
An asset is a .zip, .tar.gz or .tar.xz holding one file named like the tool's name in rokit.toml.

    python3 .syfer/cloud/tools.py [rokit.toml]
"""

import hashlib
import io
import os
import re
import stat
import subprocess
import sys
import tarfile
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
    "xopoiii/plut": ("v{v}", "plut-x86_64-unknown-linux-gnu.tar.gz"),
    "1axen/blink": ("v{v}", "blink-linux-x86_64.tar.xz"),
}
# SHA-256 of assets checked when they were added (GitHub's release asset digests).
KNOWN = {
    "rojo-rbx/rojo@7.7.1": "00feb4fa0829a1dd72b49df2639da519a352bfe13cadcd83969e2ba2bb5693c4",
    "johnnymorganz/stylua@2.5.2": "bcb0d855e91f102f28a370e850f8566b3b44b79e6274d806ea5246837c0fd5ab",
    "kampfkarren/selene@0.32.0": "d3773393578580074386e69337d35b7acddfbaa9fc38964c07fa3e28436ade9b",
    "lune-org/lune@0.11.1": "39859282ce677fce19e6eb45c37596a90a25c324c95b4e7e02d428b6cae294a1",
    # Core 0.1.19 (2026-12-16): SHA-256 of each Linux asset as downloaded from its release.
    "rojo-rbx/rojo@7.8.0": "a49c4ea3e0ec04eef8c15a3549e2b601ba4f9225b161729b163f291690931681",
    "johnnymorganz/stylua@2.7.0": "0614b17b21f02f8ac6f39723c5a2f1920c3421ecefa4e5a79e0e7a871d821849",
    "kampfkarren/selene@0.33.0": "713a9c35758e51ca008a00f6fdc2bdfe36504a04212f06e63013fa5a6fe41168",
    "lune-org/lune@0.11.2": "319d7ffaca3a0c18ce3bea918f05a9c4d92baec66b9dde4b497d528bdead6b7e",
    # Core 0.1.22 (2026-12-21): SHA-256 of the Linux asset as downloaded from its release.
    "rojo-rbx/rojo@7.8.1": "4d451aa970f3c5f2bd28382fab7998c4e4e15c2090ba5dbd59b807d6eeacd863",
    # Core 0.1.23 (2026-12-22): SHA-256 of each Linux asset as downloaded; used where a game pins the tool.
    "xopoiii/plut@2.21.0": "d05e077e092b650f699a81d742fa6c827cba8d7eadaf5f7dee102b4de618a460",
    "1axen/blink@0.18.9": "2748468043c939d81c6e48955e100ba8bd9fe48b671744198ed6f4b208df00cf",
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


def unpack(asset, data, name):
    """The one file called name inside a .zip, .tar.gz or .tar.xz asset."""
    if asset.endswith(".zip"):
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            members = [m for m in archive.namelist() if Path(m).name == name]
            if len(members) != 1:
                raise RuntimeError(f"{asset} should hold one file named {name}; it holds {archive.namelist()}")
            return archive.read(members[0])
    if asset.endswith((".tar.gz", ".tar.xz")):
        with tarfile.open(fileobj=io.BytesIO(data), mode="r:*") as archive:
            members = [m for m in archive.getmembers() if m.isfile() and Path(m.name).name == name]
            if len(members) != 1:
                raise RuntimeError(f"{asset} should hold one file named {name}; it holds {archive.getnames()}")
            return archive.extractfile(members[0]).read()
    raise RuntimeError(f"{asset} is not a .zip, .tar.gz or .tar.xz; nothing was installed")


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
    payload = unpack(asset, data, name)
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
