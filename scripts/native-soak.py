#!/usr/bin/env python3
"""Drive the native PluginShelf views under an AppKit application run loop."""

import argparse
import os
from pathlib import Path
import platform
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SWIFT_PROJECT = ROOT / "scripts" / "swift-project.sh"
MODULES = ("RackCore", "InstallerShelfCore", "InstallerShelfWorkflow", "PluginShelf")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seconds", type=int, default=600)
    parser.add_argument("--output", type=Path, default=Path("dist/validation/native-soak.log"))
    parser.add_argument("--skip-build", action="store_true", help="Use the existing release-mode objects.")
    options = parser.parse_args()
    if not 15 <= options.seconds <= 1800:
        parser.error("--seconds must be between 15 and 1800")
    output = options.output.resolve()
    output.parent.mkdir(parents=True, exist_ok=True)
    env = os.environ.copy()
    env.pop("PLUGIN_SHELF_PERFORMANCE", None)
    env.pop("PLUGIN_SHELF_NATIVE_UI", None)
    with output.open("w", encoding="utf-8") as log, tempfile.TemporaryDirectory(prefix="shelf-native-soak-", dir="/private/tmp") as name:
        fixture = Path(name)
        if not options.skip_build:
            subprocess.run([SWIFT_PROJECT, "test", "-c", "release", "-Xswiftc", "-Osize", "--disable-xctest",
                            "--filter", "shelfPalettePreservesReadingContrast"], env=env, cwd=ROOT,
                           stdout=log, stderr=subprocess.STDOUT, check=True)
        build = Path(subprocess.check_output([SWIFT_PROJECT, "build", "-c", "release", "--show-bin-path"],
                                             cwd=ROOT, text=True).strip())
        files = [file for module in MODULES for file in sorted((build / f"{module}.build").glob("*.swift.o"))]
        for module in MODULES:
            if not any(file.parent.name == f"{module}.build" for file in files):
                raise SystemExit(f"Missing compiled objects for {module}. See {output}")
        executable = fixture / "NativeSoak"
        sdk = subprocess.check_output([SWIFT_PROJECT, "sdk-path"], cwd=ROOT, env=env, text=True).strip()
        subprocess.run(["xcrun", "swiftc", "-sdk", sdk, "-parse-as-library", "-target", f"{platform.machine()}-apple-macos15.0",
                        "-I", str(build / "Modules"), "-I", str(ROOT / "Sources" / "CArchive"),
                        str(ROOT / "Tests" / "Support" / "NativeSoak.swift"),
                        *map(str, files), "-larchive", "-o", str(executable)],
                       cwd=ROOT, stdout=log, stderr=subprocess.STDOUT, check=True)
        print(f"Native window running for {options.seconds} seconds. See {output}", flush=True)
        subprocess.run([str(executable), str(fixture / "Fixtures"), str(options.seconds)], cwd=ROOT,
                       stdout=log, stderr=subprocess.STDOUT, check=True, timeout=options.seconds + 90)
    result = next((line for line in output.read_text().splitlines() if line.startswith("SOAK_RESULT\t")), None)
    if result is None:
        raise SystemExit(f"The window exited without reporting a completed test. See {output}")
    print(result)


if __name__ == "__main__":
    main()

