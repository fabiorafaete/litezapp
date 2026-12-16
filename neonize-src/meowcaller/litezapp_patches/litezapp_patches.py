"""Mudancas do LiteZapp nos arquivos oficiais. Nao faz commit, push nem altera a pasta atual.

  python litezapp_patches.py exportar                 regrava os .patch desta pasta
  python litezapp_patches.py conferir                 oficial + .patch == arquivos atuais?
  python litezapp_patches.py atualizar COMMIT PASTA   monta em PASTA (nova) o meowcaller de COMMIT com as nossas mudancas

Os arquivos litezapp_* sao so nossos: nao precisam de patch. Explicacao em ../README_LITEZAPP_DLL.md.
"""
import io
import pathlib
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile

AQUI = pathlib.Path(__file__).resolve().parent
MEOW = AQUI.parent
NEONIZE = MEOW.parent
WHATSMEOW = NEONIZE / "whatsmeow-lz"
PROPRIOS = {"go.mod", "go.sum"}  # do LiteZapp: copiados, nunca mesclados


def rodar(*cmd, cwd=None, codigos=(0,), entrada=None):
    r = subprocess.run([str(c) for c in cmd], cwd=cwd, input=entrada, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if r.returncode not in codigos:
        sys.exit(f"ERRO em {' '.join(map(str, cmd))}\n{r.stderr.decode(errors='replace')}")
    return r


def git(*args, cwd, **kw):
    return rodar("git", "-c", "core.autocrlf=false", "-c", "core.safecrlf=false", *args, cwd=cwd, **kw).stdout


def extrair(repo, commit, destino, *caminhos):
    with tarfile.open(fileobj=io.BytesIO(git("archive", commit, *caminhos, cwd=repo))) as t:
        t.extractall(destino, filter="data")


def trocar_imports(raiz):
    """O meowcaller oficial usa o hypermeow; o goneonize usa o whatsmeow."""
    for f in raiz.rglob("*.go"):
        b = f.read_bytes()
        n = b.replace(b"github.com/polymorfa/hypermeow", b"go.mau.fi/whatsmeow")
        if n != b:
            f.write_bytes(n)


def texto(p):
    return p.read_bytes().replace(b"\r\n", b"\n")


def base_whatsmeow(destino):
    versao = re.search(r"go\.mau\.fi/whatsmeow (v\S+)", (NEONIZE / "goneonize/go.mod").read_text(encoding="utf8")).group(1)
    cache = rodar("go", "env", "GOMODCACHE").stdout.decode().strip()
    origem = pathlib.Path(cache) / "go.mau.fi" / f"whatsmeow@{versao}"
    if not origem.is_dir():
        sys.exit(f"whatsmeow {versao} nao esta no cache do Go ({origem})")
    for f in origem.rglob("*"):
        if f.is_file():
            d = destino / f.relative_to(origem)
            d.parent.mkdir(parents=True, exist_ok=True)
            d.write_bytes(f.read_bytes())


def partes(tmp):
    """(nome do patch, pasta atual, base oficial) de cada biblioteca."""
    m, n, w = (tmp / x for x in ("meow", "neonize", "whatsmeow"))
    for p in (m, n, w):
        p.mkdir()
    extrair(MEOW, "HEAD", m)
    trocar_imports(m)
    extrair(NEONIZE, "HEAD", n, "goneonize")
    base_whatsmeow(w)
    return [("meowcaller", MEOW, m), ("goneonize", NEONIZE / "goneonize", n / "goneonize"), ("whatsmeow", WHATSMEOW, w)]


def diferentes(atual, base):
    """Arquivos oficiais que mudaram; um oficial apagado aqui e erro."""
    out = []
    for f in sorted(base.rglob("*")):
        rel = f.relative_to(base)
        if f.is_dir():
            continue
        if not (atual / rel).is_file():
            sys.exit(f"arquivo oficial ausente: {atual / rel}")
        if texto(atual / rel) != texto(f):
            out.append(rel)
    return out


def gerar(tmp, nome, atual, base):
    a, b = tmp / f"{nome}-d" / "a", tmp / f"{nome}-d" / "b"
    for rel in diferentes(atual, base):
        for raiz, origem in ((a, base), (b, atual)):
            d = raiz / rel
            d.parent.mkdir(parents=True, exist_ok=True)
            d.write_bytes(texto(origem / rel))
    if not a.exists():
        return b""
    return git("diff", "--no-index", "--no-prefix", "--no-color", "a", "b", cwd=a.parent, codigos=(0, 1))


def exportar(tmp):
    for nome, atual, base in partes(tmp):
        patch = gerar(tmp, nome, atual, base)
        (AQUI / f"{nome}.patch").write_bytes(patch)
        print(f"{nome}.patch: {patch.count(b'diff --git ')} arquivos")


def conferir(tmp):
    ok = True
    for nome, atual, base in partes(tmp):
        git("init", "-q", cwd=base)
        patch = (AQUI / f"{nome}.patch").read_bytes()
        for f in base.rglob("*"):  # compara e aplica sempre com fim de linha LF
            if f.is_file() and ".git" not in f.parts and b"\0" not in f.read_bytes()[:8000]:
                f.write_bytes(texto(f))
        if patch:
            git("apply", "--whitespace=nowarn", "-p1", "-", cwd=base, entrada=patch)
        shutil.rmtree(base / ".git", onexc=lambda fn, p, _: (pathlib.Path(p).chmod(0o700), fn(p)))
        resto = diferentes(atual, base)
        ok &= not resto
        print(f"{nome}: " + ("OK" if not resto else "DIFERENTE, rode 'exportar': " + ", ".join(map(str, resto))))
    sys.exit(0 if ok else 1)


def atualizar(tmp, commit, pasta):
    novo = pathlib.Path(pasta).resolve()
    if novo.exists():
        sys.exit(f"{novo} ja existe; escolha uma pasta nova")
    velho = tmp / "velho"
    velho.mkdir()
    extrair(MEOW, "HEAD", velho)
    trocar_imports(velho)
    novo.mkdir(parents=True)
    extrair(MEOW, commit, novo)
    trocar_imports(novo)
    conflitos = []
    for rel in diferentes(MEOW, velho):
        destino = novo / rel
        if rel.name in PROPRIOS:
            shutil.copyfile(MEOW / rel, destino)
            continue
        if not destino.is_file():
            conflitos.append(f"{rel} (nao existe mais no oficial)")
            continue
        nosso, antigo = tmp / "nosso", tmp / "antigo"
        nosso.write_bytes(texto(MEOW / rel))
        antigo.write_bytes(texto(velho / rel))
        destino.write_bytes(texto(destino))
        r = rodar("git", "merge-file", "-p", "-L", "litezapp", "-L", "base", "-L", "oficial novo", nosso, antigo, destino,
                  codigos=range(0, 128))
        destino.write_bytes(r.stdout)
        if r.returncode:
            conflitos.append(f"{rel} ({r.returncode} trechos)")
    nossos = git("ls-files", "-o", "--exclude-standard", "-z", cwd=MEOW).decode().split("\0")
    for rel in filter(None, nossos):
        if (novo / rel).exists():
            conflitos.append(f"{rel} (o oficial passou a ter um arquivo com este nome)")
            continue
        (novo / rel).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(MEOW / rel, novo / rel)
    print(f"montado em {novo}")
    print("CONFLITOS, procure por <<<<<<< :\n  " + "\n  ".join(conflitos) if conflitos else "sem conflitos")


if __name__ == "__main__":
    acao, args = (sys.argv[1] if len(sys.argv) > 1 else ""), sys.argv[2:]
    acoes = {"exportar": (exportar, 0), "conferir": (conferir, 0), "atualizar": (atualizar, 2)}
    if acao not in acoes or len(args) != acoes[acao][1]:
        sys.exit(__doc__)
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as t:
        acoes[acao][0](pathlib.Path(t), *args)
