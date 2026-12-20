# config.nims — fica na raiz de liteZapp/.
# Compilar a partir de liteZapp/: nim c src/main.nim
import std/os

# 1) Onde o compilador procura os módulos .nim (import ...)
for pasta in ["src/ui", "src/core", "src/updater", "src/updater/app_update", "src/utils"]:
  switch("path", thisDir() / pasta)

# 2) Cabeçalhos em C (miniaudio.h, opus.h, config.h) usados por audio.nim e opus_decoder.nim.
let utils = thisDir() / "src" / "utils"
for sub in ["", "opus", "opus/include", "opus/celt", "opus/silk", "opus/src"]:
  let dir = if sub == "": utils else: utils / sub
  switch("passC", "-I\"" & dir & "\"")

# 3) Biblioteca estática libopus.a (fica em src/utils/)
switch("passL", "-L\"" & utils & "\"")

# 4) Subsistema gráfico (sem console; permite rodar em segundo plano na bandeja) e saída na raiz de liteZapp/
switch("app", "gui")
switch("outdir", thisDir())
switch("out", "LiteZapp.exe")   # nome do executável = nome do aplicativo

# Um manifesto só. O Winim traz Common Controls 6 e o GCC acrescenta o default-manifest.o
# (caminhos longos). Os dois juntos fazem o ld avisar "multiple non-default manifests".
# -d:noRes tira o .res do Winim; o specs tira o objeto padrão do GCC; o nosso .res fica com os dois.
switch("define", "noRes")
let manifestoRc = utils / "app_manifest.rc"
let manifestoRes = utils / "app_manifest.res"
# tools/run_tests.py compila em paralelo e passa -d:reuseResources: um teste não reescreve o .res do outro.
if not defined(reuseResources) or not fileExists(manifestoRes):
  exec("windres -O coff -o \"" & manifestoRes & "\" \"" & manifestoRc & "\"")
switch("passL", "-specs=\"" & (utils / "no_default_manifest.specs") & "\" \"" & manifestoRes & "\"")

# 5) Release: executável pequeno e estável. `nim c -d:release src/main.nim` já aplica tudo isto.
when defined(release):
  switch("mm", "orc")                  # memória determinística, sem pausas de coletor (áudio e ligação fluem)
  switch("opt", "size")                # -Os: menor executável; o trabalho pesado fica nas DLLs (Go, whisper)
  switch("stackTrace", "off")
  switch("lineTrace", "off")
  switch("excessiveStackTrace", "off")
  switch("define", "strip")
  # Checagens de limite/nil continuam LIGADAS de propósito (estabilidade > poucos KB).
  # Também NÃO usamos -march=native (o exe tem que rodar em qualquer PC x64) nem --panics:on.
  #
  # Núcleos para o LTO: no Windows o -flto=auto cai para modo serial (sem jobserver do make).
  let nucleos = (if getEnv("NUMBER_OF_PROCESSORS") != "": getEnv("NUMBER_OF_PROCESSORS") else: "4")
  # GCC runs the parts of the LTO at the same time through "make". In MinGW it is called mingw32-make, and without
  # this GCC does them one by one.
  if getEnv("MAKE") == "" and findExe("make") == "" and findExe("mingw32-make") != "": putEnv("MAKE", "mingw32-make")
  # LTO de verdade: precisa estar na compilação E no link (antes só estava no link e não fazia nada).
  # -flto=N: usa todos os núcleos no link. -fno-fat-lto-objects: .o só com bytecode LTO (build mais rápido).
  # -fno-semantic-interposition: o GCC pode fazer inline entre funções do próprio exe (seguro em .exe).
  # -fmerge-constants: junta strings/constantes iguais. -fno-ident: tira a string de versão do GCC.
  # Seções separadas + --gc-sections tiram do binário as funções do C/Nim que ninguém usa.
  switch("passC", "-flto=" & nucleos & " -fno-fat-lto-objects -fuse-linker-plugin -fno-semantic-interposition " &
                  "-ffunction-sections -fdata-sections -fmerge-constants -fno-ident -pipe")
  # --as-needed: não importa DLLs que não são usadas. --no-insert-timestamp: build reproduzível.
  # --dynamicbase/--nxcompat/--high-entropy-va: ASLR e DEP (segurança, sem custo).
  switch("passL", "-flto=" & nucleos & " -fuse-linker-plugin -Wl,--gc-sections -Wl,-O1 -Wl,--as-needed " &
                  "-Wl,--no-insert-timestamp -Wl,--dynamicbase,--nxcompat,--high-entropy-va -s")
