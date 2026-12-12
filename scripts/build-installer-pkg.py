#!/usr/bin/env python3
"""Package the independently maintained app in its own Applications subfolder."""
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile


def run(*args):
    subprocess.run(args, check=True)


def main():
    project = Path(__file__).resolve().parents[1]
    output = project / os.environ.get("DIST_DIR", "dist")
    info = plistlib.loads((project / "Resources/Info.plist").read_bytes())
    name = info["CFBundleName"]
    app = output / f"{name}.app"
    if plistlib.loads((app / "Contents/Info.plist").read_bytes()) != info:
        raise SystemExit("App metadata differs from Resources/Info.plist. Rebuild the app before packaging.")
    version = info["CFBundleShortVersionString"]
    run("codesign", "--verify", "--strict", "--all-architectures", app)
    executable = app / "Contents/MacOS" / info["CFBundleExecutable"]
    architectures = subprocess.check_output(["lipo", "-archs", executable], text=True).split()
    if set(architectures) != {"arm64", "x86_64"}:
        raise SystemExit("The installer requires a universal arm64 and x86_64 app.")

    with tempfile.TemporaryDirectory(prefix="packaging-", dir=output) as directory:
        work = Path(directory)
        payload = work / "payload"
        payload.mkdir()
        run("ditto", app, payload / app.name)
        components = work / "components.plist"
        run("pkgbuild", "--analyze", "--root", payload, components)
        bundles = plistlib.loads(components.read_bytes())
        for bundle in bundles:
            bundle["BundleIsRelocatable"] = False
        components.write_bytes(plistlib.dumps(bundles))
        component = work / "PluginShelfComponent.pkg"
        run("pkgbuild", "--root", payload, "--component-plist", components, "--identifier",
            info["CFBundleIdentifier"] + ".installer", "--version", version,
            "--min-os-version", info["LSMinimumSystemVersion"], "--compression", "latest",
            "--install-location", "/Applications/PluginShelf", component)
        requirements = work / "requirements.plist"
        requirements.write_bytes(plistlib.dumps({"os": [info["LSMinimumSystemVersion"]], "arch": ["arm64", "x86_64"]}))
        result = work / f"{name}-{version}-universal.pkg"
        run("productbuild", "--product", requirements, "--package", component, result)
        result.replace(output / result.name)


if __name__ == "__main__":
    main()
