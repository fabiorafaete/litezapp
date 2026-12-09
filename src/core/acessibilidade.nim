## Voz. Usa o NVDA Controller Client quando o NVDA está aberto; senão, usa o SAPI.
## Deve ser usada SOMENTE pela thread principal (objeto COM).
## Coloque nvdaControllerClient64.dll (ou ...32.dll, conforme o .exe) ao lado do programa.
import winim/com
import std/[strutils, os, dynlib, times]

type
  FnNvdaTexto = proc(texto: pointer): uint32 {.stdcall.}
  FnNvdaSimples = proc(): uint32 {.stdcall.}

const dllNvda = when defined(cpu64): "nvdaControllerClient64.dll"
                else: "nvdaControllerClient32.dll"

var
  vozSapi: com
  vozInicializada = false
  nvdaLib: LibHandle
  nvdaTentouCarregar = false
  nvdaFalar: FnNvdaTexto
  nvdaCancelar, nvdaTeste: FnNvdaSimples
  nvdaUltimoTeste = 0.0
  nvdaUltimoOk = false

proc carregarNvda() =
  ## Carrega a DLL uma única vez. Sem a DLL o app continua falando pelo SAPI.
  if nvdaTentouCarregar: return
  nvdaTentouCarregar = true
  let appDir = getAppDir()
  for caminho in [appDir / "bin" / dllNvda, appDir / dllNvda, parentDir(appDir) / "bin" / dllNvda, dllNvda]:
    nvdaLib = loadLib(caminho)
    if nvdaLib != nil: break
  if nvdaLib == nil: return
  nvdaFalar = cast[FnNvdaTexto](symAddr(nvdaLib, "nvdaController_speakText"))
  nvdaCancelar = cast[FnNvdaSimples](symAddr(nvdaLib, "nvdaController_cancelSpeech"))
  nvdaTeste = cast[FnNvdaSimples](symAddr(nvdaLib, "nvdaController_testIfRunning"))
  if nvdaFalar == nil or nvdaTeste == nil:
    nvdaFalar = nil
    nvdaTeste = nil

proc nvdaAtivo*(): bool =
  ## true se o NVDA está rodando (consulta no máximo a cada 2 s, para ser leve).
  carregarNvda()
  if nvdaTeste == nil: return false
  let agora = epochTime()
  if agora - nvdaUltimoTeste > 2.0:
    nvdaUltimoTeste = agora
    nvdaUltimoOk = nvdaTeste() == 0
  nvdaUltimoOk

proc inicializarVoz*() =
  carregarNvda()
  if not vozInicializada:
    try:
      vozSapi = CreateObject("SAPI.SpVoice")
      vozInicializada = true
    except CatchableError:
      discard # PC sem voz: o app continua funcionando, só fica mudo

proc limparParaFala(s: string): string =
  for c in s:
    if c >= ' ' or c == '\n': result.add c
    else: result.add ' '

proc paraWide(s: string): seq[WCHAR] =
  ## UTF-8 -> UTF-16 terminado em zero (sem depender de WideCString).
  result = newSeq[WCHAR](s.len + 1)
  if s.len > 0:
    discard MultiByteToWideChar(CP_UTF8, 0, s.cstring, s.len.int32,
                                cast[LPWSTR](result[0].addr), s.len.int32)

proc falarNvda(texto: string, interromper: bool): bool =
  ## true se o NVDA recebeu o texto (então o SAPI não é usado).
  if not nvdaAtivo(): return false
  let limpo = limparParaFala(texto)
  if limpo.strip().len == 0: return true
  if interromper and nvdaCancelar != nil: discard nvdaCancelar()
  var w = paraWide(limpo)
  nvdaFalar(cast[pointer](w[0].addr)) == 0

proc falar*(texto: string, interromper: bool = true) =
  ## SVSFlagsAsync=1, SVSFPurgeBeforeSpeak=2, SVSFIsNotXML=16
  ## (IsNotXML evita que "<" ou "&" em mensagens quebrem a fala)
  if falarNvda(texto, interromper): return
  if not vozInicializada: inicializarVoz()
  if vozInicializada:
    try:
      let flags = if interromper: 1 or 2 or 16 else: 1 or 16
      discard vozSapi.invoke("Speak", limparParaFala(texto), flags)
    except CatchableError:
      discard

proc pararFala*() =
  if nvdaAtivo() and nvdaCancelar != nil: discard nvdaCancelar()
  if vozInicializada:
    try: discard vozSapi.invoke("Speak", "", 1 or 2 or 16)
    except CatchableError: discard

proc soletrar*(s: string): string =
  ## "AB12-CD34" -> "A, B, 1, 2, traço, C, D, 3, 4" (para ler códigos de pareamento)
  var partes: seq[string]
  for c in s:
    if c == '-': partes.add "traço"
    elif c == ' ': discard
    else: partes.add $c
  partes.join(", ")
