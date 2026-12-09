# config.nims — fica na raiz de liteZapp/.
# Compilar a partir de liteZapp/: nim c src/main.nim
import std/os

# 1) Onde o compilador procura os módulos .nim (import ...)
for pasta in ["src/ui", "src/core", "src/updater", "src/updater/atualizadorapp", "src/utils"]:
  switch("path", thisDir() / pasta)

# Habilita TLS/OpenSSL em todas as compilações (atualizações e download de modelos HTTPS)
switch("define", "ssl")

# 2) Cabeçalhos em C (miniaudio.h, opus.h, config.h) usados por audio.nim e opusdec.nim.
let utils = thisDir() / "src" / "utils"
for sub in ["", "opus", "opus/include", "opus/celt", "opus/silk", "opus/src"]:
  let dir = if sub == "": utils else: utils / sub
  switch("passC", "-I\"" & dir & "\"")

# 3) Biblioteca estática libopus.a (fica em src/utils/)
switch("passL", "-L\"" & utils & "\"")

# 4) Subsistema gráfico (sem console; permite rodar em segundo plano na bandeja) e saída na raiz de liteZapp/
switch("app", "gui")
switch("outdir", thisDir())

# 5) Release: executável pequeno e estável. `nim c -d:release src/main.nim` já aplica tudo isto.
when defined(release):
  switch("mm", "orc")                  # memória determinística, sem pausas de coletor (áudio e ligação fluem)
  switch("opt", "size")                # -Os: menor executável; o trabalho pesado fica nas DLLs (Go, whisper)
  switch("stackTrace", "off")
  switch("lineTrace", "off")
  switch("excessiveStackTrace", "off")
  switch("define", "strip")
  # LTO de verdade: precisa estar na compilação E no link (antes só estava no link e não fazia nada).
  # Seções separadas + --gc-sections tiram do binário as funções do C/Nim que ninguém usa.
  switch("passC", "-flto=4 -ffunction-sections -fdata-sections -fno-ident")
  switch("passL", "-flto=4 -Wl,--gc-sections -Wl,-O1 -s")
