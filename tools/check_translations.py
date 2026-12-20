"""Find Portuguese text that may reach the user without passing through t().

    python tools/check_translations.py          list the suspicious literals (exit code 1 if there are any)
    python tools/check_translations.py --count  only the total per file

A literal is accepted when it is inside t(...), inside a log call, or on a line marked with `# i18n-ok: reason`
(text that is stored, compared or sent by protocol, and translated somewhere else).

Translated text with a name of the code in the middle ("the newGroup") is also listed: a rename changed it by mistake.
"""
import collections
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
FOLDERS = ["src/core", "src/ui", "src/updater"]
FILES = ["src/main.nim"]
SKIPPED_FILES = {"emojis.nim"}

# Calls whose text never reaches the user.
LOG_CALLS = {"escreverLog", "logInfo", "registrarEvento", "registrarExcecao", "logCh", "logMidia", "emit", "quit", "newException",
             "raiseAssert", "doAssert", "logarFalhaLigacao"}
TRANSLATED = {"t", "i18n.t"}

# Words that are common in Portuguese and not in English, Spanish, code or protocol names.
WORDS = re.compile(
    r"\b(não|nao|você|voce|mensagem|mensagens|conversa|conversas|arquivo|arquivos|falha|erro ao|foi possível|"
    r"ligação|ligações|chamada|grupo|grupos|enviar|enviando|baixando|salvar|apagar|apagada|abrir|fechar|contato|"
    r"contatos|figurinha|localização|enquete|imagem|vídeo|áudio|voz|minuto|minutos|hora|horas|último|visto|dias|"
    r"ontem|hoje|amanhã|sem conexão|aguarde|carregando|pelo|pela|desconhecido|usuário|senha|chave)\b",
    re.IGNORECASE)
ACCENTS = re.compile(r"[ãõçâêô]|ção|ções", re.IGNORECASE)
CODE_NAME = re.compile(r"(?<![\\\w])(?!liteZapp)[a-z]+[A-Z][a-z]\w*\b")   # not "\\nText" nor the name of the data folder
# SQL fragments (statements or column lists) are never interface text.
SQL_KEYWORDS = re.compile(r"\b(SELECT|INSERT|UPDATE|DELETE|FROM|WHERE|PRAGMA|ALTER|VALUES|CREATE|excluded)\b")
COLUMN_LIST = re.compile(r"[\w\s(),.=*'?:%<>]*")


def is_sql(text):
    return bool(SQL_KEYWORDS.search(text)) or (text.count(",") >= 2 and COLUMN_LIST.fullmatch(text) is not None)


def literals(source):
    """Yield (position, text, enclosing calls) for each string literal."""
    stack, i, n = [], 0, len(source)
    while i < n:
        c = source[i]
        if source.startswith("#[", i):
            end = source.find("]#", i)
            i = n if end < 0 else end + 2
        elif c == "#":
            end = source.find("\n", i)
            i = n if end < 0 else end
        elif source.startswith('"""', i):
            end = source.find('"""', i + 3)
            i = n if end < 0 else end + 3  # SQL, scripts and C code: never interface text here
        elif c == '"':
            j = i + 1
            raw = i > 0 and (source[i - 1].isalnum() or source[i - 1] == "_")
            while j < n and source[j] != '"' and source[j] != "\n":
                j += 2 if source[j] == "\\" and not raw else 1
            yield i, source[i + 1:j], list(stack)
            i = j + 1
        elif c == "'" and re.match(r"'(\\.[^']*|[^\\'])'", source[i:i + 12]):
            i += re.match(r"'(\\.[^']*|[^\\'])'", source[i:i + 12]).end()
        elif c in "([{":
            name = re.search(r"([A-Za-z_][\w.]*)$", source[max(0, i - 60):i])
            stack.append(name.group(1) if name and c == "(" else "")
            i += 1
        elif c in ")]}":
            if stack:
                stack.pop()
            i += 1
        else:
            i += 1


def log_statement(line, column):
    before = line[:column]
    return any(re.search(rf"\b{name}\b[ (]", before) for name in LOG_CALLS)


def findings(path):
    source = path.read_text(encoding="utf-8")
    lines = source.split("\n")
    starts = [0]
    for line in lines:
        starts.append(starts[-1] + len(line) + 1)
    number = 0
    for position, text, calls in literals(source):
        while starts[number + 1] <= position:
            number += 1
        if TRANSLATED & set(calls) and " " in text and CODE_NAME.search(text) and "i18n-ok" not in lines[number]:
            yield number + 1, "name of the code inside the text: " + CODE_NAME.search(text).group()
            continue
        if not (WORDS.search(text) or ACCENTS.search(text)) or is_sql(text):
            continue
        if TRANSLATED & set(calls) or any(c.split(".")[-1] in LOG_CALLS for c in calls):
            continue
        line = lines[number]
        if "i18n-ok" in line or log_statement(line, position - starts[number]):
            continue
        yield number + 1, text


def main():
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    paths = [ROOT / f for f in FILES]
    for folder in FOLDERS:
        paths += [p for p in sorted((ROOT / folder).rglob("*")) if p.suffix in (".nim", ".inc")]
    totals = collections.Counter()
    for path in paths:
        if path.name in SKIPPED_FILES:
            continue
        for number, text in findings(path):
            name = path.relative_to(ROOT).as_posix()
            totals[name] += 1
            if "--count" not in sys.argv:
                print(f"{name}:{number}: {text}")
    if "--count" in sys.argv:
        for name, count in totals.most_common():
            print(f"{count:4} {name}")
    print(f"{sum(totals.values())} untranslated literals")
    return 1 if totals else 0


if __name__ == "__main__":
    sys.exit(main())
