## Player do vídeo de link dentro da conversa (WebView2, o Edge do Windows), numa instância única e isolada.
##
## Só a parte do Windows: as regras (endereços, filtros de rede, flags, scripts) ficam em core/regras_player.nim e
## a conversa (botão, atalhos, rótulos) em chatview_videoweb.inc.
##   - Nada é criado antes de iniciarVideoWeb; pararVideoWeb destrói tudo e o processo do Edge acaba.
##   - Nada de vídeo em disco: perfil InPrivate (cache só na memória), numa pasta própria apagada ao fechar;
##     downloads são cancelados.
##   - O player não recebe foco nem teclas: o painel fica desabilitado e o teclado continua na conversa.
##
## O WebView2 exige uma thread COM em STA, e a da interface é MTA por causa do áudio (miniaudio). Por isso cada vídeo
## tem a sua thread, que nasce com ele, é dona de todos os objetos do WebView2 e termina com ele. A interface só
## troca recados: manda comandos (fila + PostThreadMessage) e lê o estado publicado, sob a mesma trava. Nada aqui
## faz a interface esperar. A conversa é avisada por WM_VIDEO_WEB.

import std/[os, strutils, dynlib, locks]
import winim/lean
import regras_player, i18n
from dados import dirDados
from registro import registrarExcecao

const
  WM_VIDEO_WEB* = (WM_APP + 44).UINT   ## o estado do vídeo mudou (ou chegou o título pela página)
  NOME_DLL = "WebView2Loader.dll"
  ORIGEM_CASCA = "http://localhost/litezapp-player"   ## respondida aqui dentro (aoPedidoDeRecurso): nunca vai à rede
  ESPERA_LEVE_MS = 15_000
  ESPERA_MIDIA_LEVE_MS = 12_000
  ESPERA_EMBED_MS = 20_000
  ESPERA_FINAL_MS = 25_000
  ESPERA_POS_ERRO_MS = 2_000
  ESPERA_FIM_MS = 2_500     ## "terminou" só vale se continuar assim: no fim de um anúncio o vídeo segue
  ESPERA_PROCESSO_MS = 5_000
  ESPERA_MUDANCA_MS = 1_500 ## pausa que ninguém pediu só troca o rótulo se durar: o leitor de tela lê cada troca
  CARENCIA_COMANDO_MS = 700 ## depois de Pausar/Reproduzir, um aviso antigo da página não desfaz o rótulo
  RAM_BAIXA_MB = 6 * 1024
  WM_ACORDAR = (WM_APP + 1).UINT       ## só na thread do player: há comando ou pedido de parar

type
  EstadoVideoWeb* = enum
    vwParado, vwCarregando, vwTocando, vwPausado, vwTerminou, vwFalhou

  Hr = HRESULT
  Token = object
    value: int64
  StrOut = proc(s: pointer, v: ptr LPWSTR): Hr {.stdcall.}
  StrIn = proc(s: pointer, v: LPCWSTR): Hr {.stdcall.}
  BoolOut = proc(s: pointer, v: ptr BOOL): Hr {.stdcall.}
  BoolIn = proc(s: pointer, v: BOOL): Hr {.stdcall.}
  IntOut = proc(s: pointer, v: ptr int32): Hr {.stdcall.}
  IntIn = proc(s: pointer, v: int32): Hr {.stdcall.}
  IdOut = proc(s: pointer, v: ptr uint64): Hr {.stdcall.}
  PtrOut = proc(s: pointer, v: ptr pointer): Hr {.stdcall.}
  PtrIn = proc(s: pointer, v: pointer): Hr {.stdcall.}
  Simples = proc(s: pointer): Hr {.stdcall.}
  AddEvt = proc(s: pointer, h: pointer, t: ptr Token): Hr {.stdcall.}
  Script = proc(s: pointer, js: LPCWSTR, h: pointer): Hr {.stdcall.}
  QiProc = proc(s: pointer, r: ptr GUID, p: ptr pointer): Hr {.stdcall.}
  UnkProc = proc(s: pointer): ULONG {.stdcall.}

  Com[V] = object
    vt: ptr V

  # Tabelas do WebView2.h (Microsoft.Web.WebView2 1.0.4402): só os campos usados, o resto é preenchimento.
  UnkVt = object
    qi: QiProc
    addRef, release: UnkProc

  SettingsVt = object
    pad0: array[8, pointer]
    putScriptDialogs: BoolIn       # 8
    pad1: pointer
    putStatusBar: BoolIn           # 10
    pad2: pointer
    putDevTools: BoolIn            # 12
    pad3: pointer
    putMenus: BoolIn               # 14
    pad4: pointer
    putHostObjects: BoolIn         # 16
    pad5: pointer
    putZoom: BoolIn                # 18
    pad6: pointer
    putPaginaErro: BoolIn          # 20

  WebReqVt = object
    pad0: array[3, pointer]
    getUri: StrOut

  WebResReqVt = object
    pad0: array[3, pointer]
    getRequest: PtrOut             # 3
    getResponse: pointer
    putResponse: PtrIn             # 5
    pad1: pointer
    getContexto: IntOut            # 7

  NovaJanelaVt = object
    pad0: array[6, pointer]
    putHandled: BoolIn             # 6

  NavInicioVt = object
    pad0: array[3, pointer]
    getUri: StrOut                 # 3
    pad1: array[4, pointer]
    putCancel: BoolIn              # 8
    getId: IdOut                   # 9

  NavFimVt = object
    pad0: array[3, pointer]
    getSucesso: BoolOut            # 3
    getErro: IntOut                # 4
    getId: IdOut                   # 5

  MensagemVt = object
    pad0: array[5, pointer]
    tryGetString: StrOut           # 5

  PermissaoVt = object
    pad0: array[7, pointer]
    putEstado: IntIn               # 7

  DownloadVt = object
    pad0: array[5, pointer]
    putCancel: BoolIn              # 5
    pad1: array[3, pointer]
    putHandled: BoolIn             # 9

  OpcoesControleVt = object
    pad0: array[6, pointer]
    putInPrivate: BoolIn           # 6

  AmbienteVt = object              # ICoreWebView2Environment10
    pad0: array[4, pointer]
    criarResposta: proc(s, conteudo: pointer, codigo: int32, motivo, cabecalhos: LPCWSTR,
                        resp: ptr pointer): Hr {.stdcall.}                                # 4
    pad1: array[15, pointer]
    criarOpcoesControle: PtrOut                                                           # 20
    criarControle: proc(s: pointer, w: HWND, opcoes, h: pointer): Hr {.stdcall.}          # 21

  ControleVt = object
    pad0: array[4, pointer]
    putIsVisible: BoolIn           # 4
    pad1: pointer
    putBounds: proc(s: pointer, r: RECT): Hr {.stdcall.}                                  # 6
    pad2: array[17, pointer]
    close: Simples                 # 24
    getCore: PtrOut                # 25

  CoreVt = object                  # ICoreWebView2; addDownload só no ICoreWebView2_4
    qi: QiProc
    pad0: array[2, pointer]
    getSettings: PtrOut            # 3
    pad1: pointer
    navigate: StrIn                # 5
    pad2: pointer
    addNavegacaoInicio: AddEvt     # 7
    pad3: array[7, pointer]
    addNavegacaoFim: AddEvt        # 15
    pad4: pointer
    addQuadroInicio: AddEvt        # 17
    pad5: array[5, pointer]
    addPermissao: AddEvt           # 23
    pad6: pointer
    addProcessoCaiu: AddEvt        # 25
    pad7: pointer
    addScriptAoCriar: Script       # 27
    pad8: pointer
    executarScript: Script         # 29
    pad9: array[4, pointer]
    addMensagem: AddEvt            # 34
    pad10: array[2, pointer]
    getPidNavegador: IntOut        # 37
    pad11: array[6, pointer]
    addNovaJanela: AddEvt          # 44
    pad12: array[10, pointer]
    addPedidoRecurso: AddEvt       # 55
    pad13: pointer
    addFiltroRecurso: proc(s: pointer, uri: LPCWSTR, ctx: int32): Hr {.stdcall.}          # 57
    pad14: array[17, pointer]
    addDownload: AddEvt            # 75

  Ambiente = Com[AmbienteVt]
  Controle = Com[ControleVt]
  Core = Com[CoreVt]

  Partida = object
    ## O que a thread do vídeo recebe ao nascer.
    sessao: int
    info: InfoVideo
    painel: HWND
    pasta: string
    volume: int
    anterior: HANDLE               ## thread do vídeo de antes: só se abre o novo depois que ela acabar

  Acao = enum
    acPausar, acTocar, acSaltar, acVolume, acTamanho

