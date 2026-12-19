## Voz. Só os leitores de tela falam: NVDA (controller client) ou JAWS (jfwapi).
## Sem leitor, o app fica mudo — não usa a voz do Windows (SAPI).
## Deve ser usada SOMENTE pela thread principal.
## Coloque nvdaControllerClient64.dll (ou ...32.dll, conforme o .exe) ao lado do programa.
import winim/com
import winutil, i18n
import std/[strutils, os, dynlib, times]

type
  FnNvdaTexto = proc(texto: pointer): uint32 {.stdcall.}
  FnNvdaSimples = proc(): uint32 {.stdcall.}
  FnJawsFalar = proc(texto: pointer, interromper: WINBOOL): WINBOOL {.stdcall.}
  FnJawsParar = proc() {.stdcall.}

const dllNvda = when defined(cpu64): "nvdaControllerClient64.dll"
                else: "nvdaControllerClient32.dll"

var
  nvdaLib, jawsLib: LibHandle
  nvdaTentouCarregar = false
  jawsTentouCarregar = false
  nvdaFalar: FnNvdaTexto
  nvdaCancelar, nvdaTeste: FnNvdaSimples
  jawsFalar: FnJawsFalar
  jawsParar: FnJawsParar
  nvdaUltimoTeste = 0.0
  nvdaUltimoOk = false
  jawsApi: com
  jawsApiPronto = false

proc carregarNvda() =
  ## Carrega a DLL uma única vez. Sem ela, e sem o JAWS, o app não fala.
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

proc carregarJaws() =
  ## jfwapi.dll fica na pasta do JAWS. Sem ela, tenta o objeto COM FreedomSci.JawsApi.
  if jawsTentouCarregar: return
  jawsTentouCarregar = true
  var caminhos: seq[string]
  for raiz in [getEnv("ProgramFiles"), getEnv("ProgramFiles(x86)")]:
    if raiz.len == 0: continue
    let base = raiz / "Freedom Scientific" / "JAWS"
    if not dirExists(base): continue
    for item in walkDir(base):
      if item.kind == pcDir: caminhos.add item.path / "jfwapi.dll"
  caminhos.add "jfwapi.dll"
  for caminho in caminhos:
    jawsLib = loadLib(caminho)
    if jawsLib != nil: break
  if jawsLib != nil:
    jawsFalar = cast[FnJawsFalar](symAddr(jawsLib, "JFWSayStringW"))
    if jawsFalar == nil: jawsFalar = cast[FnJawsFalar](symAddr(jawsLib, "JFWSayString"))
    jawsParar = cast[FnJawsParar](symAddr(jawsLib, "JFWStopSpeech"))
  if jawsFalar != nil: return
  try:
    jawsApi = CreateObject("FreedomSci.JawsApi")
    jawsApiPronto = true
  except CatchableError:
    jawsApiPronto = false

proc inicializarVoz*() =
  ## Prepara NVDA e JAWS. Não cria voz do Windows.
  carregarNvda()
  carregarJaws()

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
  ## true se o NVDA recebeu o texto.
  if not nvdaAtivo(): return false
  let limpo = limparParaFala(texto)
  if limpo.strip().len == 0: return true
  if interromper and nvdaCancelar != nil: discard nvdaCancelar()
  var w = paraWide(limpo)
  nvdaFalar(cast[pointer](w[0].addr)) == 0

proc falarJaws(texto: string, interromper: bool): bool =
  ## true se o JAWS recebeu o texto. Não usa a voz do Windows.
  if nvdaAtivo() or not leitorDeTelaAtivo(): return false
  carregarJaws()
  let limpo = limparParaFala(texto)
  if limpo.strip().len == 0: return true
  if jawsFalar != nil:
    var w = paraWide(limpo)
    return jawsFalar(w[0].addr, WINBOOL(interromper)) != 0
  if not jawsApiPronto: return false
  try:
    discard jawsApi.invoke("SayString", limpo, interromper)
    return true
  except CatchableError:
    return false

proc falar*(texto: string, interromper: bool = true) =
  ## NVDA ou JAWS. Sem leitor, não fala.
  if falarNvda(texto, interromper): return
  discard falarJaws(texto, interromper)

proc pararFala*() =
  if nvdaAtivo() and nvdaCancelar != nil: discard nvdaCancelar()
  elif jawsParar != nil: jawsParar()
  elif jawsApiPronto:
    try: discard jawsApi.invoke("StopSpeech")
    except CatchableError: discard

proc soletrar*(s: string): string =
  ## "AB12-CD34" -> "A, B, 1, 2, traço, C, D, 3, 4" (para ler códigos de pareamento)
  var partes: seq[string]
  for c in s:
    if c == '-': partes.add t("traço", "dash", "guion")
    elif c == ' ': discard
    else: partes.add $c
  partes.join(", ")
