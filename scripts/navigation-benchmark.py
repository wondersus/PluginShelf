#!/usr/bin/env python3
"""Measure AppKit navigation and main-run-loop display callback gaps."""

import argparse
import json
import math
import os
from pathlib import Path
import platform
import statistics
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SWIFT_PROJECT = ROOT / "scripts" / "swift-project.sh"
MODULES = ("RackCore", "InstallerShelfCore", "InstallerShelfWorkflow", "PluginShelf")
SCENARIOS = ("first", "steady", "rapid", "dwell", "alternate")
OBSERVATION_SECONDS = 0.25


def percentiles(samples):
    if not samples:
        return {}
    ordered = sorted(samples)
    return {
        "median": statistics.median(samples),
        "p95": ordered[math.ceil(len(ordered) * 0.95) - 1],
        "max": ordered[-1],
    }


def summarize(result):
    ticks = result["ticks"]
    refresh = statistics.median(tick["refreshInterval"] for tick in ticks if tick["refreshInterval"] > 0)
    detail = {}
    for scenario in SCENARIOS:
        actions = [action for action in result["actions"] if action["scenario"] == scenario]
        if not actions:
            continue
        inside_animation = [
            (previous, current)
            for previous, current in zip(ticks, ticks[1:])
            if any(previous["callback"] < action["input"] + OBSERVATION_SECONDS
                   and current["callback"] >= action["input"] for action in actions)
        ]
        gaps = [current["callback"] - previous["callback"] for previous, current in inside_animation]
        skipped = sum(max(0, round((current["displayTime"] - previous["displayTime"]) / refresh) - 1)
                      for previous, current in inside_animation)
        ready = [action["readyMs"] for action in actions if "readyMs" in action]
        detail[scenario] = {
            "actions": len(actions),
            "ready_before_next_action": len(ready),
            "dispatch_ms": percentiles([action["dispatchMs"] for action in actions]),
            "ready_ms": percentiles(ready),
            "callback_gap_ms": percentiles([gap * 1_000 for gap in gaps]),
            "callback_intervals": len(gaps),
            "late_callback_intervals": sum(gap > 1.5 * refresh for gap in gaps),
            "estimated_skipped_callback_opportunities": skipped,
        }
    return refresh * 1_000, detail