static:
  doAssert offsetof(SettingsVt, putPaginaErro) == 20 * sizeof(pointer)
  doAssert offsetof(AmbienteVt, criarControle) == 21 * sizeof(pointer)
  doAssert offsetof(ControleVt, getCore) == 25 * sizeof(pointer)
  doAssert offsetof(CoreVt, addPedidoRecurso) == 55 * sizeof(pointer)
  doAssert offsetof(CoreVt, addDownload) == 75 * sizeof(pointer)

let
  IidUnknown = DEFINE_GUID("00000000-0000-0000-C000-000000000046")
  IidAmbientePronto = DEFINE_GUID("4E8A3389-C9D8-4BD2-B6B5-124FEE6CC14D")
  IidAmbiente10 = DEFINE_GUID("EE0EB9DF-6F12-46CE-B53F-3F47B9C928E0")
  IidControlePronto = DEFINE_GUID("6C4819F3-C9B7-4260-8127-C9F5BDE7F68C")
  IidNavegacaoInicio = DEFINE_GUID("9ADBE429-F36D-432B-9DDC-F8881FBD76E3")
  IidNavegacaoFim = DEFINE_GUID("D33A35BF-1C49-4F98-93AB-006E0533FE1C")
  IidNovaJanela = DEFINE_GUID("D4C185FE-C81C-4989-97AF-2D3FA7AB5651")
  IidMensagem = DEFINE_GUID("57213F19-00E6-49FA-8E07-898EA01ECBD2")
  IidPermissao = DEFINE_GUID("15E1C6A3-C72A-4DF3-91D7-D097FBEC6BFD")
  IidProcessoCaiu = DEFINE_GUID("79E0AEA4-990B-42D9-AA1D-0FCC2E5BC7F1")
  IidDownload = DEFINE_GUID("EFEDC989-C396-41CA-83F7-07F845A55724")
  IidCore4 = DEFINE_GUID("20D02D59-6DF2-42DC-BD06-F98A694B1302")
  IidOpcoes = DEFINE_GUID("2FDE08A8-1E9A-4766-8C05-95A9CEB9D1C5")
  IidPedidoRecurso = DEFINE_GUID("AB00B74C-15F1-4646-80E8-E76341D25D71")

proc coInitializeEx(reservado: pointer, modelo: DWORD): HRESULT {.stdcall, dynlib: "ole32", importc: "CoInitializeEx".}
proc coUninitialize() {.stdcall, dynlib: "ole32", importc: "CoUninitialize".}
proc coTaskMemAlloc(n: SIZE_T): pointer {.stdcall, dynlib: "ole32", importc: "CoTaskMemAlloc".}
proc coTaskMemFree(p: pointer) {.stdcall, dynlib: "ole32", importc: "CoTaskMemFree".}
proc shCreateMemStream(p: pointer, n: UINT): pointer {.stdcall, dynlib: "shlwapi", importc: "SHCreateMemStream".}

