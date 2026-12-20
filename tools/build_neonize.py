"""Test and build the Neonize DLL from neonize-src, and copy it to bin/.

    python tools/build_neonize.py              test, build and copy
    python tools/build_neonize.py --no-tests   only build and copy
    python tools/build_neonize.py --yes        download Go without asking, when it is missing

It needs Go and the gcc of MinGW-w64. The gcc is the same that Nim uses. Without Go, this script offers to download the
official one to .tools/go, inside the project: nothing is installed in Windows, and deleting the folder removes it.
"""
import argparse
import hashlib
import io
import os
import pathlib
import re
import shutil
import subprocess
import sys
import zipfile

import get_dlls

ROOT = get_dlls.ROOT
LOCAL_GO = ROOT / ".tools" / "go"

# From https://go.dev/dl/. Change both together.
GO_VERSION = "1.27.5"
GO_SHA256 = "d32fac0b088b92c35df5c230fd5e8a71f3b68c5196c5c53dd349cbcb989e1847"
GO_OLDEST = (1, 26)   # neonize-src/goneonize/go.mod. A newer toolchain, when needed, is fetched by Go itself.


def go_version(program: str) -> tuple[int, int]:
    try:
        text = subprocess.run([program, "version"], capture_output=True, text=True, cwd=ROOT).stdout
    except OSError:
        return (0, 0)
    found = re.search(r"go(\d+)\.(\d+)", text)
    return (int(found[1]), int(found[2])) if found else (0, 0)


def find_go() -> str:
    for program in (shutil.which("go"), str(LOCAL_GO / "bin" / "go.exe")):
        if program and go_version(program) >= GO_OLDEST:
            return program
    return ""


def download_go() -> str:
    url = f"https://go.dev/dl/go{GO_VERSION}.windows-amd64.zip"
    print(f"Downloading {url}", flush=True)
    data = get_dlls.download(url)
    if hashlib.sha256(data).hexdigest() != GO_SHA256:
        raise get_dlls.Problem(f"{url} is not the expected file")
    unpacking = LOCAL_GO.with_name("go.new")
    shutil.rmtree(unpacking, ignore_errors=True)
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        archive.extractall(unpacking)
    shutil.rmtree(LOCAL_GO, ignore_errors=True)
    (unpacking / "go").rename(LOCAL_GO)
    unpacking.rmdir()
    return str(LOCAL_GO / "bin" / "go.exe")


def wants_go(yes: bool) -> bool:
    print(f"Go {GO_OLDEST[0]}.{GO_OLDEST[1]} or newer was not found.")
    if yes:
        return True
    try:
        answer = input(f"Download Go {GO_VERSION} from go.dev to {LOCAL_GO} (75 MB)? [y/N] ")
    except EOFError:
        return False
    return answer.strip().lower() in ("y", "yes", "s", "sim", "si", "sí")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--no-tests", action="store_true")
    parser.add_argument("--yes", action="store_true")
    options = parser.parse_args()
    if not shutil.which("gcc"):
        print("gcc was not found. It is the same one that Nim needs. To install it:\n"
              "    winget install BrechtSanders.WinLibs.POSIX.UCRT\nThen open another terminal.")
        return 1
    go = find_go()
    try:
        if not go:
            if not wants_go(options.yes):
                print("Nothing was downloaded. Install Go from https://go.dev/dl/ or run again with --yes.")
                return 1
            go = download_go()
    except get_dlls.Problem as problem:
        print(problem)
        return 1
    print(f"Go: {go}", flush=True)
    code_id = get_dlls.neonize_code_id()
    environment = dict(os.environ, PATH=str(pathlib.Path(go).parent) + os.pathsep + os.environ["PATH"])
    command = ["cmd", "/c", str(ROOT / "neonize-src" / "build_dll.bat")] + (["/notests"] if options.no_tests else [])
    result = subprocess.run(command, cwd=ROOT, env=environment).returncode
    if result == 0:
        get_dlls.stamp_neonize(code_id)
    return result


if __name__ == "__main__":
    sys.exit(main())
