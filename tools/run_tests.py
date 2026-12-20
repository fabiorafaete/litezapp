"""Compile and run every automated LiteZapp test.

    python tools/run_tests.py              run everything
    python tools/run_tests.py status rede  run only tests whose name contains one of the words

LITEZAPP_TEST_JOBS sets how many tests build and run at the same time (default: half of the processors).

Each test runs with its own temporary LOCALAPPDATA and APPDATA, so it never touches real user data.
Exit code 0 means every test passed.
"""
import concurrent.futures
import hashlib
import os
import pathlib
import subprocess
import sys
import tempfile
import time

import get_dlls

ROOT = pathlib.Path(__file__).resolve().parent.parent
TIMEOUT_SECONDS = 600

# These need a running process, audio hardware or the network, so they are run by hand.
MANUAL = {"test_online_transcription"}


def run_test(source: pathlib.Path, cache: pathlib.Path) -> tuple[bool, str]:
    with tempfile.TemporaryDirectory(prefix="litezapp_test_", ignore_cleanup_errors=True) as data:
        executable = cache / f"{source.stem}.exe"
        build = subprocess.run(
            ["nim", "c", "--app:console", "--hints:off", "--warnings:off", "-d:reuseResources",
             f"--nimcache:{cache / source.stem}", f"-o:{executable}", str(source)],
            cwd=ROOT, capture_output=True, text=True, encoding="utf-8", errors="replace")
        if build.returncode != 0:
            return False, "BUILD FAILED\n" + build.stdout + build.stderr
        env = dict(os.environ, LOCALAPPDATA=data, APPDATA=data)
        env["PATH"] = str(ROOT / "bin") + os.pathsep + env["PATH"]
        try:
            run = subprocess.run([str(executable)], cwd=ROOT, env=env, capture_output=True, text=True,
                                 encoding="utf-8", errors="replace", timeout=TIMEOUT_SECONDS)
        except subprocess.TimeoutExpired:
            return False, f"TIMED OUT after {TIMEOUT_SECONDS} s"
        return run.returncode == 0, run.stdout + run.stderr


def timed_test(source: pathlib.Path, cache: pathlib.Path) -> tuple[bool, str, float]:
    start = time.time()
    ok, output = run_test(source, cache)
    return ok, output, time.time() - start


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    words = sys.argv[1:]
    tests = [p for p in sorted((ROOT / "tests").glob("test_*.nim"))
             if p.stem not in MANUAL and (not words or any(w in p.stem for w in words))]
    if not tests:
        print("No test matches.")
        return 2
    outdated = get_dlls.problems()
    if outdated:
        print("WARNING: the DLLs of bin/ are not the ones of this code, so tests may fail.\n  " + "\n  ".join(outdated)
              + "\n  To solve it: python tools/get_dlls.py\n", flush=True)
    # One folder per checkout: two worktrees testing at once would delete each other's object files.
    checkout = hashlib.sha1(str(ROOT).lower().encode()).hexdigest()[:8]
    cache = pathlib.Path(tempfile.gettempdir()) / f"litezapp_tests_{checkout}"
    cache.mkdir(exist_ok=True)
    jobs = int(os.environ.get("LITEZAPP_TEST_JOBS") or max(1, (os.cpu_count() or 2) // 2))
    failed = []
    with concurrent.futures.ThreadPoolExecutor(jobs) as pool:
        running = {pool.submit(timed_test, source, cache): source for source in tests}
        for done in concurrent.futures.as_completed(running):
            name = running[done].stem
            ok, output, seconds = done.result()
            print(f"{'ok  ' if ok else 'FAIL'} {name} ({seconds:.0f} s)", flush=True)
            if not ok:
                failed.append(name)
                print(output[-4000:], flush=True)
    print(f"\n{len(tests) - len(failed)} of {len(tests)} passed."
          + (f" Failed: {', '.join(failed)}" if failed else ""))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