# Compartilhado entre a interface e a thread do vídeo, sempre sob a trava.
var
  trava: Lock
  sessaoAtual = 0                ## sobe a cada início e a cada parada; a thread de outra sessão se encerra
  tidPlayer: DWORD               ## thread da sessão atual, depois que ela já recebe recados
  comandos: seq[(Acao, int)]
  estadoUi = vwParado
  tempoUi, duracaoUi = -1.0
  tituloUi = ""
  hwndAviso: HWND
initLock(trava)

# Só da interface.
var
  dllWeb: LibHandle
  argsNavegador = ""
  volumeUi = 100                 ## vale até fechar o programa, também para o próximo vídeo
  threads: seq[ref Thread[Partida]]
  sobrasLimpas = false

# Só da thread do vídeo (há uma por vez: a nova espera a anterior acabar).
var
  sessao = 0
  acabou = false
  abrindoEdge = false            ## o controle foi pedido e ainda não chegou
  pidCancelado = 0'i32           ## Edge que chegou depois de o vídeo já ter sido fechado
  ambiente: ptr Ambiente
  controle: ptr Controle
  core: ptr Core
  hwndPainel: HWND               ## janela da própria thread, dentro do painel da conversa
  temporizador, temporizadorFim: UINT_PTR
  estado = vwParado
  atual: InfoVideo
  htmlCasca = ""                 ## página mínima que hospeda o embed ou o arquivo de vídeo
  leveOk = false                 ## modo leve: a página entregou o arquivo de vídeo
  statusRecebido = false         ## o vídeo já começou de verdade
  navegacao = 0'u64              ## a página atual: o fim de uma anterior não conta
  enderecoFinal = ""             ## para onde o link curto levou (modo leve)
  mudancaEm = 0'u64              ## desde quando a página diz outro estado
  tempoAtual, duracaoAtual = -1.0
  comandoEm = 0'u64
  volume = 100

# ---------------------------------------------------------------------------------------------
# Utilitários
# ---------------------------------------------------------------------------------------------

proc ws(s: string): WideCStringObj = newWideCString(s)

proc lerLpwstr(p: LPWSTR): string =
  if p == nil: return ""
  result = $cast[WideCString](p)
  coTaskMemFree(p)

proc retirar(p: pointer) =
  if p != nil: discard cast[ptr Com[UnkVt]](p).vt.release(p)

proc mesmoGuid(a: ptr GUID, b: GUID): bool =
  var g = b
  equalMem(a, addr g, sizeof(GUID))

template comTrava(corpo: untyped) =
  acquire(trava)
  try: corpo
  finally: release(trava)

proc publicar(titulo = "") =
  ## Thread do vídeo -> conversa. Se a conversa já parou este vídeo, não diz mais nada.
  {.cast(gcsafe).}:
    comTrava:
      if sessao != sessaoAtual: return
      estadoUi = estado
      tempoUi = tempoAtual
      duracaoUi = duracaoAtual
      if titulo.len > 0: tituloUi = titulo
      if hwndAviso != 0: discard PostMessageW(hwndAviso, WM_VIDEO_WEB, 0, 0)

proc publicarPosicao() =
  comTrava:
    if sessao == sessaoAtual:
      tempoUi = tempoAtual
      duracaoUi = duracaoAtual

proc mudarEstado(novo: EstadoVideoWeb) =
  if estado == novo: return
  estado = novo
  publicar()

proc estadoVideoWeb*(): EstadoVideoWeb =
  comTrava: result = estadoUi

proc videoWebAtivo*(): bool = estadoVideoWeb() in {vwCarregando, vwTocando, vwPausado}

proc tomarTituloDaPagina*(): string =
  ## Título que a própria página do vídeo trouxe (entregue uma vez); "" se não trouxe.
  comTrava:
    result = tituloUi
    tituloUi = ""

# ---------------------------------------------------------------------------------------------
# Objetos COM que o WebView2 chama
# ---------------------------------------------------------------------------------------------

type
  Retorno = proc(a, b: pointer) {.closure.}
  CaixaRetorno = ref object
    cb: Retorno
  Ouvinte = object
    vt: ptr OuvinteVt
    refs: ULONG
    iid: GUID
    caixa: CaixaRetorno
  OuvinteVt = object
    qi: proc(s: ptr Ouvinte, r: ptr GUID, p: ptr pointer): Hr {.stdcall.}
    addRef: proc(s: ptr Ouvinte): ULONG {.stdcall.}
    release: proc(s: ptr Ouvinte): ULONG {.stdcall.}
    invoke: proc(s: ptr Ouvinte, a, b: pointer): Hr {.stdcall.}

proc ovQi(s: ptr Ouvinte, r: ptr GUID, p: ptr pointer): Hr {.stdcall.} =
  if mesmoGuid(r, IidUnknown) or mesmoGuid(r, s.iid):
    p[] = s
    inc s.refs
    return S_OK
  p[] = nil
  E_NOINTERFACE

proc ovAddRef(s: ptr Ouvinte): ULONG {.stdcall.} =
  inc s.refs
  s.refs

proc ovRelease(s: ptr Ouvinte): ULONG {.stdcall.} =
  dec s.refs
  result = s.refs
  if result == 0:
    s.caixa = nil
    dealloc(s)

