"""Check the version and gather the files of a release.

    python tools/make_release.py check [tag]     every place has the same version (and the tag, when given)
    python tools/make_release.py pack <folder>   writes the release files in a new folder

The release has the package (LiteZapp-<version>.zip), for people and for the updater, and SHA256SUMS, signed by
release_sign.go. It lists the package, the program and each DLL: the updater only replaces the files that changed.
release-notes.md is the text of the release, with the three languages.
"""
import hashlib
import pathlib
import re
import subprocess
import sys
import zipfile

import get_dlls

ROOT = pathlib.Path(__file__).resolve().parent.parent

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


def notes_files() -> dict[str, pathlib.Path]:
    """Language -> file. A test version uses what is not published yet."""
    version = app_version()
    name = "unreleased" if "-" in version else version
    return {language: ROOT / f"docs/changelog/{name}{end}.md" for language, end in
            (("pt", ""), ("en", ".en"), ("es", ".es"))}


def release_text() -> str:
    """Portuguese open and the others closed. The updater finds each language by its marks (github.nim)."""
    text = ""
    for language, path in notes_files().items():
        notes = f"<!-- {language} -->\n{path.read_text(encoding='utf-8').strip()}\n<!-- /{language} -->\n"
        title = {"en": "English", "es": "Español"}.get(language)
        text += f"\n<details>\n<summary>{title}</summary>\n\n{notes}\n</details>\n" if title else notes
    return text


def notes_problems() -> list[str]:
    problems = []
    for path in notes_files().values():
        place = path.relative_to(ROOT).as_posix()
        if not path.is_file():
            problems.append(f"{place} is missing: write the notes of this version")
            continue
        lines = path.read_text(encoding="utf-8").splitlines()
        if not any(line.startswith("- ") for line in lines):
            problems.append(f"{place} has no changes")
        if path.name[0].isdigit() and not re.fullmatch(rf"## \[{re.escape(app_version())}\] - \d{{4}}-\d\d-\d\d", lines[0]):
            problems.append(f'{place} must start with "## [{app_version()}] - year-month-day"')
    return problems


def sha256(path: pathlib.Path) -> str:
    with path.open("rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()


def pack(out: pathlib.Path) -> list[str]:
    program = ROOT / "LiteZapp.exe"
    if not program.is_file():
        return ["LiteZapp.exe is missing: build it first"]
    # A missing or old DLL stops the release: the app would open with something broken.
    wrong = get_dlls.problems()
    if wrong:
        return wrong
    dlls = get_dlls.required_dlls()
    if out.exists():
        return [f"{out} already exists"]
    out.mkdir(parents=True)
    version = app_version()
    sums = [f"# LiteZapp {version}"]
    package = out / f"LiteZapp-{version}.zip"
    with zipfile.ZipFile(package, "w", zipfile.ZIP_DEFLATED) as archive:
        for path in ["LiteZapp.exe", *(f"bin/{d}" for d in dlls)]:
            source = ROOT / path
            archive.write(source, f"LiteZapp/{path}")
            sums.append(f"{sha256(source)}  {path}")
        for source, target in TEXTS.items():
            archive.write(ROOT / source, f"LiteZapp/{target}")
        for path in get_dlls.license_files():
            archive.write(get_dlls.BIN / path, f"LiteZapp/{path}")
        # From the commit, not from the folder: it may have sounds that the person added.
        sounds = subprocess.run(["git", "ls-files", "sounds"], cwd=ROOT, capture_output=True, text=True, check=True)
        for path in sounds.stdout.split("\n"):
            if path:
                data = subprocess.run(["git", "show", f"HEAD:{path}"], cwd=ROOT, capture_output=True, check=True)
                archive.writestr(f"LiteZapp/{path}", data.stdout)
    sums.append(f"{sha256(package)}  {package.name}")
    (out / "release-notes.md").write_text(release_text(), encoding="utf-8", newline="\n")
    (out / "SHA256SUMS").write_text("\n".join(sums) + "\n", encoding="utf-8", newline="\n")
    print(f"LiteZapp {version}: {package.name} and SHA256SUMS in {out}")
    return []


def main() -> int:
    args = sys.argv[1:]
    if args[:1] == ["check"] and len(args) <= 2:
        problems = version_problems(args[1] if len(args) == 2 else "") + notes_problems()
    elif args[:1] == ["pack"] and len(args) == 2:
        problems = version_problems() + notes_problems() or pack(pathlib.Path(args[1]).resolve())
    else:
        print(__doc__)
        return 2
    for problem in problems:
        print(problem)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
