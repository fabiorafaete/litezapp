"""Put in bin/ the DLLs that this version of the code needs.

    python tools/get_dlls.py            download what is missing or outdated
    python tools/get_dlls.py --check    only tell what is missing or outdated
    python tools/get_dlls.py --build    also build the Neonize DLL when nobody published one for this code

tools/dlls.json lists every file, where it comes from and its SHA-256: a file that does not match is refused.
The Neonize DLL is made from neonize-src, so it is identified by the code that made it. See docs/dlls.md.
"""
import argparse
import concurrent.futures
import hashlib
import io
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import urllib.error
import urllib.request
import zipfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
BIN = ROOT / "bin"
LIST = ROOT / "tools" / "dlls.json"
REPOSITORY = "fabiorafaete/litezapp"
RELEASE = "bin-dlls"
OURS = f"https://github.com/{REPOSITORY}/releases/download/{RELEASE}/"

NEONIZE = "neonize-windows-amd64.dll"
NEONIZE_STAMP = "neonize-windows-amd64.json"
NEONIZE_CODE = ["neonize-src/goneonize", "neonize-src/meowcaller", "neonize-src/whatsmeow-lz"]


class Problem(Exception):
    """Something the person has to solve. The text is shown as it is."""


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def has(path: pathlib.Path, digest: str) -> bool:
    return path.is_file() and sha256(path.read_bytes()) == digest


def packages() -> dict:
    return json.loads(LIST.read_text(encoding="utf-8"))


def required_dlls() -> list[str]:
    """Every DLL of the app, for the release package."""
    names = [pathlib.PurePosixPath(target).name for package in packages().values() for target in package["files"]]
    return sorted([name for name in names if name.endswith(".dll")] + [NEONIZE], key=str.lower)


def license_files() -> list[str]:
    return sorted(target for package in packages().values() for target in package["files"] if not target.endswith(".dll"))


# ------------------------------------------------------------------ Neonize

def neonize_code_id() -> str:
    """Identifies the code of the DLL as it is on disk, with changes not committed yet. Line endings don't count."""
    listed = subprocess.run(["git", "ls-files", "-co", "--exclude-standard", "-z", "--", *NEONIZE_CODE],
                            cwd=ROOT, capture_output=True, check=True).stdout.decode("utf-8")
    total = hashlib.sha256()
    for name in sorted(set(listed.split("\0")) - {""}):
        path = ROOT / name
        if name.endswith(".md") or not path.is_file():
            continue
        content = path.read_bytes().replace(b"\r\n", b"\n")
        total.update(f"{name}\0{sha256(content)}\n".encode())
    return total.hexdigest()[:16]


def stamp_neonize(code_id: str) -> None:
    stamp = {"code": code_id, "sha256": sha256((BIN / NEONIZE).read_bytes())}
    (BIN / NEONIZE_STAMP).write_text(json.dumps(stamp) + "\n", encoding="utf-8")


def neonize_problem(code_id: str) -> str:
    dll = BIN / NEONIZE
    if not dll.is_file():
        return f"{NEONIZE} is missing"
    try:
        stamp = json.loads((BIN / NEONIZE_STAMP).read_text(encoding="utf-8"))
        if has(dll, stamp["sha256"]):
            return "" if stamp["code"] == code_id else f"{NEONIZE} was made from another version of neonize-src"
    except (OSError, ValueError, KeyError):
        pass
    return f"{NEONIZE}: it is not known which code made it"


# ------------------------------------------------------------------ check and download

def wrong_files(package: dict) -> list[str]:
    return [target for target, (_, digest) in package["files"].items() if not has(BIN / target, digest)]


def problems() -> list[str]:
    result = [f"{target} is missing or is not version {package['version']} of {name}"
              for name, package in packages().items() for target in wrong_files(package)]
    neonize = neonize_problem(neonize_code_id())
    return result + ([neonize] if neonize else [])