proc ovInvoke(s: ptr Ouvinte, a, b: pointer): Hr {.stdcall.} =
  let caixa = s.caixa     # fechar o player dentro do aviso pode soltar este objeto
  try: caixa.cb(a, b)
  except Exception: registrarExcecao("Aviso do WebView2")
  S_OK

var ouvinteVt = OuvinteVt(qi: ovQi, addRef: ovAddRef, release: ovRelease, invoke: ovInvoke)

proc novoOuvinte(iid: GUID, cb: Retorno): ptr Ouvinte =
  result = cast[ptr Ouvinte](alloc0(sizeof(Ouvinte)))
  result.vt = addr ouvinteVt
  result.refs = 1
  result.iid = iid
  result.caixa = CaixaRetorno(cb: cb)

proc ouvir(add: AddEvt, objeto: pointer, iid: GUID, cb: Retorno) =
  var tok: Token
  let o = novoOuvinte(iid, cb)
  discard add(objeto, o, addr tok)
  discard ovRelease(o)          # daqui em diante quem segura é o WebView2

type
  OpcoesVt = object
    qi: QiProc
    addRef, release: UnkProc
    getArgs: StrOut
    putArgs: StrIn
    getIdioma: StrOut
    putIdioma: StrIn
    getVersao: StrOut
    putVersao: StrIn
    getSso: BoolOut
    putSso: BoolIn

proc copiaCom(s: string): LPWSTR =
  let w = ws(s)
  let bytes = (w.len + 1) * 2
  result = cast[LPWSTR](coTaskMemAlloc(SIZE_T(bytes)))
  if result != nil: copyMem(result, cast[pointer](toWideCString(w)), bytes)

proc opQi(s: pointer, r: ptr GUID, p: ptr pointer): Hr {.stdcall.} =
  if mesmoGuid(r, IidUnknown) or mesmoGuid(r, IidOpcoes):
    p[] = s
    return S_OK
  p[] = nil
  E_NOINTERFACE
proc opRef(s: pointer): ULONG {.stdcall.} = 1
proc opArgs(s: pointer, v: ptr LPWSTR): Hr {.stdcall.} = v[] = copiaCom(argsNavegador)
proc opIdioma(s: pointer, v: ptr LPWSTR): Hr {.stdcall.} = v[] = copiaCom(t("pt-BR", "en-US", "es-ES"))
proc opVersao(s: pointer, v: ptr LPWSTR): Hr {.stdcall.} = v[] = copiaCom("86.0.616.0")
proc opSso(s: pointer, v: ptr BOOL): Hr {.stdcall.} = v[] = FALSE
proc opPutStr(s: pointer, v: LPCWSTR): Hr {.stdcall.} = S_OK
proc opPutBool(s: pointer, v: BOOL): Hr {.stdcall.} = S_OK

var
  opcoesVt = OpcoesVt(qi: opQi, addRef: opRef, release: opRef, getArgs: opArgs, putArgs: opPutStr,
                      getIdioma: opIdioma, putIdioma: opPutStr, getVersao: opVersao, putVersao: opPutStr,
                      getSso: opSso, putSso: opPutBool)
  opcoesAmbiente = Com[OpcoesVt](vt: addr opcoesVt)

# ---------------------------------------------------------------------------------------------
# Limpeza: o processo do Edge acaba e a pasta do perfil some
# ---------------------------------------------------------------------------------------------

proc pastaPerfis(): string = dirDados() / "player_video"

proc apagarSobras(raiz: string) =
  ## Perfis que ficaram de um fechamento à força (queda de energia, Gerenciador de Tarefas).
  let meu = $GetCurrentProcessId() & "-"
  for tipo, p in walkDir(raiz):
    if tipo == pcDir and not extractFilename(p).startsWith(meu):
      try: removeDir(p)
      except CatchableError: discard

proc esperarNavegador(pid: int32) =
  ## O Edge do player fecha sozinho depois do Close; se travar, é encerrado.
  if pid <= 0: return
  let h = OpenProcess(SYNCHRONIZE or PROCESS_TERMINATE, FALSE, pid.DWORD)
  if h == 0: return
  if WaitForSingleObject(h, ESPERA_PROCESSO_MS) != WAIT_OBJECT_0:
    discard TerminateProcess(h, 0)
    discard WaitForSingleObject(h, 2000)
  discard CloseHandle(h)

proc apagarPerfil(pasta: string) =
  for tentativa in 1 .. 20:       # os processos filhos soltam os arquivos logo depois do principal
    try:
      removeDir(pasta)
      return
    except CatchableError: sleep(100)

# ---------------------------------------------------------------------------------------------
# Encerrar
# ---------------------------------------------------------------------------------------------

proc matar(t: var UINT_PTR) =
  if t != 0: discard KillTimer(0, t)
  t = 0

proc destruir(): int32 =
  ## Solta todos os objetos do WebView2. Devolve o processo do Edge que ainda vai fechar.
  matar(temporizador)
  matar(temporizadorFim)
  let k = core
  let c = controle
  let a = ambiente
  core = nil
  controle = nil
  ambiente = nil
  if k != nil: discard k.vt.getPidNavegador(k, addr result)
  if c != nil: discard c.vt.close(c)
  retirar(k)
  retirar(c)
  retirar(a)
  htmlCasca = ""

proc concluir(fim: EstadoVideoWeb) =
  ## Terminou ou falhou: avisa a conversa e encerra a thread, que libera tudo.
  if acabou: return
  acabou = true
  mudarEstado(fim)

proc falhar() = concluir(vwFalhou)

# ---------------------------------------------------------------------------------------------
# Navegação e alternativas (do modo mais leve para o mais pesado)
# ---------------------------------------------------------------------------------------------

proc usarAlternativa()

