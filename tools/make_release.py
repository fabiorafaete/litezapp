"""Check the version and gather the files of a release.

    python tools/make_release.py check [tag]     every place has the same version (and the tag, when given)
    python tools/make_release.py pack <folder>   writes the release files in a new folder

The release has the full package for people (LiteZapp-<version>.zip), and the program and each DLL alone, for the
updater: it only downloads the files that changed. SHA256SUMS lists all of them and is signed by release_sign.go.
"""
import hashlib
import pathlib
import re
import shutil
import subprocess
import sys
import zipfile

ROOT = pathlib.Path(__file__).resolve().parent.parent

# Every DLL of the package. A missing one stops the release: the app would open with something broken.
DLLS = ["ggml.dll", "ggml-base.dll", "ggml-cpu-alderlake.dll", "ggml-cpu-cannonlake.dll", "ggml-cpu-cascadelake.dll",
        "ggml-cpu-haswell.dll", "ggml-cpu-icelake.dll", "ggml-cpu-sandybridge.dll", "ggml-cpu-skylakex.dll",
        "ggml-cpu-sse42.dll", "ggml-cpu-x64.dll", "libcrypto-1_1-x64.dll", "libmpv-2.dll", "neonize-windows-amd64.dll",
        "nvdaControllerClient64.dll", "sqlcipher.dll", "WebView2Loader.dll", "whisper.dll"]

TEXTS = {"LICENSE": "LICENSE.txt", "README.md": "README.md", "README.pt-BR.md": "README.pt-BR.md",
         "docs/third-party.md": "licenses/third-party.md",
         "neonize-src/LICENSE": "licenses/neonize.txt",
         "neonize-src/meowcaller/LICENSE": "licenses/meowcaller.txt",
         "neonize-src/whatsmeow-lz/LICENSE": "licenses/whatsmeow.txt"}


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


def app_version() -> str:
    return re.search(r'VERSAO_APP\* = "([^"]+)"', read("src/updater/app_update/app_version.nim")).group(1)


def version_problems(tag: str = "") -> list[str]:
    version = app_version()
    if not re.fullmatch(r"\d+\.\d+\.\d+(-alpha\.\d+)?", version):
        return [f'VERSAO_APP is "{version}": use 1.2.0 or 1.2.0-alpha.1']
    numbers = version.split("-")[0]
    found = {"litezapp.nimble": (re.search(r'version\s*=\s*"([^"]+)"', read("litezapp.nimble")).group(1), numbers)}
    manifest = read("src/utils/app_manifest.rc")
    for name in ("FILEVERSION", "PRODUCTVERSION"):
        value = re.search(rf"^{name} (\S+)", manifest, re.M).group(1)
        found[f"{name} of app_manifest.rc"] = (value, numbers.replace(".", ",") + ",0")
    for name in ("FileVersion", "ProductVersion"):
        value = re.search(rf'VALUE "{name}", "([^"]+)"', manifest).group(1)
        found[f"{name} of app_manifest.rc"] = (value, version)
    if tag:
        found["the tag"] = (tag, "v" + version)
    return [f'{place} has "{value}", expected "{wanted}"' for place, (value, wanted) in found.items() if value != wanted]


def sha256(path: pathlib.Path) -> str:
    with path.open("rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()


def pack(out: pathlib.Path) -> list[str]:
    program = ROOT / "LiteZapp.exe"
    missing = [str(p.relative_to(ROOT)) for p in [program, *(ROOT / "bin" / d for d in DLLS)] if not p.is_file()]
    if missing:
        return ["Missing files: " + ", ".join(missing)]
    if out.exists():
        return [f"{out} already exists"]
    out.mkdir(parents=True)
    version = app_version()
    sums = [f"# LiteZapp {version}"]
    package = out / f"LiteZapp-{version}.zip"
    with zipfile.ZipFile(package, "w", zipfile.ZIP_DEFLATED) as archive:
        for path in ["LiteZapp.exe", *(f"bin/{d}" for d in DLLS)]:
            source = ROOT / path
            shutil.copyfile(source, out / source.name)
            archive.write(source, f"LiteZapp/{path}")
            sums.append(f"{sha256(source)}  {path}")
        for source, target in TEXTS.items():
            archive.write(ROOT / source, f"LiteZapp/{target}")
        # From the commit, not from the folder: sounds/sons.cfg changes when the app runs.
        sounds = subprocess.run(["git", "ls-files", "sounds"], cwd=ROOT, capture_output=True, text=True, check=True)
        for path in sounds.stdout.split("\n"):
            if path:
                data = subprocess.run(["git", "show", f"HEAD:{path}"], cwd=ROOT, capture_output=True, check=True)
                archive.writestr(f"LiteZapp/{path}", data.stdout)
    sums.append(f"{sha256(package)}  {package.name}")
    (out / "SHA256SUMS").write_text("\n".join(sums) + "\n", encoding="utf-8", newline="\n")
    print(f"LiteZapp {version}: {len(sums) - 1} files in {out}")
    return []


def main() -> int:
    args = sys.argv[1:]
    if args[:1] == ["check"] and len(args) <= 2:
        problems = version_problems(args[1] if len(args) == 2 else "")
    elif args[:1] == ["pack"] and len(args) == 2:
        problems = version_problems() or pack(pathlib.Path(args[1]).resolve())
    else:
        print(__doc__)
        return 2
    for problem in problems:
        print(problem)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
