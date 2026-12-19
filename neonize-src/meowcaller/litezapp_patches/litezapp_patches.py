"""Track LiteZapp's changes to the official Neonize, meowcaller and whatsmeow files.

  python litezapp_patches.py check                 official code + .patch == current files?
  python litezapp_patches.py export                rewrite the .patch files in this folder
  python litezapp_patches.py update COMMIT FOLDER  build in FOLDER (new) the meowcaller of COMMIT with our changes

The official code comes from the commits pinned in upstream.json, kept in a cache outside the repository. The history
of this repository is never used as a base: it already contains our changes.
Nothing here commits, pushes or changes the current folders, except `export`, which writes the .patch files.

litezapp_* files are entirely ours and need no patch. See ../README_LITEZAPP_DLL.md.
"""
import io
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
MEOWCALLER = HERE.parent
NEONIZE = MEOWCALLER.parent
GONEONIZE = NEONIZE / "goneonize"
WHATSMEOW = NEONIZE / "whatsmeow-lz"
UPSTREAM = json.loads((HERE / "upstream.json").read_text(encoding="utf-8"))
OURS = {"go.mod", "go.sum"}  # LiteZapp keeps its own: copied, never merged


def run(*cmd, cwd=None, codes=(0,), stdin=None):
    result = subprocess.run([str(c) for c in cmd], cwd=cwd, input=stdin, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if result.returncode not in codes:
        sys.exit(f"ERROR in {' '.join(map(str, cmd))}\n{result.stderr.decode(errors='replace')}")
    return result


def git(*args, cwd, **kw):
    return run("git", "-c", "core.autocrlf=false", "-c", "core.safecrlf=false", *args, cwd=cwd, **kw).stdout


def cache_dir():
    base = os.environ.get("LITEZAPP_UPSTREAM_CACHE")
    path = pathlib.Path(base) if base else pathlib.Path(tempfile.gettempdir()) / "litezapp-upstream"
    path.mkdir(parents=True, exist_ok=True)
    return path


def official_repo(name, commit):
    """Bare clone of the official repository, guaranteed to contain `commit`."""
    url = UPSTREAM[name]["url"]
    repo = cache_dir() / f"{name}.git"
    if not repo.is_dir():
        run("git", "clone", "--quiet", "--bare", url, repo)
    known = run("git", "cat-file", "-e", f"{commit}^{{commit}}", cwd=repo, codes=range(0, 256)).returncode == 0
    if not known:
        git("fetch", "--quiet", url, "+refs/heads/*:refs/heads/*", "--tags", cwd=repo)
    return repo


def extract(name, commit, target, *paths):
    repo = official_repo(name, commit)
    with tarfile.open(fileobj=io.BytesIO(git("archive", commit, *paths, cwd=repo))) as archive:
        archive.extractall(target, filter="data")


def replace_imports(root):
    """The official meowcaller uses hypermeow; goneonize uses whatsmeow."""
    for path in root.rglob("*.go"):
        before = path.read_bytes()
        after = before.replace(b"github.com/polymorfa/hypermeow", b"go.mau.fi/whatsmeow")
        if after != before:
            path.write_bytes(after)


def lf(path):
    return path.read_bytes().replace(b"\r\n", b"\n")


def extract_whatsmeow(target):
    go_mod = (GONEONIZE / "go.mod").read_text(encoding="utf-8")
    version = re.search(r"go\.mau\.fi/whatsmeow (v\S+)", go_mod).group(1)
    with tempfile.TemporaryDirectory() as outside:  # outside any module, so go.mod is never touched
        info = json.loads(run("go", "mod", "download", "-json", f"go.mau.fi/whatsmeow@{version}", cwd=outside).stdout)
    source = pathlib.Path(info["Dir"])
    for path in source.rglob("*"):
        if path.is_file():
            copy = target / path.relative_to(source)
            copy.parent.mkdir(parents=True, exist_ok=True)
            copy.write_bytes(path.read_bytes())


def libraries(tmp):
    """(patch name, current folder, official base) of each library."""
    meow, neonize, whatsmeow = (tmp / n for n in ("meow", "neonize", "whatsmeow"))
    for path in (meow, neonize, whatsmeow):
        path.mkdir()
    extract("meowcaller", UPSTREAM["meowcaller"]["commit"], meow)
    replace_imports(meow)
    extract("neonize", UPSTREAM["neonize"]["commit"], neonize, "goneonize")
    extract_whatsmeow(whatsmeow)
    return [("meowcaller", MEOWCALLER, meow), ("goneonize", GONEONIZE, neonize / "goneonize"),
            ("whatsmeow", WHATSMEOW, whatsmeow)]


def changed(current, base):
    """Official files that differ; an official file missing here is an error."""
    out = []
    for path in sorted(base.rglob("*")):
        if path.is_dir():
            continue
        rel = path.relative_to(base)
        if not (current / rel).is_file():
            sys.exit(f"official file missing: {current / rel}")
        if lf(current / rel) != lf(path):
            out.append(rel)
    return out


def make_patch(tmp, name, current, base):
    a, b = tmp / f"{name}-d" / "a", tmp / f"{name}-d" / "b"
    for rel in changed(current, base):
        for root, source in ((a, base), (b, current)):
            target = root / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(lf(source / rel))
    if not a.exists():
        return b""
    return git("diff", "--no-index", "--no-prefix", "--no-color", "a", "b", cwd=a.parent, codes=(0, 1))


def export(tmp):
    patches = {name: make_patch(tmp, name, current, base) for name, current, base in libraries(tmp)}
    empty = [name for name, patch in patches.items() if not patch and (HERE / f"{name}.patch").stat().st_size]
    if empty:  # every library has changes today: an empty result means a wrong base
        sys.exit(f"ERROR: the new patch of {', '.join(empty)} is empty. Nothing was written.")
    for name, patch in patches.items():
        (HERE / f"{name}.patch").write_bytes(patch)
        print(f"{name}.patch: {patch.count(b'diff --git ')} files")


def check(tmp):
    ok = True
    for name, current, base in libraries(tmp):
        git("init", "-q", cwd=base)
        patch = (HERE / f"{name}.patch").read_bytes()
        for path in base.rglob("*"):  # always compare and apply with LF line endings
            if path.is_file() and ".git" not in path.relative_to(base).parts and b"\0" not in path.read_bytes()[:8000]:
                path.write_bytes(lf(path))
        if patch:
            git("apply", "--whitespace=nowarn", "-p1", "-", cwd=base, stdin=patch)
        shutil.rmtree(base / ".git", onexc=lambda fn, p, _: (pathlib.Path(p).chmod(0o700), fn(p)))
        rest = changed(current, base)
        ok &= not rest
        print(f"{name}: " + ("OK" if not rest else "DIFFERENT, run 'export': " + ", ".join(map(str, rest))))
    sys.exit(0 if ok else 1)


def our_files(base):
    """Tracked and new files of the current meowcaller that do not exist in the official base."""
    listed = git("ls-files", "-co", "--exclude-standard", "-z", cwd=MEOWCALLER).decode().split("\0")
    return [rel for rel in listed if rel and (MEOWCALLER / rel).is_file() and not (base / rel).exists()]


def update(tmp, commit, folder):
    new = pathlib.Path(folder).resolve()
    if new.exists():
        sys.exit(f"{new} already exists; choose a new folder")
    old = tmp / "old"
    old.mkdir()
    extract("meowcaller", UPSTREAM["meowcaller"]["commit"], old)
    replace_imports(old)
    new.mkdir(parents=True)
    extract("meowcaller", commit, new)
    replace_imports(new)
    conflicts = []
    for rel in changed(MEOWCALLER, old):
        target = new / rel
        if rel.name in OURS:
            shutil.copyfile(MEOWCALLER / rel, target)
            continue
        if not target.is_file():
            conflicts.append(f"{rel} (no longer exists in the official code)")
            continue
        mine, base = tmp / "mine", tmp / "base"
        mine.write_bytes(lf(MEOWCALLER / rel))
        base.write_bytes(lf(old / rel))
        target.write_bytes(lf(target))
        merged = run("git", "merge-file", "-p", "-L", "litezapp", "-L", "base", "-L", "new official", mine, base, target,
                     codes=range(0, 128))
        target.write_bytes(merged.stdout)
        if merged.returncode:
            conflicts.append(f"{rel} ({merged.returncode} conflicts)")
    for rel in our_files(old):
        if (new / rel).exists():
            conflicts.append(f"{rel} (the official code now has a file with this name)")
            continue
        (new / rel).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(MEOWCALLER / rel, new / rel)
    print(f"built in {new}")
    print("CONFLICTS, search for <<<<<<< :\n  " + "\n  ".join(conflicts) if conflicts else "no conflicts")


if __name__ == "__main__":
    action, args = (sys.argv[1] if len(sys.argv) > 1 else ""), sys.argv[2:]
    actions = {"export": (export, 0), "check": (check, 0), "update": (update, 2)}
    if action not in actions or len(args) != actions[action][1]:
        sys.exit(__doc__)
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as t:
        actions[action][0](pathlib.Path(t), *args)