proc aoTemporizador(h: HWND, msg: UINT, id: UINT_PTR, t: DWORD) {.stdcall.} =
  try:
    if id == temporizadorFim:
      matar(temporizadorFim)
      concluir(vwTerminou)
    elif id == temporizador:
      matar(temporizador)
      if not statusRecebido: usarAlternativa()
  except Exception: registrarExcecao("Espera do vídeo de link")

proc vigiar(ms: int) =
  matar(temporizador)
  temporizador = SetTimer(0, 0, ms.UINT, aoTemporizador)

proc navegar(destino: string) =
  if core == nil: return
  if FAILED(core.vt.navigate(core, ws(destino))): falhar()

proc abrirNaCasca(html: string) =
  htmlCasca = html
  vigiar(ESPERA_FINAL_MS)
  navegar(ORIGEM_CASCA)

proc abrir(info: InfoVideo) =
  atual = info
  leveOk = false
  statusRecebido = false
  if info.leve:
    vigiar(ESPERA_LEVE_MS)
    enderecoFinal = ""
    navegar(info.urlPagina.split('#')[0] & "#lz-leve")
    return
  case info.modo
  of modoEmbed:
    if embedDireto(info):
      vigiar(ESPERA_EMBED_MS)
      navegar(info.url)
    else:
      abrirNaCasca(paginaCasca(info.wrapper, info.url, info.urlPagina))
  of modoMidia: abrirNaCasca(paginaMidia(info.url))
  of modoPagina:
    vigiar(ESPERA_FINAL_MS)
    navegar(info.url)

proc usarAlternativa() =
  var outra: InfoVideo
  if alternativa(atual, enderecoFinal, outra): abrir(outra)
  else: falhar()

proc executar(js: string) =
  if core != nil: discard core.vt.executarScript(core, ws(js), nil)

proc aoStatus(p: seq[string]) =
  ## "st|pausado|tempo|duração|terminou", uma vez por segundo e a cada mudança.
  if p.len < 5: return
  var pos, dur: float
  try:
    pos = parseFloat(p[2])
    dur = parseFloat(p[3])
  except ValueError: return
  let pausado = p[1] == "1"
  if acabou: return
  if not statusRecebido:
    if pausado or (pos <= 0 and dur <= 0): return   # achou o vídeo, mas ele ainda não começou
    statusRecebido = true
    matar(temporizador)
    if volume != 100: executar(scriptComando("volume", volume = volume))
  tempoAtual = pos
  duracaoAtual = dur
  publicarPosicao()
  if p[4] == "1":
    if temporizadorFim == 0: temporizadorFim = SetTimer(0, 0, ESPERA_FIM_MS, aoTemporizador)
    return
  matar(temporizadorFim)
  let agora = GetTickCount64().uint64
  let novo = if pausado: vwPausado else: vwTocando
  if novo == estado or agora - comandoEm < CARENCIA_COMANDO_MS: mudancaEm = 0
  elif estado == vwCarregando: mudarEstado(novo)
  elif mudancaEm == 0: mudancaEm = agora       # carregamento, anúncio: só vale se continuar assim
  elif agora - mudancaEm >= ESPERA_MUDANCA_MS:
    mudancaEm = 0
    mudarEstado(novo)

proc aoMensagem(msg: string) =
  let p = msg.split('|')
  let resto = if p.len > 1: p[1 .. ^1].join("|") else: ""
  case p[0]
  of "st": aoStatus(p)
  of "tl":
    let titulo = limparTitulo(resto)
    if titulo.len > 0: publicar(titulo)
  of "lv":
    if not atual.leve: return
    if p.len > 1 and p[1] == "em":
      enderecoFinal = p[2 .. ^1].join("|")
      return
    if p.len > 1 and p[1] == "ok":
      leveOk = true
      if not statusRecebido: vigiar(ESPERA_MIDIA_LEVE_MS)
    else: usarAlternativa()
  of "eb":
    if embedDireto(atual) and not statusRecebido: usarAlternativa()
  of "mf": falhar()
  of "fb":
    # A casca já foi sozinha para a página original.
    if not statusRecebido: vigiar(ESPERA_FINAL_MS)
  else: discard

# ---------------------------------------------------------------------------------------------
# Eventos do WebView2
# ---------------------------------------------------------------------------------------------

proc responder(args: ptr Com[WebResReqVt], codigo: int32, motivo, cabecalhos, corpo: string) =
  if ambiente == nil: return
  let fluxo = if corpo.len > 0: shCreateMemStream(corpo.cstring, corpo.len.UINT) else: nil
  var resp: pointer
  if SUCCEEDED(ambiente.vt.criarResposta(ambiente, fluxo, codigo, ws(motivo), ws(cabecalhos), addr resp)) and
     resp != nil:
    discard args.vt.putResponse(args, resp)
    retirar(resp)
  retirar(fluxo)

proc aoPedidoDeRecurso(args: pointer) =
  let a = cast[ptr Com[WebResReqVt]](args)
  var ctx: int32
  discard a.vt.getContexto(a, addr ctx)
  if deveBloquearRecurso(ctx, atual.leve, leveOk):
    responder(a, 403, "Blocked", "", "")
    return
  var req: pointer
  if FAILED(a.vt.getRequest(a, addr req)) or req == nil: return
  var uri: LPWSTR
  let r = cast[ptr Com[WebReqVt]](req)
  let url = if SUCCEEDED(r.vt.getUri(r, addr uri)): lerLpwstr(uri) else: ""
  retirar(req)
  if url.startsWith(ORIGEM_CASCA):
    responder(a, 200, "OK", "Content-Type: text/html; charset=utf-8\r\nCache-Control: no-store", htmlCasca)
  elif dominioBloqueado(url):
    responder(a, 403, "Blocked", "", "")

