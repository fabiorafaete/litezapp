# config.nims — fica na RAIZ do projeto, ao lado do main.nim.
# O Nim carrega este arquivo sozinho ao compilar: nim c main.nim
import std/os

# 1) Onde o compilador procura os módulos .nim (import ...)
for pasta in ["ui", "core", "updater", "utils", "atualizadorapp"]:
  switch("path", thisDir() / pasta)

# 2) Cabeçalhos em C (miniaudio.h, opus.h, config.h) usados por audio.nim e opusdec.nim.
#    Os caminhos entre aspas aguentam pasta de projeto com espaço no nome.
let utils = thisDir() / "utils"
for sub in ["", "opus", "opus/include", "opus/celt", "opus/silk", "opus/src"]:
  let dir = if sub == "": utils else: utils / sub
  switch("passC", "-I\"" & dir & "\"")

# 3) Biblioteca estática libopus.a (fica em utils/)
switch("passL", "-L\"" & utils & "\"")

# Opcional: gerar o .exe numa pasta separada. As DLLs (sqlcipher.dll,
# nvdaControllerClient64.dll etc.) precisam ficar ao lado do .exe.
# switch("outdir", "bin")
