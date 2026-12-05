# config.nims — fica na RAIZ do projeto, ao lado do main.nim.
# O Nim carrega este arquivo sozinho ao compilar: nim c main.nim
import std/os

# 1) Onde o compilador procura os módulos .nim (import ...)
for pasta in ["ui", "core", "updater", "utils", "atualizadorapp"]:
  switch("path", thisDir() / pasta)

# Habilita TLS/OpenSSL em todas as compilações (atualizações e download de modelos HTTPS)
switch("define", "ssl")

# 2) Cabeçalhos em C (miniaudio.h, opus.h, config.h) usados por audio.nim e opusdec.nim.
#    Os caminhos entre aspas aguentam pasta de projeto com espaço no nome.
let utils = thisDir() / "utils"
for sub in ["", "opus", "opus/include", "opus/celt", "opus/silk", "opus/src"]:
  let dir = if sub == "": utils else: utils / sub
  switch("passC", "-I\"" & dir & "\"")

# 3) Biblioteca estática libopus.a (fica em utils/)
switch("passL", "-L\"" & utils & "\"")

# 4) Subsistema gráfico (sem console; permite rodar em segundo plano na bandeja) e otimizações de release
switch("app", "gui")
when defined(release):
  switch("define", "lto")
  switch("passC", "-ffunction-sections -fdata-sections")
  switch("passL", "-Wl,--gc-sections -s -flto=auto")

# Opcional: gerar o .exe numa pasta separada. As DLLs (sqlcipher.dll,
# nvdaControllerClient64.dll etc.) precisam ficar ao lado do .exe.
# switch("outdir", "bin")
