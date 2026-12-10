#!/usr/bin/env python3
"""Verify packaged copies of PluginShelf and run read-only smoke checks."""

import argparse
import hashlib
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile
import xml.etree.ElementTree as ET

REPO = Path(__file__).resolve().parents[1]


def command(*args):
    return subprocess.check_output([str(arg) for arg in args], stderr=subprocess.STDOUT, text=True)


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def digest(path):
    value = hashlib.sha256()
    with path.open("rb") as file:
        for block in iter(lambda: file.read(128 * 1024), b""):
            value.update(block)
    return value.hexdigest()


def file_inventory(path):
    return {file.relative_to(path).as_posix(): digest(file) for file in path.rglob("*") if file.is_file()}


def verify_app(app, expected, archs, smoke):
    actual = plistlib.loads((app / "Contents" / "Info.plist").read_bytes())
    for key in ("CFBundleIdentifier", "CFBundleName", "CFBundleDisplayName", "CFBundleExecutable",
                "CFBundleShortVersionString", "CFBundleVersion", "LSMinimumSystemVersion"):
        require(actual[key] == expected[key], f"{app.name}: {key} is {actual[key]}, expected {expected[key]}")
    icon = app / "Contents" / "Resources" / "PluginShelf.icns"
    require(digest(icon) == digest(REPO / "Resources" / icon.name), f"{app.name}: icon differs from the repository")
    command("codesign", "--verify", "--strict", "--all-architectures", app)
    executable = app / "Contents" / "MacOS" / expected["CFBundleExecutable"]
    require(set(command("lipo", "-archs", executable).split()) == set(archs), f"{app.name}: unexpected architectures")
    for arch in archs:
        build = command("xcrun", "vtool", "-arch", arch, "-show-build", executable)
        minimum = re.search(r"^\s+minos (\S+)$", build, flags=re.MULTILINE)
        require(minimum is not None and minimum[1] == expected["LSMinimumSystemVersion"],
                f"{app.name}: {arch} Mach-O deployment target differs from Info.plist")
        if smoke:
            output = command("/usr/bin/arch", "-" + arch, executable, "--check")
            require("scan warnings:" in output, f"{app.name}: {arch} self-check output did not contain a scan result")
            print(f"{arch}  {output.splitlines()[1]}")
    return executable


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("dist", type=Path)
    parser.add_argument("--sdk27", type=Path, help="Also verify a macOS 27 SDK arm64 ZIP")
    parser.add_argument("--skip-smoke", action="store_true", help="Verify packages on a machine lacking Rosetta")
    args = parser.parse_args()
    folder = args.dist.resolve()
    info = plistlib.loads((REPO / "Resources" / "Info.plist").read_bytes())
    version = info["CFBundleShortVersionString"]
    name = info["CFBundleName"]
    app = folder / f"{name}.app"
    archive = folder / f"{name}-universal.zip"
    release_archive = folder / f"{name}-{version}-universal.zip"
    installer = folder / f"{name}-{version}-universal.pkg"
    require(release_archive.is_file(), f"Missing release archive {release_archive.name}")
    require(digest(release_archive) == digest(archive), "Versioned and compatibility ZIPs differ")
    archives = [release_archive, installer]
    smoke = not args.skip_smoke
    with tempfile.TemporaryDirectory(prefix="pluginshelf-verify-") as directory:
        work = Path(directory)
        command("ditto", "-x", "-k", archive, work / "zip")
        command("pkgutil", "--expand-full", installer, work / "pkg")
        from_zip = work / "zip" / app.name
        components = [ET.parse(file).getroot() for file in (work / "pkg").rglob("PackageInfo")]
        require(len(components) == 1 and components[0].get("identifier") == info["CFBundleIdentifier"] + ".installer"
                and components[0].get("install-location") == "/Applications/PluginShelf",
                "Installer component must use the fork's identifier and Applications subfolder")
        matches = list((work / "pkg").rglob(app.name))
        require(len(matches) == 1, f"Installer should expand to one {app.name}")
        arches = ("arm64", "x86_64")
        verify_app(app, info, arches, smoke)
        fingerprint = file_inventory(app)
        for unpacked in (from_zip, matches[0]):
            verify_app(unpacked, info, arches, False)
            require(file_inventory(unpacked) == fingerprint, f"App payload differs in {unpacked.parent.name}")
        if args.sdk27:
            sdk = args.sdk27.resolve()
            command("ditto", "-x", "-k", sdk, work / "sdk")
            executable = verify_app(work / "sdk" / app.name, info, ("arm64",), smoke)
            build = command("xcrun", "vtool", "-show-build", executable)
            require(re.search(r"^\s+sdk 27\.", build, flags=re.MULTILINE), "Expected macOS 27 SDK in Mach-O")
            require(re.search(r"^\s+minos 15\.0$", build, flags=re.MULTILINE), "Expected macOS 15 deployment target")
            archives.append(sdk)
    print(f"Verified {name} {version} ({info['CFBundleVersion']}). The universal ZIP and PKG have identical signed app contents.")
    for path in archives:
        print(f"{digest(path)}  {path.name}")


if __name__ == "__main__":
    main()