proc aoIniciarNavegacao(args: pointer) =
  ## Só páginas da web: nada de abrir aplicativo ("intent:", "fb:"...) nem arquivo do computador.
  let a = cast[ptr Com[NavInicioVt]](args)
  var uri: LPWSTR
  if FAILED(a.vt.getUri(a, addr uri)): return
  let url = lerLpwstr(uri).toLowerAscii()
  for ok in ["https:", "http:", "about:", "blob:", "data:"]:
    if url.startsWith(ok): return
  discard a.vt.putCancel(a, TRUE)

proc aoNavegar(args: pointer) =
  let a = cast[ptr Com[NavInicioVt]](args)
  discard a.vt.getId(a, addr navegacao)
  aoIniciarNavegacao(args)

proc aoConcluirNavegacao(args: pointer) =
  let a = cast[ptr Com[NavFimVt]](args)
  var ok: BOOL
  var erro: int32
  var id: uint64
  discard a.vt.getId(a, addr id)
  if id != navegacao: return
  discard a.vt.getSucesso(a, addr ok)
  discard a.vt.getErro(a, addr erro)
  # 14 = trocada por outra navegação (window.stop, redirecionamento)
  if ok != 0 or statusRecebido or leveOk or erro == 14: return
  vigiar(ESPERA_POS_ERRO_MS)

proc aoNovaJanela(args: pointer) =
  let a = cast[ptr Com[NovaJanelaVt]](args)
  discard a.vt.putHandled(a, TRUE)

proc aoPedirPermissao(args: pointer) =
  let a = cast[ptr Com[PermissaoVt]](args)
  discard a.vt.putEstado(a, 2)          # 2 = negar

proc aoBaixar(args: pointer) =
  let a = cast[ptr Com[DownloadVt]](args)
  discard a.vt.putCancel(a, TRUE)
  discard a.vt.putHandled(a, TRUE)

proc aoProcessoCair(args: pointer) = falhar()

proc aoReceberMensagem(args: pointer) =
  let a = cast[ptr Com[MensagemVt]](args)
  var p: LPWSTR
  if SUCCEEDED(a.vt.tryGetString(a, addr p)): aoMensagem(lerLpwstr(p))

proc vivo(tratar: proc(args: pointer) {.nimcall.}): Retorno =
  ## Depois de encerrar, os avisos que ainda chegam do WebView2 são ignorados.
  result = proc(origem, args: pointer) =
    if not acabou: tratar(args)

