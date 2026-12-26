"""Assign a version and build together, and bind them to one set of app inputs."""
from hashlib import sha256
from pathlib import Path
from typing import NamedTuple
import plistlib
import re
import sys

CONFIG = Path("Config/Shared.xcconfig")
HISTORY = Path("Releases.tsv")
PROJECT = Path("Double Active.xcodeproj")
INPUTS = ("App", "Config", "Control", "DSP", "OutputProbe", "Shared")


def fingerprint():
    # Stable across checkouts, independent of timestamps, test data and Xcode caches.
    files = [PROJECT / "project.pbxproj"]
    files.extend((PROJECT / "xcshareddata/xcschemes").glob("*.xcscheme"))
    for root in INPUTS:
        files.extend(p for p in Path(root).rglob("*") if p.is_file() and p.name != ".DS_Store")
    digest = sha256()
    for path in sorted(files):
        digest.update(path.as_posix().encode() + b"\0")
        data = path.read_bytes()
        if path == CONFIG:
            # A renumbered historical build must still match its original source.
            data = re.sub(rb"^(MARKETING_VERSION|CURRENT_PROJECT_VERSION) = .+\n", b"", data, flags=re.M)
        digest.update(sha256(data).digest())
    return digest.hexdigest()


class Release(NamedTuple):
    version: tuple
    build: int
    digest: str

    @property
    def name(self):
        return ".".join(map(str, self.version))

    @property
    def version_key(self):
        # Preserve the requested bundle string, but compare 1.2 and 1.2.0 equally.
        return self.version + (0,) if len(self.version) == 2 else self.version

    def row(self):
        return f"{self.name}\t{self.build}\t{self.digest}"

    def follows(self, previous):
        return self.version_key > previous.version_key and self.build > previous.build


def last_release():
    previous = Release((0, 0, 0), 0, "")
    for line in HISTORY.read_text().splitlines():
        if not line or line.startswith("#"):
            continue
        version, build, digest = line.split()
        release = Release(tuple(map(int, version.split("."))), int(build), digest)
        if not release.follows(previous):
            raise SystemExit(f"Duplicate or out-of-order version or build in {HISTORY}: {line}")
        previous = release
    return previous


def current():
    config = CONFIG.read_text()
    version = re.search(r"^MARKETING_VERSION = (\d+\.\d+(?:\.\d+)?)$", config, re.M)
    build = re.search(r"^CURRENT_PROJECT_VERSION = (\d+)$", config, re.M)
    if not version or not build:
        raise SystemExit(f"Expected a two- or three-part version and an integer build in {CONFIG}")
    return Release(tuple(map(int, version[1].split("."))), int(build[1]), fingerprint())


def prepare():
    previous, candidate = last_release(), current()
    if candidate == previous or candidate.follows(previous):
        return candidate
    if candidate.version_key < previous.version_key or candidate.build < previous.build:
        raise SystemExit("Version or build went backwards. Check Config/Shared.xcconfig.")
    # Keep a deliberately selected higher version (e.g. a major release).
    major, minor, patch = previous.version_key
    version = candidate.version if candidate.version_key > previous.version_key else (major, minor, patch + 1)
    build = max(candidate.build, previous.build + 1)
    name = ".".join(map(str, version))
    config = CONFIG.read_text()
    config = config.replace(f"MARKETING_VERSION = {candidate.name}", f"MARKETING_VERSION = {name}")
    config = config.replace(f"CURRENT_PROJECT_VERSION = {candidate.build}", f"CURRENT_PROJECT_VERSION = {build}")
    CONFIG.write_text(config)
    return current()


def verify(app, expected=None):
    previous, release = last_release(), current()
    if expected is not None and release.row() != expected:
        raise SystemExit("Release inputs changed during the build. Run make dmg again.")
    for bundle in (app, app / "Contents/PlugIns/MaskingControl.appex"):
        info = plistlib.loads((bundle / "Contents/Info.plist").read_bytes())
        if (info["CFBundleShortVersionString"], info["CFBundleVersion"]) != (release.name, str(release.build)):
            raise SystemExit(f"Unexpected version in {bundle}. Rebuild with make dmg.")
    if release == previous:
        return
    if expected is None or not release.follows(previous):
        raise SystemExit("Unrecorded app changes or reused release numbers. Run make dmg.")
    with HISTORY.open("a") as log:
        log.write(release.row() + "\n")


if __name__ == "__main__":
    if sys.argv[1:] == ["prepare"]:
        planned = prepare()
        print(f"Double Active {planned.name} ({planned.build})", file=sys.stderr)
        print(planned.row())
    elif len(sys.argv) == 4 and sys.argv[1] == "record":
        verify(Path(sys.argv[2]), sys.argv[3])
    elif len(sys.argv) == 3 and sys.argv[1] == "verify":
        verify(Path(sys.argv[2]))
    else:
        raise SystemExit("Usage: release.py prepare | record APP STAMP | verify APP")
