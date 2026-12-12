#!/usr/bin/env python3
"""T19 kill drill: end the recording app mid-chunk with `simctl terminate`, repeatedly.

RecorderTests/testKillDrill runs in the app's own process in the Simulator and records a
synthetic tone into Application Support/KillDrill. This script watches that audio folder
from the Mac, ends the app at a chosen point in a chunk, and records what the kill left.
Each next launch checks the files and recovers before it records again; a last launch
only recovers. Python 3.11+, no third-party modules.

    set -a; . ~/.ernote-apple-env; set +a
    python3 scripts/sim-kill-drill.py [--repeat N]

The XCFramework must already be built (scripts/build-xcframework.sh). xcodebuild reports
each recording run as crashed; that is the kill. The app's bundle ID is read from the
build and never printed.
"""
import argparse
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
DERIVED = ROOT / "target/apple-smoke/production-Debug"
APP = DERIVED / "Build/Products/Debug-iphonesimulator/ErNote.app"
TEST = "ErNoteTests/RecorderTests/testKillDrill"
SHORT = 5.0
SHIPPED = 30.0
# (chunk length, kill point measured from the end of the newest finished chunk, label)
SHORT_ROUNDS = [
    (SHORT, 0.5, "just after a chunk opens"),
    (SHORT, 2.5, "mid-chunk"),
    (SHORT, 4.8, "just before the boundary"),
    (SHORT, SHORT + 0.03, "as the chunk is renamed"),
]
SHIPPED_ROUND = (SHIPPED, SHIPPED - 0.5, "shipped 30 s chunk, just before the boundary")


def fail(message):
    raise SystemExit(f"Kill drill failed: {message}")


def now_ms():
    return int(time.time() * 1000)


def environment():
    udid = os.environ.get("IOS_SIMULATOR_UDID")
    required = ("DEVELOPER_DIR", "EXPECTED_XCODE_VERSION", "EXPECTED_XCODE_BUILD")
    if not udid or any(not os.environ.get(key) for key in required):
        fail("source ~/.ernote-apple-env first (IOS_SIMULATOR_UDID, DEVELOPER_DIR, EXPECTED_XCODE_*)")
    xcode = subprocess.run(["xcodebuild", "-version"], check=True, capture_output=True, text=True).stdout.strip()
    expected = f"Xcode {os.environ['EXPECTED_XCODE_VERSION']}\nBuild version {os.environ['EXPECTED_XCODE_BUILD']}"
    if xcode != expected:
        fail("the selected Xcode differs from EXPECTED_XCODE_VERSION/BUILD")
    manifest = ROOT / "ios/ErNoteKit/Artifacts/build-manifest.json"
    if not manifest.exists():
        fail("no XCFramework; run scripts/build-xcframework.sh first")
    return udid, xcode, json.loads(manifest.read_text())


def xcodebuild(action, udid):
    return ["xcodebuild", "-project", str(ROOT / "ios/ErNote.xcodeproj"), "-scheme", "ErNoteSmoke",
            "-configuration", "Debug", "-destination", f"platform=iOS Simulator,id={udid}",
            "-derivedDataPath", str(DERIVED), "EXCLUDED_ARCHS=x86_64", "CODE_SIGNING_ALLOWED=NO", *action]


def check_log(log):
    text = log.read_text(errors="replace")
    if "ER_FFI_PRIVATE_SENTINEL" in text:
        fail(f"private sentinel in {log.name}")
    if "Thread Performance Checker" in text:
        fail(f"Thread Performance Checker reported a priority inversion ({log})")
    return text


class Chunk:
    def __init__(self, path):
        segment, position, start, end = path.stem.split("_")
        self.path, self.name = path, path.name
        self.segment, self.position = segment, int(position)
        self.start_ms, self.end_ms = int(start), int(end)


def chunks(folder):
    if folder is None or not folder.is_dir():
        return []
    return sorted((Chunk(p) for p in folder.glob("*.m4a")), key=lambda c: (c.segment, c.position))


def audio_folder(udid, bundle):
    result = subprocess.run(["xcrun", "simctl", "get_app_container", udid, bundle, "data"],
                            capture_output=True, text=True)
    if result.returncode != 0:
        return None  # not installed yet
    return Path(result.stdout.strip()) / "Library/Application Support/KillDrill/device.sqlite.audio"


def launch(mode, chunk, udid, log):
    env = dict(os.environ, TEST_RUNNER_ER_KILL_DRILL=mode, TEST_RUNNER_ER_KILL_DRILL_CHUNK=str(chunk))
    handle = log.open("w")
    process = subprocess.Popen(xcodebuild(["test-without-building", f"-only-testing:{TEST}"], udid),
                               cwd=ROOT, env=env, stdout=handle, stderr=subprocess.STDOUT)
    return process, handle


