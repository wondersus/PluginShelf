#!/usr/bin/env python3
"""Run PluginShelf's release-mode probes and compare recorded distributions."""

import argparse
import json
import math
import os
from pathlib import Path
import platform
import re
import statistics
import subprocess
import sys
from datetime import datetime, timezone

ROOT = Path(__file__).resolve().parent.parent
SWIFT_PROJECT = ROOT / "scripts" / "swift-project.sh"
PROBES = {"catalog": "Catalog", "installers": "Installers", "disk": "Disk", "recognition": "Recognition",
          "snapshots": "SnapshotComparison", "ui": "Window"}
LINE = re.compile(r"^SHELF_PERF\t([a-z0-9.-]+)\t(\d+)\t([\d,]+)$")


def command(*args, source=ROOT):
    return subprocess.check_output(args, cwd=source, text=True).strip()


def summarize(samples):
    ordered = sorted(samples)
    return {
        "samples": len(ordered),
        "median_ms": statistics.median(ordered) / 1_000_000,
        "p95_ms": ordered[math.ceil(0.95 * len(ordered)) - 1] / 1_000_000,
    }


def collect(options):
    options.output = options.output.resolve()
    options.output.mkdir(parents=True, exist_ok=True)
    source = options.source.resolve()
    filters = options.suite or [name for name in PROBES if name != "ui" or options.ui]
    expression = "performance(" + "|".join(PROBES[part] for part in filters) + ")"
    args = [str(SWIFT_PROJECT), "test", "-c", "release", "-Xswiftc", "-Osize",
            "--disable-xctest", "--no-parallel", "--filter", expression]
    if options.skip_build:
        args.append("--skip-build")
    env = dict(os.environ, PLUGIN_SHELF_PERFORMANCE="1")
    if "ui" in filters:
        env["PLUGIN_SHELF_PERF_UI"] = "1"
    rows = {}
    notes = []
    with (options.output / "benchmark.log").open("w", encoding="utf-8") as log:
        with subprocess.Popen(args, cwd=source, env=env, text=True, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT) as process:
            for line in process.stdout:
                log.write(line)
                log.flush()
                if match := LINE.fullmatch(line.rstrip("\n")):
                    metric, checksum, raw = match.groups()
                    if metric in rows:
                        raise ValueError(f"Repeated metric {metric}")
                    samples = [int(value) for value in raw.split(",")]
                    rows[metric] = {"checksum": int(checksum), "ns": samples, **summarize(samples)}
                    print(f"{metric:38} {rows[metric]['median_ms']:9.3f} ms median", flush=True)
                if line.startswith("SHELF_PERF_NOTE\t"):
                    notes.append(line.strip())
            if process.wait():
                raise SystemExit(f"Benchmark failed. See {log.name}")
    expected = {"catalog": "catalog.", "installers": "installers.", "disk": "disk.", "recognition": "recognition.",
                "snapshots": "snapshots.", "ui": "window."}
    for name in filters:
        if not any(metric.startswith(expected[name]) for metric in rows):
            raise SystemExit(f"Missing measurements for {name}")
    report = {"recorded_utc": datetime.now(timezone.utc).isoformat(), "revision": command("git", "rev-parse", "HEAD", source=source),
              "dirty": bool(command("git", "status", "--porcelain", source=source)), "os": command("sw_vers", "-productVersion"),
              "sdk": command(SWIFT_PROJECT, "sdk-version", source=source),
              "device": command("sysctl", "-n", "hw.model"), "architecture": platform.machine(),
              "swift": command("swift", "--version").splitlines()[-2:], "args": args, "measurements": rows, "notes": notes}
    (options.output / "benchmark.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    return report


def compare(before, after):
    left, right = before["measurements"], after["measurements"]
    fields = ("os", "device", "architecture", "swift", "sdk")
    if any(before.get(field) != after.get(field) for field in fields):
        print("Environment differs. Treat this comparison as informational.", file=sys.stderr)
    print("| 指标 | 之前中位数 ms | 之后中位数 ms | 中位数变化 | 之前 P95 ms | 之后 P95 ms |")
    print("| --- | ---: | ---: | ---: | ---: | ---: |")
    for metric in left:
        if metric not in right:
            continue
        a, b = left[metric], right[metric]
        change = 100 * (b["median_ms"] / a["median_ms"] - 1)
        print(f"| {metric} | {a['median_ms']:.3f} | {b['median_ms']:.3f} | {change:+.1f}% | "
              f"{a['p95_ms']:.3f} | {b['p95_ms']:.3f} |")
        if a["checksum"] != b["checksum"]:
            raise SystemExit(f"Result checksum differs for {metric}: {a['checksum']} != {b['checksum']}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    actions = parser.add_subparsers(dest="action", required=True)
    run = actions.add_parser("run")
    run.add_argument("output", type=Path)
    run.add_argument("--source", type=Path, default=ROOT, help="Source tree to build and measure")
    run.add_argument("--suite", choices=PROBES, action="append")
    run.add_argument("--ui", action="store_true", help="Include the native window in a graphical login session")
    run.add_argument("--skip-build", action="store_true", help="Use the existing release-mode test executable")
    diff = actions.add_parser("compare")
    diff.add_argument("before", type=Path)
    diff.add_argument("after", type=Path)
    options = parser.parse_args()
    if options.action == "run":
        collect(options)
    else:
        compare(json.loads(options.before.read_text()), json.loads(options.after.read_text()))


if __name__ == "__main__":
    main()