proc configurar() =
  var st: pointer
  if SUCCEEDED(core.vt.getSettings(core, addr st)) and st != nil:
    let s = cast[ptr Com[SettingsVt]](st)
    for desligar in [s.vt.putScriptDialogs, s.vt.putStatusBar, s.vt.putDevTools, s.vt.putMenus,
                     s.vt.putHostObjects, s.vt.putZoom, s.vt.putPaginaErro]:
      discard desligar(s, FALSE)
    retirar(st)

  for ctx in [2'i32, 3, 5, 6, 7, 8]: discard core.vt.addFiltroRecurso(core, ws("*"), ctx)
  discard core.vt.addFiltroRecurso(core, ws(ORIGEM_CASCA & "*"), 0)
  for d in DominiosBloqueados:
    discard core.vt.addFiltroRecurso(core, ws("*://*." & d & "/*"), 0)
    discard core.vt.addFiltroRecurso(core, ws("*://" & d & "/*"), 0)

  ouvir(core.vt.addPedidoRecurso, core, IidPedidoRecurso, vivo(aoPedidoDeRecurso))
  ouvir(core.vt.addNavegacaoInicio, core, IidNavegacaoInicio, vivo(aoNavegar))
  ouvir(core.vt.addQuadroInicio, core, IidNavegacaoInicio, vivo(aoIniciarNavegacao))
  ouvir(core.vt.addNavegacaoFim, core, IidNavegacaoFim, vivo(aoConcluirNavegacao))
  ouvir(core.vt.addNovaJanela, core, IidNovaJanela, vivo(aoNovaJanela))
  ouvir(core.vt.addPermissao, core, IidPermissao, vivo(aoPedirPermissao))
  ouvir(core.vt.addProcessoCaiu, core, IidProcessoCaiu, vivo(aoProcessoCair))
  ouvir(core.vt.addMensagem, core, IidMensagem, vivo(aoReceberMensagem))

  var c4: pointer
  var iid = IidCore4
  if SUCCEEDED(core.vt.qi(core, addr iid, addr c4)) and c4 != nil:
    let k = cast[ptr Core](c4)
    ouvir(k.vt.addDownload, k, IidDownload, vivo(aoBaixar))
    retirar(c4)

  for js in [scriptVolume(volume), ScriptLeve, ScriptFrames]:
    discard core.vt.addScriptAoCriar(core, ws(js), nil)

proc ajustarTamanho() =
  ## O vídeo ocupa o painel da conversa inteiro.
  var rc: RECT
  discard GetClientRect(GetParent(hwndPainel), rc.addr)
  discard SetWindowPos(hwndPainel, 0, 0, 0, rc.right, rc.bottom, SWP_NOACTIVATE or SWP_NOZORDER)
  if controle == nil: return
  discard controle.vt.putBounds(controle, rc)

proc aoCriarControle(hr: HRESULT, p: pointer) =
  abrindoEdge = false
  if acabou:                       # o vídeo foi fechado enquanto o Edge abria
    if p != nil:
      let c = cast[ptr Controle](p)
      var k: ptr Core
      if SUCCEEDED(c.vt.getCore(c, cast[ptr pointer](addr k))) and k != nil:
        discard k.vt.getPidNavegador(k, addr pidCancelado)
        retirar(k)
      discard c.vt.close(c)
    return
  if FAILED(hr) or p == nil:
    falhar()
    return
  controle = cast[ptr Controle](p)
  discard cast[ptr Com[UnkVt]](p).vt.addRef(p)
  if FAILED(controle.vt.getCore(controle, cast[ptr pointer](addr core))) or core == nil:
    falhar()
    return
  discard controle.vt.putIsVisible(controle, TRUE)
  ajustarTamanho()
  configurar()
  abrir(atual)

proc aoCriarAmbiente(hr: HRESULT, p: pointer) =
  if acabou: return
  if FAILED(hr) or p == nil:
    falhar()
    return
  var iid = IidAmbiente10
  if FAILED(cast[ptr Com[UnkVt]](p).vt.qi(p, addr iid, cast[ptr pointer](addr ambiente))) or ambiente == nil:
    falhar()  # sem InPrivate o vídeo iria para o disco
    return
  var op: pointer
  if FAILED(ambiente.vt.criarOpcoesControle(ambiente, addr op)) or op == nil:
    falhar()
    return
  let o = cast[ptr Com[OpcoesControleVt]](op)
  let privado = o.vt.putInPrivate(o, TRUE)
  if FAILED(privado):
    retirar(op)
    falhar()
    return
  let ouvinte = novoOuvinte(IidControlePronto, proc(a, b: pointer) = aoCriarControle(cast[HRESULT](a), b))
  abrindoEdge = true
  let r = ambiente.vt.criarControle(ambiente, hwndPainel, op, ouvinte)
  if FAILED(r): abrindoEdge = false
  discard ovRelease(ouvinte)
  retirar(op)
  if FAILED(r): falhar()

# ---------------------------------------------------------------------------------------------
# A thread do vídeo
# ---------------------------------------------------------------------------------------------

proc atenderComandos() =
  var fila: seq[(Acao, int)]
  comTrava:
    if sessao != sessaoAtual:
      acabou = true
      return
    swap(fila, comandos)
  for (acao, n) in fila:
    case acao
    of acPausar, acTocar:
      estado = if acao == acPausar: vwPausado else: vwTocando
      comandoEm = GetTickCount64().uint64
      executar(scriptComando(if acao == acPausar: "pause" else: "play"))
    of acSaltar:
      executar(scriptComando("seek", delta = n, tempo = tempoAtual))
      if tempoAtual >= 0:
        tempoAtual = max(0.0, tempoAtual + n.float)
        if duracaoAtual > 0: tempoAtual = min(tempoAtual, duracaoAtual)
        publicarPosicao()
    of acVolume:
      volume = n
      executar(scriptComando("volume", volume = n))
    of acTamanho: ajustarTamanho()

proc tocar(p: Partida) =
  ## Cria o WebView2 e roda o laço de mensagens até o vídeo acabar ou a conversa parar.
  type Criar = proc(pasta, dados: LPCWSTR, opcoes, h: pointer): Hr {.stdcall.}
  hwndPainel = CreateWindowExW(WS_EX_NOPARENTNOTIFY, "STATIC", "",
    WS_CHILD or WS_VISIBLE or WS_DISABLED or WS_CLIPCHILDREN or SS_BLACKRECT, 0, 0, 0, 0, p.painel, 0,
    GetModuleHandleW(nil), nil)
  if hwndPainel == 0:
    falhar()
    return
  ajustarTamanho()
  let criar = cast[Criar](dllWeb.symAddr("CreateCoreWebView2EnvironmentWithOptions"))
  if criar == nil:
    falhar()
    return
  let ouvinte = novoOuvinte(IidAmbientePronto, proc(a, b: pointer) = aoCriarAmbiente(cast[HRESULT](a), b))
  let hr = criar(nil, ws(p.pasta), addr opcoesAmbiente, ouvinte)
  discard ovRelease(ouvinte)
  if FAILED(hr):
    falhar()
    return
  var m: MSG
  while not acabou and GetMessageW(m.addr, 0, 0, 0) > 0:
    if m.hwnd == 0 and m.message == WM_ACORDAR: atenderComandos()
    else:
      discard TranslateMessage(m.addr)
      discard DispatchMessageW(m.addr)
  # Fechado enquanto o Edge abria: espera ele chegar, para fechá-lo e apagar o perfil.
  let limite = GetTickCount64().int64 + ESPERA_PROCESSO_MS
  while abrindoEdge and GetTickCount64().int64 < limite:
    discard MsgWaitForMultipleObjects(0, nil, FALSE, 100, QS_ALLINPUT)
    while PeekMessageW(m.addr, 0, 0, 0, PM_REMOVE) != 0: discard DispatchMessageW(m.addr)

proc threadPlayer(p: Partida) {.thread.} =
  {.cast(gcsafe).}:
    if p.anterior != 0:
      discard WaitForSingleObject(p.anterior, INFINITE)
      discard CloseHandle(p.anterior)
    if not sobrasLimpas:
      sobrasLimpas = true
      try: apagarSobras(pastaPerfis())
      except CatchableError: discard
    sessao = p.sessao
    acabou = false
    abrindoEdge = false
    pidCancelado = 0
    estado = vwCarregando
    atual = p.info
    volume = p.volume
    statusRecebido = false
    tempoAtual = -1.0
    duracaoAtual = -1.0
    comandoEm = 0
    mudancaEm = 0
    var m: MSG
    discard PeekMessageW(m.addr, 0, WM_USER, WM_USER, PM_NOREMOVE)   # cria a fila desta thread
    comTrava:
      if sessao == sessaoAtual: tidPlayer = GetCurrentThreadId()
      else: acabou = true
    if acabou: return
    let com = coInitializeEx(nil, 2)        # 2 = COINIT_APARTMENTTHREADED
    try: tocar(p)
    except Exception:
      registrarExcecao("Player do vídeo de link")
      falhar()
    let pid = destruir()
    if hwndPainel != 0: discard DestroyWindow(hwndPainel)
    hwndPainel = 0
    while PeekMessageW(m.addr, 0, 0, 0, PM_REMOVE) != 0: discard DispatchMessageW(m.addr)
    esperarNavegador(if pid > 0: pid else: pidCancelado)
    if SUCCEEDED(com): coUninitialize()
    apagarPerfil(p.pasta)

# ---------------------------------------------------------------------------------------------
# Para a conversa (thread da interface)
# ---------------------------------------------------------------------------------------------

proc carregarDll(): bool =
  if dllWeb != nil: return true
  let base = getAppDir()
  for c in [base / "bin" / NOME_DLL, parentDir(base) / "bin" / NOME_DLL, base / NOME_DLL]:
    if fileExists(c):
      dllWeb = loadLib(c)
      if dllWeb != nil: return true
  false

proc montarArgs() =
  if argsNavegador.len > 0: return
  var args = ArgsBase
  var mem = MEMORYSTATUSEX(dwLength: DWORD(sizeof(MEMORYSTATUSEX)))
  if GlobalMemoryStatusEx(addr mem) != 0 and int(mem.ullTotalPhys div (1024 * 1024)) <= RAM_BAIXA_MB:
    args.add ArgsPoucaRam
  argsNavegador = args

proc mandar(acao: Acao, n = 0) =
  comTrava:
    if tidPlayer != 0:
      comandos.add (acao, n)
      discard PostThreadMessageW(tidPlayer, WM_ACORDAR, 0, 0)

proc pararVideoWeb*() =
  ## Fecha o vídeo; a thread dele solta tudo em seguida. Sem vídeo, não faz nada.
  comTrava:
    if estadoUi != vwParado:
      inc sessaoAtual
      estadoUi = vwParado
      comandos.setLen(0)
      tituloUi = ""
      tempoUi = -1.0
      duracaoUi = -1.0
      if tidPlayer != 0: discard PostThreadMessageW(tidPlayer, WM_ACORDAR, 0, 0)
      tidPlayer = 0

proc iniciarVideoWeb*(info: InfoVideo, painel, aviso: HWND): bool =
  ## Abre o vídeo no painel. Se já houver outro, ele é fechado por completo antes.
  ## false = falta o WebView2; o que falhar depois chega como vwFalhou.
  pararVideoWeb()
  if not carregarDll(): return false
  montarArgs()
  discard EnableWindow(painel, FALSE)      # nem clique nem foco: quem comanda é a conversa

  var p = Partida(info: info, painel: painel, volume: volumeUi)
  for i in countdown(threads.high, 0):
    if running(threads[i][]): continue
    joinThread(threads[i][])
    threads.del(i)
  if threads.len > 0:
    # Cópia do identificador: a thread nova espera e fecha a dela, sem depender deste objeto.
    discard DuplicateHandle(GetCurrentProcess(), cast[HANDLE](handle(threads[^1][])), GetCurrentProcess(),
                            addr p.anterior, 0, FALSE, DUPLICATE_SAME_ACCESS)
  comTrava:
    inc sessaoAtual
    p.sessao = sessaoAtual
    estadoUi = vwCarregando
    hwndAviso = aviso
  p.pasta = pastaPerfis() / ($GetCurrentProcessId() & "-" & $p.sessao)
  let thr = new(Thread[Partida])
  try: createThread(thr[], threadPlayer, p)
  except CatchableError:
    if p.anterior != 0: discard CloseHandle(p.anterior)
    pararVideoWeb()
    return false
  threads.add thr
  true

proc encerrarVideoWeb*() =
  ## Saída do programa: espera o Edge do player fechar (poucos segundos, no pior caso).
  ## Atende as mensagens enviadas enquanto espera: a janela do vídeo é filha da nossa e, para fechar, fala com ela.
  pararVideoWeb()
  let limite = GetTickCount64().int64 + ESPERA_PROCESSO_MS + 3000
  for thr in threads:
    while running(thr[]) and GetTickCount64().int64 < limite:
      var h = cast[HANDLE](handle(thr[]))
      discard MsgWaitForMultipleObjects(1, addr h, FALSE, 50, QS_SENDMESSAGE)
      var m: MSG
      discard PeekMessageW(m.addr, 0, 0, 0, PM_NOREMOVE or (QS_SENDMESSAGE shl 16))

proc alternarVideoWeb*() =
  ## Pausa ou continua. O estado muda já; a página confirma em seguida.
  let pausar = estadoVideoWeb() == vwTocando
  comTrava:
    if estadoUi notin {vwTocando, vwPausado}: return
    estadoUi = if pausar: vwPausado else: vwTocando
  mandar(if pausar: acPausar else: acTocar)

proc saltarVideoWeb*(segundos: int) =
  if estadoVideoWeb() in {vwTocando, vwPausado}: mandar(acSaltar, segundos)

proc ajustarVolumeVideoWeb*(delta: int): int =
  ## Muda na hora e devolve o volume novo (0 a 100).
  volumeUi = max(0, min(100, volumeUi + delta))
  mandar(acVolume, volumeUi)
  volumeUi

proc ajustarVideoWeb*() = mandar(acTamanho)   ## o painel mudou de tamanho

proc posicaoVideoWeb*(): tuple[tempo, duracao: float] =
  ## (-1, -1) enquanto o vídeo não começou.
  comTrava: result = (tempoUi, duracaoUi)