def kill_round(index, mode, plan, udid, bundle, out):
    chunk, offset, label = plan
    log = out / f"round-{index}-{mode}.log"
    known = {c.name for c in chunks(audio_folder(udid, bundle))}
    print(f"Round {index}: {mode}, {chunk:g} s chunks, kill {offset:g} s after a boundary ({label})", flush=True)
    process, handle = launch(mode, chunk, udid, log)
    try:
        deadline = time.monotonic() + chunk + 240
        while True:
            if process.poll() is not None:
                fail(f"round {index} ended before the kill; see {log}")
            if time.monotonic() > deadline:
                process.kill()
                fail(f"round {index} wrote no chunk; see {log}")
            folder = audio_folder(udid, bundle)
            new = [c for c in chunks(folder) if c.name not in known]
            if new:
                break
            time.sleep(0.02)
        segment = new[0].segment
        target = max(c.end_ms for c in new) + int(offset * 1000)
        while now_ms() > target - 20:  # too late for this chunk: same point in the next
            target += int(chunk * 1000)
        time.sleep((target - now_ms()) / 1000)
        requested = now_ms()
        subprocess.run(["xcrun", "simctl", "terminate", udid, bundle], check=True, capture_output=True)
        killed = now_ms()
        try:
            status = process.wait(timeout=240)
        except subprocess.TimeoutExpired:
            process.kill()
            fail(f"xcodebuild didn't finish after the kill; see {log}")
    finally:
        handle.close()
    check_log(log)
    if status == 0:
        fail(f"round {index} passed, so the app wasn't killed while recording; see {log}")

    finished = [c for c in chunks(folder) if c.segment == segment]
    partials = sorted(folder.glob(f"{segment}_*.partial"))
    if [c.position for c in finished] != list(range(len(finished))):
        fail(f"round {index}: finished chunks aren't positions 0..n-1")
    for c in finished:
        if b"moov" not in c.path.read_bytes():
            fail(f"round {index}: {c.name} was renamed without its index")
    if len(partials) > 1:
        fail(f"round {index}: {len(partials)} unfinished files from one kill")
    if partials and partials[0].stem != f"{segment}_{len(finished)}":
        fail(f"round {index}: the unfinished file isn't the next position")
    last_end = finished[-1].end_ms
    return {
        "round": index, "mode": mode, "chunk_s": chunk, "kill_after_boundary_s": offset, "label": label,
        "finished_chunks": len(finished), "unfinished_files": len(partials),
        "unfinished_bytes": partials[0].stat().st_size if partials else 0,
        "unfinished_has_index": bool(partials) and b"moov" in partials[0].read_bytes(),
        # Audio after the last renamed chunk is lost. From the request to the return of
        # `simctl terminate`: the lower bound and the upper (reported) bound.
        "lost_s_min": round((requested - last_end) / 1000, 3),
        "lost_s": round((killed - last_end) / 1000, 3),
        "log": log.name,
    }


def recover_round(index, udid, out):
    log = out / f"round-{index}-recover.log"
    print(f"Round {index}: recover the last kill and stop", flush=True)
    process, handle = launch("recover", SHIPPED, udid, log)
    try:
        status = process.wait(timeout=600)
    finally:
        handle.close()
    text = check_log(log)
    if status != 0 or "testKillDrill]' passed" not in text:
        fail(f"the final recovery didn't pass; see {log}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--repeat", type=int, default=1, help="Repeat the 5-second rounds (default 1)")
    args = parser.parse_args()
    if args.repeat < 1:
        parser.error("--repeat must be at least 1")
    udid, xcode, manifest = environment()
    out = ROOT / "target/apple-run/kill-drill" / time.strftime("%Y%m%d-%H%M%S")
    out.mkdir(parents=True)

    subprocess.run(["xcrun", "simctl", "bootstatus", udid, "-b"], check=True, capture_output=True)
    print("Building the Debug app and tests", flush=True)
    build_log = out / "build.log"
    with build_log.open("w") as handle:
        if subprocess.run(xcodebuild(["build-for-testing"], udid), cwd=ROOT,
                          stdout=handle, stderr=subprocess.STDOUT).returncode != 0:
            fail(f"build-for-testing failed; see {build_log}")
    with (APP / "Info.plist").open("rb") as plist:
        bundle = plistlib.load(plist)["CFBundleIdentifier"]

    plans = SHORT_ROUNDS * args.repeat + [SHIPPED_ROUND]
    results = []
    for index, plan in enumerate(plans, start=1):
        results.append(kill_round(index, "start" if index == 1 else "resume", plan, udid, bundle, out))
        r = results[-1]
        print(f"  killed with {r['finished_chunks']} finished chunks, {r['unfinished_files']} unfinished "
              f"({r['unfinished_bytes']} bytes); lost {r['lost_s']:.2f} s", flush=True)
    recover_round(len(plans) + 1, udid, out)

    worst = max(results, key=lambda r: r["lost_s"])
    worst_short = max((r for r in results if r["chunk_s"] == SHORT), key=lambda r: r["lost_s"])
    summary = {
        "xcode": xcode, "simulator": udid, "xcframework_commit": manifest.get("commit"),
        "xcframework_source_dirty": manifest.get("source_dirty"),
        "commit": subprocess.run(["git", "rev-parse", "HEAD"], cwd=ROOT, capture_output=True, text=True).stdout.strip(),
        "tree_dirty": bool(subprocess.run(["git", "status", "--porcelain"], cwd=ROOT, capture_output=True,
                                          text=True).stdout.strip()),
        "kills": results, "worst_lost_s": worst["lost_s"], "worst_round": worst["round"],
        "worst_lost_s_short_chunks": worst_short["lost_s"],
    }
    (out / "results.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(f"\nPassed: {len(results)} kills, every one recovered. Worst loss {worst['lost_s']:.2f} s "
          f"(round {worst['round']}, {worst['chunk_s']:g} s chunks); with {SHORT:g} s chunks "
          f"{worst_short['lost_s']:.2f} s.\nResults: {out / 'results.json'}")


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        sys.exit(f"Kill drill failed: {' '.join(error.cmd[:3])} exited {error.returncode}")