def summarize_sidebar(result):
    ticks = result["ticks"]
    refresh = statistics.median(tick["refreshInterval"] for tick in ticks if tick["refreshInterval"] > 0)

    def right_edges(windows):
        mismatches = []
        offsets = []
        for window in windows:
            samples = [tick for tick in ticks if window["input"] <= tick["callback"] <= window["end"]]
            offsets.extend(tick["hostedRightEdgeOffset"] for tick in samples)
            mismatches.extend((tick["callback"] - window["input"]) * 1_000 for tick in samples
                              if abs(tick["hostedRightEdgeOffset"]) > 1)
        return {
            "right_edge_samples": len(offsets),
            "mismatched_right_edge_ticks": len(mismatches),
            "maximum_right_clip_points": max([0, *offsets]),
            "maximum_uncovered_right_points": max([0, *(-offset for offset in offsets)]),
            "last_right_edge_mismatch_ms": max(mismatches, default=None),
        }

    summary = {}
    for opening in (True, False):
        actions = [action for action in result["actions"] if action["opening"] == opening]
        callback_gaps = []
        first_response = []
        first_steps = []
        largest_steps = []
        intermediate_width_counts = []
        hosted_width_counts = []
        for action in actions:
            start, end = action["input"], action["input"] + OBSERVATION_SECONDS
            callback_gaps.extend(current["callback"] - previous["callback"]
                                 for previous, current in zip(ticks, ticks[1:])
                                 if previous["callback"] < end and current["callback"] >= start)
            samples = [tick for tick in ticks if start <= tick["callback"] <= action["end"]]
            before = next(tick for tick in reversed(ticks) if tick["callback"] < start)
            if changed := next((tick for tick in samples if abs(tick["detailLeading"] - before["detailLeading"]) > 1), None):
                first_response.append((changed["callback"] - start) * 1_000)
                first_steps.append(abs(changed["detailLeading"] - before["detailLeading"]))
            largest_steps.append(max(abs(current["detailLeading"] - previous["detailLeading"])
                                     for previous, current in zip([before, *samples], samples)))
            lower, upper = sorted((before["detailLeading"], samples[-1]["detailLeading"]))
            intermediate_width_counts.append(len({round(tick["detailLeading"], 1) for tick in samples
                                                  if lower + 1 < tick["detailLeading"] < upper - 1}))
            hosted_width_counts.append(len({round(tick["hostedPageWidth"], 1) for tick in samples}))
        summary["open" if opening else "close"] = {
            "actions": len(actions),
            "final_width_points": percentiles([action["finalWidth"] for action in actions]),
            "dispatch_ms": percentiles([action["dispatchMs"] for action in actions]),
            "first_width_response_ms": percentiles(first_response),
            "first_visible_step_points": percentiles(first_steps),
            "largest_geometry_step_points": percentiles(largest_steps),
            "intermediate_split_width_samples": percentiles(intermediate_width_counts),
            "distinct_hosted_page_widths": percentiles(hosted_width_counts),
            "callback_gap_ms": percentiles([gap * 1_000 for gap in callback_gaps]),
            "callback_intervals": len(callback_gaps),
            "late_callback_intervals": sum(gap > 1.5 * refresh for gap in callback_gaps),
            "controls": sorted({action["control"] for action in actions}),
            **right_edges(actions),
        }
    for action in result["compactActions"]:
        summary["compact_open" if action["opening"] else "compact_close"] = right_edges([action])
    summary["reversal"] = right_edges([result["reversal"]])
    summary["compact_reversal"] = right_edges([result["compactReversal"]])
    return refresh * 1_000, summary