def download(url: str) -> bytes:
    """None of the addresses needs an account, but this repository does while it is private: then the GitHub CLI gets it."""
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "LiteZapp"}), timeout=60) as answer:
            return answer.read()
    except (urllib.error.URLError, OSError) as error:
        if url.startswith(OURS) and shutil.which("gh"):
            with tempfile.TemporaryDirectory() as folder:
                name = url.rsplit("/", 1)[1]
                done = subprocess.run(["gh", "release", "download", RELEASE, "--repo", REPOSITORY, "--pattern", name,
                                       "--dir", folder], capture_output=True)
                if done.returncode == 0:
                    return (pathlib.Path(folder) / name).read_bytes()
        raise Problem(f"could not download {url}: {error}") from error


def member(archive: bytes, url: str, name: str) -> bytes:
    if not url.endswith(".7z"):   # zip and nupkg
        with zipfile.ZipFile(io.BytesIO(archive)) as file:
            return file.read(name)
    # The tar of Windows 10 and 11 also reads 7z, so nothing has to be installed.
    tar = pathlib.Path(os.environ.get("SystemRoot", r"C:\Windows")) / "System32" / "tar.exe"
    with tempfile.TemporaryDirectory() as folder:
        path = pathlib.Path(folder) / "package.7z"
        path.write_bytes(archive)
        done = subprocess.run([str(tar), "-xOf", str(path), name], capture_output=True)
        if done.returncode != 0:
            raise Problem(f"could not open {url}: {done.stderr.decode(errors='replace').strip()}")
        return done.stdout


def save(target: str, data: bytes) -> None:
    """The old file stays until the new one is complete."""
    path = BIN / target
    path.parent.mkdir(parents=True, exist_ok=True)
    new = path.with_name(path.name + ".tmp")
    new.write_bytes(data)
    try:
        os.replace(new, path)
    except PermissionError as error:
        new.unlink(missing_ok=True)
        raise Problem(f"could not replace {path}. Close LiteZapp and run again") from error


def get_package(name: str, package: dict) -> None:
    wrong = wrong_files(package)
    if not wrong:
        print(f"ok        {name} {package['version']}")
        return
    print(f"download  {name} {package['version']}", flush=True)
    failures = []
    for url in package["urls"]:
        try:
            archive = download(url)
            if sha256(archive) != package["sha256"]:
                raise Problem(f"{url} is not the expected file")
            files = {target: member(archive, url, package["files"][target][0]) for target in wrong}
            for target, data in files.items():
                if sha256(data) != package["files"][target][1]:
                    raise Problem(f"{target}, from {url}, is not the expected file")
        except Problem as problem:
            failures.append(str(problem))
            continue
        for target, data in files.items():
            save(target, data)
        return
    raise Problem("; ".join(failures))


def get_neonize(build: bool) -> None:
    code_id = neonize_code_id()
    if not neonize_problem(code_id):
        print("ok        neonize")
        return
    print("download  neonize", flush=True)
    try:
        archive = download(f"{OURS}neonize-{code_id}.zip")
    except Problem:
        if not build:
            raise Problem("there is no published Neonize DLL for this code. Build it: python tools/build_neonize.py")
        print("build     neonize", flush=True)
        command = [sys.executable, str(ROOT / "tools" / "build_neonize.py"), "--no-tests"]
        if subprocess.run(command, cwd=ROOT).returncode != 0:
            raise Problem("the Neonize DLL was not built")
        return
    with zipfile.ZipFile(io.BytesIO(archive)) as file:
        save(NEONIZE, file.read(NEONIZE))
    stamp_neonize(code_id)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--build", action="store_true")
    options = parser.parse_args()
    if options.check:
        found = problems()
        print("\n".join(found) if found else "Every DLL is right.")
        if found:
            print("Run: python tools/get_dlls.py")
        return 1 if found else 0
    with concurrent.futures.ThreadPoolExecutor() as pool:
        tasks = {name: pool.submit(get_package, name, package) for name, package in packages().items()}
        tasks["neonize"] = pool.submit(get_neonize, options.build)
    failed = False
    for name, task in tasks.items():
        try:
            task.result()
        except Problem as problem:
            failed = True
            print(f"FAILED    {name}: {problem}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