def build_probe(options, executable, log):
    env = os.environ.copy()
    env.pop("PLUGIN_SHELF_PERFORMANCE", None)
    env.pop("PLUGIN_SHELF_NATIVE_UI", None)
    source = options.source.resolve()
    if not options.skip_build:
        subprocess.run([SWIFT_PROJECT, "test", "-c", "release", "-Xswiftc", "-Osize", "--disable-xctest",
                        "--filter", "shelfPalettePreservesReadingContrast"],
                       cwd=source, env=env, stdout=log, stderr=subprocess.STDOUT, check=True)
    build = Path(subprocess.check_output([SWIFT_PROJECT, "build", "-c", "release", "--show-bin-path"],
                                         cwd=source, env=env, text=True).strip())
    objects = []
    for module in MODULES:
        compiled = sorted((build / f"{module}.build").glob("*.swift.o"))
        if not compiled:
            raise SystemExit(f"Missing compiled release objects for {module}. Run without --skip-build.")
        objects.extend(compiled)
    probe = "SidebarRevealBenchmark.swift" if options.sidebar_reveal else "NavigationBenchmark.swift"
    sdk = subprocess.check_output([SWIFT_PROJECT, "sdk-path"], cwd=source, env=env, text=True).strip()
    subprocess.run(["xcrun", "swiftc", "-sdk", sdk, "-parse-as-library", "-target", f"{platform.machine()}-apple-macos15.0",
                    "-I", str(build / "Modules"), "-I", str(source / "Sources" / "CArchive"),
                    str(ROOT / "Tests" / "Support" / probe),
                    *map(str, objects), "-larchive", "-o", str(executable)],
                   cwd=source, env=env, stdout=log, stderr=subprocess.STDOUT, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=ROOT,
                        help="Source tree to build and measure with this probe.")
    parser.add_argument("--revision", help="Revision label for a source tree exported with git archive.")
    parser.add_argument("--rounds", type=int, default=3,
                        help="Ten clicks per navigation round or one close/open pair for the sidebar.")
    parser.add_argument("--dwell", action="store_true",
                        help="Add eight page switches separated by 1.15 seconds of reading time.")
    parser.add_argument("--sidebar-reveal", action="store_true",
                        help="Measure opening and closing with the window's native toolbar action.")
    parser.add_argument("--reduce-motion", action="store_true",
                        help="Override the sidebar probe's SwiftUI environment to enable Reduce Motion.")
    parser.add_argument("--require-matched-edges", action="store_true",
                        help="Fail if the live page and window content right edges differ by over one point during a sidebar toggle.")
    parser.add_argument("--skip-build", action="store_true", help="Use already compiled release test objects.")
    parser.add_argument("--output", type=Path, default=Path("dist/validation/navigation.json"))
    options = parser.parse_args()
    if not 1 <= options.rounds <= 20:
        parser.error("--rounds must be between 1 and 20")
    if options.reduce_motion and not options.sidebar_reveal:
        parser.error("--reduce-motion requires --sidebar-reveal")
    if options.require_matched_edges and not options.sidebar_reveal:
        parser.error("--require-matched-edges requires --sidebar-reveal")
    if options.dwell and options.sidebar_reveal:
        parser.error("--dwell measures page navigation and cannot be combined with --sidebar-reveal")
    output = options.output.resolve()
    output.parent.mkdir(parents=True, exist_ok=True)
    log_path = output.with_suffix(".log")
    with tempfile.TemporaryDirectory(prefix="shelf-navigation-", dir="/private/tmp") as name, log_path.open("w") as log:
        fixture = Path(name)
        executable = fixture / "NavigationBenchmark"
        result_path = fixture / "result.json"
        try:
            build_probe(options, executable, log)
            env = os.environ.copy()
            env.pop("PLUGIN_SHELF_SIDEBAR_REDUCE_MOTION", None)
            env.pop("PLUGIN_SHELF_NAVIGATION_DWELL", None)
            if options.reduce_motion:
                env["PLUGIN_SHELF_SIDEBAR_REDUCE_MOTION"] = "1"
            if options.dwell:
                env["PLUGIN_SHELF_NAVIGATION_DWELL"] = "1"
            subprocess.run([str(executable), str(fixture / "Fixtures"), str(options.rounds), str(result_path)],
                           stdout=log, stderr=subprocess.STDOUT, env=env, check=True,
                           timeout=25 + options.rounds * 6 + (12 if options.dwell else 0))
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
            raise SystemExit(f"Navigation probe failed. See {log_path}.") from error
        result = json.loads(result_path.read_text())
    revision = options.revision
    if revision is None:
        detected = subprocess.run(["git", "rev-parse", "HEAD"], cwd=options.source, text=True, capture_output=True)
        if detected.returncode == 0:
            revision = detected.stdout.strip()
    refresh_ms, summary = summarize_sidebar(result) if options.sidebar_reveal else summarize(result)
    report = {
        "revision": revision,
        "platform": platform.platform(),
        "machine": platform.machine(),
        "sdk": subprocess.check_output([SWIFT_PROJECT, "sdk-version"], text=True).strip(),
        "requested_hz": 60,
        "median_refresh_interval_ms": refresh_ms,
        "observation_window_ms": OBSERVATION_SECONDS * 1_000,
        "summary": summary,
        **result,
    }
    output.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps(summary, ensure_ascii=False, indent=2))
    print(f"Raw callbacks and actions: {output}")
    if options.require_matched_edges:
        failed = [name for name, window in summary.items()
                  if not window["right_edge_samples"] or window["mismatched_right_edge_ticks"]]
        if failed:
            raise SystemExit(f"Sidebar right-edge regression in {', '.join(failed)}. See {output}.")


if __name__ == "__main__":
    main()
