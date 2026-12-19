## Parte de chatview.nim (incluída com `include`: mesmo módulo, mesmas variáveis e mesma ordem).
## Guia e janela de Status: lista, reprodução, resposta, vistos e curtidas.

proc initCommonControls() {.stdcall, dynlib: "comctl32", importc: "InitCommonControls".}
proc setWindowThemeRaw(hwnd: HWND, pszSubAppName, pszSubIdList: pointer): clong
  {.stdcall, dynlib: "uxtheme", importc: "SetWindowTheme".}

proc notifyWinEvent(event: DWORD, hwnd: HWND, idObject, idChild: int32)
  {.stdcall, dynlib: "user32", importc: "NotifyWinEvent".}
let EVENT_OBJECT_FOCUS = DWORD(0x8005)
let EVENT_OBJECT_NAMECHANGE = DWORD(0x800C)
const
  OBJID_CLIENT = -4'i32
  NOME_AUTOR_GENERICO = "Contato"   ## i18n-ok: compared with the name the core sends; autor de Status de quem não se sabe nome nem número (igual ao do serviço)

proc desligarVisualStyles(hwnd: HWND) =
  ## Alguns temas visuais (XP/Aero/moderno) têm um defeito conhecido em controles trackbar
  ## dentro de janelas sem DialogBox nativa: a seta do teclado move o cursor (o valor correto
  ## chega a ser lido e falado), mas o controle "escorrega" de volta pro fim da régua ao soltar
  ## a tecla, porque o retângulo do cursor temático não foi recalculado. Pedir renderização
  ## clássica (sem tema) só para este controle evita o problema.
  var vazio = utf8ToWchar("")
  discard setWindowThemeRaw(hwnd, vazio[0].addr, vazio[0].addr)

const
  ID_STATUS_LISTA = 241
  ID_STATUS_DETALHE = 242
  ID_STATUS_ANTERIOR = 243
  ID_STATUS_FECHAR = 244
  ID_STATUS_BARRA = 245
  ID_STATUS_PAUSAR = 246
  ID_STATUS_PROXIMO = 247
  ID_STATUS_VOLUME = 248
  ID_STATUS_TEXTO = 250
  ID_STATUS_VISTOS = 251
  ID_STATUS_EXCLUIR = 252
  ID_STATUS_RESPONDER = 253
  ID_STATUS_RESP_EDIT = 254
  ID_STATUS_RESP_ENVIAR = 255
  ID_STATUS_RESP_CANCELAR = 256
  ID_STATUS_RESP_VOZ = 257
  ID_STATUS_RESP_REPROD = 258
  ID_STATUS_RESP_EMOJIS = 259
  ID_STATUS_CURTIR = 260
  LB_RESETCONTENT_STATUS = 0x0184
  LB_SETCURSEL_STATUS = 0x0186
  LB_GETCURSEL_STATUS = 0x0188
  LBN_SELCHANGE_STATUS = 1
  LBN_DBLCLK_STATUS = 2
  LBN_SETFOCUS_STATUS = 4
  PBM_SETMARQUEE_STATUS = 0x040A
  PBS_MARQUEE_STATUS = 0x08
  TBM_SETRANGE_STATUS = 0x0406
  TBM_SETPOS_STATUS = 0x0405
  TBM_GETPOS_STATUS = 0x0400
  TBS_HORZ_STATUS = 0x0
  TBS_AUTOTICKS_STATUS = 0x1
var
  hwndJanelaStatus, hwndListaStatus, hwndCanvasStatus, hwndFecharStatus: HWND
  hwndBarraStatus: HWND
  hwndLblTextoStatus, hwndEditTextoStatus: HWND
  hwndBtnStatusAnterior, hwndBtnStatusPausar, hwndBtnStatusProximo: HWND
  hwndBtnStatusVistos, hwndBtnStatusExcluir: HWND
  hwndBtnStatusResponder, hwndBtnStatusCurtir: HWND
  hwndLblRespStatus, hwndEditRespStatus, hwndBtnRespEmojisStatus, hwndBtnRespVozStatus,
    hwndBtnRespReprodStatus, hwndBtnRespEnviarStatus, hwndBtnRespCancelarStatus: HWND
  hwndLblVolumeStatus, hwndTrackVolumeStatus: HWND
  hwndPainelVideoStatus: HWND   ## vídeo de link de um Status de texto: filho do quadro, oculto fora do vídeo
  videoWebStatusUrl = ""         ## endereço do vídeo de link aberto no Status ("" = nenhum)
  statusRespAberta = false
  statusPausadoParaResposta = false
  statusVozEstado = 0          ## 0 = normal, 1 = gravando resposta, 2 = gravação pronta
  statusVozArq = ""
  focarMeuStatusAoAtualizar = false
  statusExcluindoId = ""
  statusConsultandoVistosId = ""
  statusRespondendoId = ""
  statusCurtidaPrev = initTable[string, string]()
  itensStatus: seq[ItemStatusUi]
  gruposStatus: seq[GrupoStatusUi]
  carregandoStatus = false
  statusGrupoAtual = -1        ## grupo (pessoa) selecionado para reprodução, -1 = nenhum
  statusIdxAtual = -1          ## índice dentro de gruposStatus[statusGrupoAtual].indices
  statusGrupoVeioDeRecentes = false ## true se o contato aberto veio de Atualizações Recentes (não lidos)
  filaRecentesSessao: seq[string]   ## chaves (minúsculas) dos contatos na fila de não lidos da sessão
  posFilaRecentesSessao = -1        ## posição atual em filaRecentesSessao
  statusVistos: HashSet[string]   ## messageId dos Status já vistos (otimista + legado); sincronizado com SQLite
  statusVistosCarregado = false
  statusGruposVisiveis: seq[int] ## índices de gruposStatus mostrados em hwndListConv na aba Status
  ultimoErroStatusLista = ""
  statusSincronizadoUmaVez = false
  statusRemovidosRecentes = initTable[string, float]()

const ARQUIVO_STATUS_VISTOS = "status_vistos.json"

proc carregarStatusVistos() =
  if statusVistosCarregado: return
  statusVistosCarregado = true
  try:
    let arq = dirDados() / ARQUIVO_STATUS_VISTOS
    if fileExists(arq):
      for n in parseJson(readFile(arq)).getElems():
        statusVistos.incl n.getStr()
  except CatchableError: discard

proc statusVistoLocal(messageId: string): bool =
  if messageId.len == 0: return false
  carregarStatusVistos()
  messageId in statusVistos

proc salvarStatusVistos() =
  try:
    var arr = newJArray()
    for m in statusVistos: arr.add(%m)
    writeFile(dirDados() / ARQUIVO_STATUS_VISTOS, $arr)
  except CatchableError: discard

proc marcarStatusVistoLocal(messageId: string) =
  ## Grava na hora: é o que garante que, mesmo reiniciando o LiteZapp, o Status continua
  ## marcado como visto (a conta pode não devolver esse estado de volta de forma confiável).
  if messageId.len == 0: return
  carregarStatusVistos()
  if messageId in statusVistos: return
  statusVistos.incl messageId
  salvarStatusVistos()

proc mover(h: HWND, x, y, w, hh: int)
proc atualizarDetalheStatus()
proc atualizarTextoReproduzir()
proc atualizarBotoesPlayerStatus*()
proc voltarDaAbaStatus()
proc abaStatusAtiva*(): bool
proc abaLigacoesAtiva*(): bool
proc abrirConversaDaLigacao(id, nome: string) {.nimcall.}
proc abrirLinkWhatsAppNaTela(url: string): bool {.nimcall.}
proc naGuiaConversas*(): bool
proc indiceFiltro*(): int
proc aplicarSelecaoAba(anunciarSempre: bool)
proc ehConversaPropria*(id: string): bool
proc buscarEmMapaPorId(mapa: Table[string, string], id: string): string
proc abrirStatusDoGrupo(grupoIx: int)
proc avancarStatus*()
proc voltarStatus()
proc alternarPausaStatus()

proc darTeclasStatus() = darTeclas(hwndJanelaStatus, {'R', 'V'})
  ## Alt+R e Alt+V já são Responder e mensagem de voz nesta janela (processarMensagemStatus).

proc posicionarControlesStatus(hwnd: HWND) =
  if hwnd == 0: return
  defer: darTeclasStatus()      # chamado sempre que um controle aparece ou some
  var rc: RECT
  discard GetClientRect(hwnd, rc.addr)
  let w = rc.right.int
  let h = rc.bottom.int
  let xDet = min(324, w div 3 + 24)
  let wDet = w - xDet - 12
  let bw = 110
  mover(hwndBarraStatus, 12, 12, w - 24, 22)
  mover(hwndListaStatus, 12, 44, min(300, w div 3), h - 96)
  let comTexto = hwndEditTextoStatus != 0 and IsWindowVisible(hwndEditTextoStatus) != 0
  let comResp = statusRespAberta
  let altResp = if not comResp: 0 elif statusVozEstado == 0: 112 else: 64
  let altTexto = if comTexto: 100 else: 0
  let hCanvas = max(90, h - 192 - altTexto - altResp)
  mover(hwndCanvasStatus, xDet, 44, wDet, hCanvas)
  posicionarPainelVideoStatus()
  var yPos = 44 + hCanvas + 6
  if comTexto:
    mover(hwndLblTextoStatus, xDet, yPos, wDet, 18)
    mover(hwndEditTextoStatus, xDet, yPos + 20, wDet, 76)
    yPos += altTexto
  if comResp:
    mover(hwndLblRespStatus, xDet, yPos, wDet, 18)
    if statusVozEstado == 0:
      mover(hwndEditRespStatus, xDet, yPos + 20, wDet, 52)
      let yB = yPos + 76
      mover(hwndBtnRespEmojisStatus, xDet, yB, 90, 30)
      mover(hwndBtnRespVozStatus, xDet + 98, yB, 140, 30)
      mover(hwndBtnRespEnviarStatus, xDet + 246, yB, 96, 30)
      mover(hwndBtnRespCancelarStatus, xDet + 350, yB, 96, 30)
    else:
      let yB = yPos + 22
      if statusVozEstado == 1:
        mover(hwndBtnRespVozStatus, xDet, yB, 150, 30)
        mover(hwndBtnRespCancelarStatus, xDet + 158, yB, 110, 30)
      else:
        mover(hwndBtnRespReprodStatus, xDet, yB, 160, 30)
        mover(hwndBtnRespEnviarStatus, xDet + 168, yB, 96, 30)
        mover(hwndBtnRespCancelarStatus, xDet + 272, yB, 100, 30)
  let yBtn = h - 96
  mover(hwndBtnStatusAnterior, xDet, yBtn, bw, 30)
  mover(hwndBtnStatusPausar, xDet + bw + 8, yBtn, bw, 30)
  mover(hwndBtnStatusProximo, xDet + 2 * (bw + 8), yBtn, bw, 30)
  mover(hwndLblVolumeStatus, xDet + 3 * (bw + 8), yBtn, 70, 30)
  mover(hwndTrackVolumeStatus, xDet + 3 * (bw + 8) + 74, yBtn, max(100, wDet - 3 * (bw + 8) - 74), 30)
  mover(hwndBtnStatusVistos, xDet, h - 42, 180, 30)
  mover(hwndBtnStatusExcluir, xDet + 188, h - 42, 160, 30)
  mover(hwndBtnStatusResponder, xDet, h - 42, 130, 30)
  mover(hwndBtnStatusCurtir, xDet + 138, h - 42, 130, 30)
  mover(hwndFecharStatus, w - 132, h - 42, 120, 30)

proc consultarQuemViuStatusAtual()
proc excluirMeuStatusAtual()
proc abrirBarraRespostaStatus(focarTexto: bool = true)
proc descartarVoz*(avisar: bool = true, moverFoco: bool = true)
proc fecharBarraRespostaStatus(restaurarFoco: bool, retomarPlayback: bool = true)
proc enviarRespostaStatusAtual()
proc alternarGravacaoStatus()
proc reproduzirPreviaStatus()
proc descartarVozStatus(atualizarUi: bool = true)
proc atualizarBotaoReprodStatus()
proc atualizarControlesVozStatus()
proc cancelarOuDescartarRespostaStatus()
proc abrirSeletorEmojisStatus()
proc reagirStatusAtualCom(emoji: string)
proc alternarCurtirStatusAtual()
proc meuStatusAtivo(): bool
proc statusItemEmFoco(itemOut: var ItemStatusUi): bool

proc wndProcStatus(hwnd: HWND, msg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  try:
    case msg
    of WM_SIZE:
      posicionarControlesStatus(hwnd)
      return 0
    of WM_COMMAND:
      let id = (wParam and 0xFFFF).int
      let code = ((wParam shr 16) and 0xFFFF).int
      if id == ID_STATUS_RESP_EDIT and code == 0x0300:   # EN_CHANGE: Enviar só com texto
        atualizarControlesVozStatus()
        return 0
      if id == ID_STATUS_LISTA and code == LBN_SELCHANGE_STATUS:
        atualizarDetalheStatus()
        atualizarBotoesPlayerStatus()
        return 0
      if id == ID_STATUS_LISTA and code == LBN_DBLCLK_STATUS:
        abrirStatusDoGrupo(SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int)
        return 0
      if id == ID_STATUS_LISTA and code == LBN_SETFOCUS_STATUS:
        # O foco volta pra lista (Shift+Tab a partir dos botões): acompanha o
        # contato que está realmente tocando agora, caso a reprodução tenha avançado para outro.
        if statusGrupoAtual >= 0 and statusGrupoAtual < gruposStatus.len and
           SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int != statusGrupoAtual:
          discard SendMessageW(hwndListaStatus, LB_SETCURSEL_STATUS, statusGrupoAtual.WPARAM, 0)
          atualizarTextoReproduzir()
        return 0
      if id == ID_STATUS_ANTERIOR:
        voltarStatus()
        return 0
      if id == ID_STATUS_PAUSAR:
        alternarPausaStatus()
        return 0
      if id == ID_STATUS_PROXIMO:
        avancarStatus()
        return 0
      if id == ID_STATUS_VISTOS:
        consultarQuemViuStatusAtual()
        return 0
      if id == ID_STATUS_EXCLUIR:
        excluirMeuStatusAtual()
        return 0
      if id == ID_STATUS_RESPONDER:
        abrirBarraRespostaStatus()
        return 0
      if id == ID_STATUS_CURTIR:
        alternarCurtirStatusAtual()
        return 0
      if id == ID_STATUS_RESP_EMOJIS:
        abrirSeletorEmojisStatus()
        return 0
      if id == ID_STATUS_RESP_VOZ:
        alternarGravacaoStatus()
        return 0
      if id == ID_STATUS_RESP_REPROD:
        reproduzirPreviaStatus()
        return 0
      if id == ID_STATUS_RESP_ENVIAR:
        enviarRespostaStatusAtual()
        return 0
      if id == ID_STATUS_RESP_CANCELAR:
        cancelarOuDescartarRespostaStatus()
        return 0
      if id == ID_STATUS_FECHAR:
        discard DestroyWindow(hwnd)
        return 0
    of WM_HSCROLL:
      if lParam != 0 and cast[HWND](lParam) == hwndTrackVolumeStatus:
        let pos = SendMessageW(hwndTrackVolumeStatus, TBM_GETPOS_STATUS, 0, 0).int
        let v = definirVolumeReproducao(pos)
        mpvDefinirVolume(v)
        if videoWebNoStatus(): definirVolumeVideoWebStatus(v)
        falar(t("Volume ", "Volume ", "Volumen ") & $v & "%")
        return 0
    of WM_VKEYTOITEM:
      # A lista envia esta mensagem quando recebe teclas, pois usa LBS_WANTKEYBOARDINPUT.
      if (wParam.int and 0xFFFF) == VK_RETURN:
        abrirStatusDoGrupo(SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int)
        return -2 # consome Enter para não mover o foco nem ativar outro controle
      return -1
    of WM_KEYDOWN:
      if wParam == VK_ESCAPE:
        if statusRespAberta: fecharBarraRespostaStatus(true)
        else: discard DestroyWindow(hwnd)
        return 0
    of WM_SETFOCUS:
      if statusGrupoAtual >= 0 and hwndCanvasStatus != 0 and IsWindowVisible(hwndCanvasStatus) != 0:
        discard SetFocus(hwndCanvasStatus)
      elif hwndListaStatus != 0 and IsWindowEnabled(hwndListaStatus) != 0 and
         IsWindowVisible(hwndListaStatus) != 0:
        discard SetFocus(hwndListaStatus)
      return 0
    of WM_VIDEO_WEB:
      aoEventoVideoWebStatus()
      return 0
    of WM_CLOSE:
      discard DestroyWindow(hwnd)
      return 0
    of WM_DESTROY:
      descartarVozStatus(atualizarUi = false)
      pararVideoWebStatus()
      hwndPainelVideoStatus = 0
      pararMidiaStatus()
      destruirMpv()
      limparCacheStatus()
      hwndJanelaStatus = 0
      hwndListaStatus = 0
      hwndCanvasStatus = 0
      hwndLblTextoStatus = 0
      hwndEditTextoStatus = 0
      hwndFecharStatus = 0
      hwndBarraStatus = 0
      hwndBtnStatusAnterior = 0
      hwndBtnStatusPausar = 0
      hwndBtnStatusProximo = 0
      hwndBtnStatusVistos = 0
      hwndBtnStatusExcluir = 0
      hwndBtnStatusResponder = 0
      hwndBtnStatusCurtir = 0
      hwndLblRespStatus = 0
      hwndEditRespStatus = 0
      hwndBtnRespEmojisStatus = 0
      hwndBtnRespVozStatus = 0
      hwndBtnRespReprodStatus = 0
      hwndBtnRespEnviarStatus = 0
      hwndBtnRespCancelarStatus = 0
      hwndLblVolumeStatus = 0
      hwndTrackVolumeStatus = 0
      statusRespAberta = false
      statusPausadoParaResposta = false
      statusVozEstado = 0
      statusVozArq = ""
      statusRespondendoId = ""
      carregandoStatus = false
      statusGrupoAtual = -1
      statusIdxAtual = -1
      statusGrupoVeioDeRecentes = false
      filaRecentesSessao.setLen(0)
      posFilaRecentesSessao = -1
      voltarDaAbaStatus()
      return 0
    else: discard
    DefWindowProcW(hwnd, msg, wParam, lParam)
  except Exception:
    registrarExcecao("Erro na janela de Status")
    return DefWindowProcW(hwnd, msg, wParam, lParam)


proc ehGrupoId(id: string): bool = id.endsWith("@g.us")

proc definirVolumeStatus(vol: int): int =
  let v = definirVolumeReproducao(vol)
  mpvDefinirVolume(v)
  if videoWebNoStatus(): definirVolumeVideoWebStatus(v)
  if hwndTrackVolumeStatus != 0:
    discard SendMessageW(hwndTrackVolumeStatus, TBM_SETPOS_STATUS, 1, v.LPARAM)
  v

proc ajustarVolumeComFala(delta: int): int =
  result = definirVolumeStatus(volumeReproducao + delta)
  falar(t("Volume ", "Volume ", "Volumen ") & $result & "%")

proc statusJanelaAberta*(): bool = hwndJanelaStatus != 0 and IsWindowVisible(hwndJanelaStatus) != 0

proc fecharJanelaStatus*() =
  if hwndJanelaStatus != 0: discard DestroyWindow(hwndJanelaStatus)

proc statusItemEmFoco(itemOut: var ItemStatusUi): bool =
  if statusGrupoAtual >= 0 and statusGrupoAtual < gruposStatus.len and
     statusIdxAtual >= 0 and statusIdxAtual < gruposStatus[statusGrupoAtual].indices.len:
    let ix = gruposStatus[statusGrupoAtual].indices[statusIdxAtual]
    if ix >= 0 and ix < itensStatus.len:
      itemOut = itensStatus[ix]
      return true
  if hwndListaStatus != 0:
    let sel = SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int
    if sel >= 0 and sel < gruposStatus.len and gruposStatus[sel].indices.len > 0:
      let ix = gruposStatus[sel].indices[0]
      if ix >= 0 and ix < itensStatus.len:
        itemOut = itensStatus[ix]
        return true
  false

proc meuStatusAtivo(): bool =
  var it: ItemStatusUi
  statusItemEmFoco(it) and it.fromMe

proc definirControlesBarraRespStatus(visivel: bool) =
  let flag: WINBOOL = if visivel: TRUE else: FALSE
  let cmdShow: int32 = if visivel: SW_SHOW.int32 else: SW_HIDE.int32
  for h in [hwndLblRespStatus, hwndEditRespStatus, hwndBtnRespEmojisStatus,
            hwndBtnRespVozStatus, hwndBtnRespReprodStatus,
            hwndBtnRespEnviarStatus, hwndBtnRespCancelarStatus]:
    if h != 0:
      discard EnableWindow(h, flag)
      discard ShowWindow(h, cmdShow)

proc atualizarBotaoReprodStatus() =
  if hwndBtnRespReprodStatus == 0 or statusVozEstado != 2: return
  let rot =
    if tocando and msgIdTocandoAtual == "previa_status":
      if pausado: t("Continuar", "Resume", "Continuar") else: t("Pausar", "Pause", "Pausar")
    else:
      t("Reproduzir gravação", "Play recording", "Reproducir grabación")
  if getWinText(hwndBtnRespReprodStatus) != rot:
    setWinText(hwndBtnRespReprodStatus, rot)

proc atualizarControlesVozStatus() =
  if not statusRespAberta: return
  let rotVoz = if statusVozEstado == 1: t("Parar gravação", "Stop recording", "Detener grabación")
               else: t("Mensagem de voz", "Voice message", "Mensaje de voz")
  if hwndBtnRespVozStatus != 0 and getWinText(hwndBtnRespVozStatus) != rotVoz:
    setWinText(hwndBtnRespVozStatus, rotVoz)
  let rotCanc = if statusVozEstado == 0: t("Cancelar", "Cancel", "Cancelar") else: t("Descartar", "Discard", "Descartar")
  if hwndBtnRespCancelarStatus != 0 and getWinText(hwndBtnRespCancelarStatus) != rotCanc:
    setWinText(hwndBtnRespCancelarStatus, rotCanc)
  let lbl =
    case statusVozEstado
    of 1: t("Gravando", "Recording", "Grabando")
    of 2: t("Gravação pronta", "Recording ready", "Grabación lista")
    else: t("Resposta", "Reply", "Respuesta")
  if hwndLblRespStatus != 0 and getWinText(hwndLblRespStatus) != lbl:
    setWinText(hwndLblRespStatus, lbl)
  let showText = statusVozEstado == 0
  let showVoz = statusVozEstado in {0, 1}
  let showReprod = statusVozEstado == 2
  let temResposta =
    statusVozEstado == 2 or
    (hwndEditRespStatus != 0 and getWinText(hwndEditRespStatus).strip().len > 0)
  let showEnviar = temResposta and statusVozEstado in {0, 2}
  for par in [(hwndLblRespStatus, true), (hwndEditRespStatus, showText),
              (hwndBtnRespEmojisStatus, showText),
              (hwndBtnRespVozStatus, showVoz), (hwndBtnRespReprodStatus, showReprod),
              (hwndBtnRespEnviarStatus, showEnviar), (hwndBtnRespCancelarStatus, true)]:
    if par[0] != 0:
      discard EnableWindow(par[0], if par[1]: TRUE else: FALSE)
      discard ShowWindow(par[0], if par[1]: SW_SHOW.int32 else: SW_HIDE.int32)
  if GetFocus() == hwndBtnRespEnviarStatus and not showEnviar and hwndEditRespStatus != 0:
    discard SetFocus(hwndEditRespStatus)
  atualizarBotaoReprodStatus()
  if hwndJanelaStatus != 0: posicionarControlesStatus(hwndJanelaStatus)

proc descartarVozStatus(atualizarUi: bool = true) =
  if statusVozEstado == 0 and statusVozArq.len == 0: return
  if tocando and msgIdTocandoAtual == "previa_status": pararReproducao()
  if gravando: discard pararGravacao(false)
  if statusVozArq.len > 0:
    try: removeFile(statusVozArq)
    except Exception: discard
  statusVozArq = ""
  statusVozEstado = 0
  if atualizarUi and statusRespAberta:
    atualizarControlesVozStatus()

proc retomarPlaybackPosResposta() =
  if statusPausadoParaResposta:
    statusPausadoParaResposta = false
    if videoWebNoStatus():
      if estadoVideoWeb() == vwPausado:
        alternarVideoWeb()
        atualizarBotoesPlayerStatus()
    elif playerPodePausar() and playerStatusPausado():
      discard definirPausaPlayerStatus(false, anunciar = false)
      atualizarBotoesPlayerStatus()

proc pausarPlaybackParaResposta() =
  if videoWebNoStatus():
    if estadoVideoWeb() == vwTocando:
      alternarVideoWeb()
      statusPausadoParaResposta = true
      atualizarBotoesPlayerStatus()
  elif playerPodePausar() and not playerStatusPausado() and
     definirPausaPlayerStatus(true, anunciar = false):
    statusPausadoParaResposta = true
    atualizarBotoesPlayerStatus()

proc fecharBarraRespostaStatus(restaurarFoco: bool, retomarPlayback: bool = true) =
  descartarVozStatus(atualizarUi = false)
  let estavaAberta = statusRespAberta
  statusRespAberta = false
  definirControlesBarraRespStatus(false)
  if hwndEditRespStatus != 0: setWinText(hwndEditRespStatus, "")
  if estavaAberta:
    posicionarControlesStatus(hwndJanelaStatus)
    if restaurarFoco:
      if hwndCanvasStatus != 0 and IsWindowVisible(hwndCanvasStatus) != 0:
        discard SetFocus(hwndCanvasStatus)
      elif hwndBtnStatusResponder != 0 and IsWindowVisible(hwndBtnStatusResponder) != 0:
        discard SetFocus(hwndBtnStatusResponder)
      falar(t("Resposta cancelada.", "Reply canceled.", "Respuesta cancelada."))
  if retomarPlayback:
    retomarPlaybackPosResposta()
  else:
    statusPausadoParaResposta = false

proc abrirBarraRespostaStatus(focarTexto: bool = true) =
  var it: ItemStatusUi
  if statusGrupoAtual < 0 or not statusItemEmFoco(it) or it.fromMe or it.messageId.len == 0:
    return
  pausarPlaybackParaResposta()
  statusRespAberta = true
  if hwndEditRespStatus != 0: setWinText(hwndEditRespStatus, "")
  atualizarControlesVozStatus()
  if focarTexto:
    if hwndEditRespStatus != 0: discard SetFocus(hwndEditRespStatus)
    if not leitorDeTelaAtivo() and not nvdaAtivo():
      falar(t("Resposta.", "Reply.", "Respuesta."))

proc abrirSeletorEmojisStatus() =
  abrirSeletorEmojisParaEdit(hwndJanelaStatus, hFonteChat, hwndEditRespStatus)

proc finalizarBarraRespostaEnvio(restaurarFocoCanvas: bool = true) =
  statusRespAberta = false
  definirControlesBarraRespStatus(false)
  if hwndEditRespStatus != 0: setWinText(hwndEditRespStatus, "")
  posicionarControlesStatus(hwndJanelaStatus)
  if restaurarFocoCanvas and hwndCanvasStatus != 0 and IsWindowVisible(hwndCanvasStatus) != 0:
    discard SetFocus(hwndCanvasStatus)
  retomarPlaybackPosResposta()

proc enviarVozStatusRevisada() =
  var it: ItemStatusUi
  if statusVozEstado != 2 or statusVozArq.len == 0 or
     statusGrupoAtual < 0 or not statusItemEmFoco(it) or it.fromMe or it.messageId.len == 0:
    return
  let arq = statusVozArq
  if tocando and msgIdTocandoAtual == "previa_status": pararReproducao()
  statusVozArq = ""
  statusVozEstado = 0
  statusRespondendoId = it.messageId
  responderStatusVoz(it.chatId, it.messageId, arq)
  finalizarBarraRespostaEnvio()

proc reproduzirPreviaStatus() =
  if statusVozEstado != 2 or statusVozArq.len == 0: return
  if tocando and msgIdTocandoAtual == "previa_status":
    if pausado: discard retomarReproducao()
    else: discard pausarReproducao()
    atualizarBotaoReprodStatus()
    return
  filaAudios.setLen(0)
  indiceFilaAtual = -1
  velocidadeAtual = 1.0
  msgIdAguardandoDownload = ""
  var erro = ""
  if not tocarArquivoLocal(statusVozArq, "previa_status", erro):
    falar(t("Erro ao reproduzir: ", "Couldn't play: ", "Error al reproducir: ") & erro)
  atualizarBotaoReprodStatus()

proc iniciarGravacaoStatusInterno() =
  if estadoVoz != 0: descartarVoz(false, false)
  if not statusRespAberta: abrirBarraRespostaStatus(focarTexto = false)
  else: pausarPlaybackParaResposta()
  if iniciarGravacao():
    statusVozEstado = 1
    atualizarControlesVozStatus()
    if hwndBtnRespVozStatus != 0: discard SetFocus(hwndBtnRespVozStatus)

proc alternarGravacaoStatus() =
  var it: ItemStatusUi
  if statusGrupoAtual < 0 or not statusItemEmFoco(it) or it.fromMe or it.messageId.len == 0:
    return
  if statusVozEstado == 0:
    iniciarGravacaoStatusInterno()
  elif statusVozEstado == 1:
    let arq = pararGravacao(true)
    if arq.len > 0:
      statusVozArq = arq
      statusVozEstado = 2
      atualizarControlesVozStatus()
      if hwndBtnRespReprodStatus != 0: discard SetFocus(hwndBtnRespReprodStatus)
    else:
      statusVozEstado = 0
      atualizarControlesVozStatus()
      falar(t("Gravação muito curta. Descartada.", "Recording too short. Discarded.", "Grabación demasiado corta. Descartada."))
      if hwndBtnRespVozStatus != 0: discard SetFocus(hwndBtnRespVozStatus)

proc atalhoGravacaoStatus() =
  ## Ctrl+R no Status: inicia gravação; se já está gravando ou pronta, envia imediatamente.
  var it: ItemStatusUi
  if statusGrupoAtual < 0 or not statusItemEmFoco(it) or it.fromMe or it.messageId.len == 0:
    return
  case statusVozEstado
  of 0:
    iniciarGravacaoStatusInterno()
  of 1:
    let arq = pararGravacao(true)
    if arq.len > 0:
      statusVozArq = arq
      statusVozEstado = 2
      enviarVozStatusRevisada()
    else:
      statusVozEstado = 0
      atualizarControlesVozStatus()
      falar(t("Gravação muito curta. Descartada.", "Recording too short. Discarded.", "Grabación demasiado corta. Descartada."))
  else:
    enviarVozStatusRevisada()

proc cancelarOuDescartarRespostaStatus() =
  if statusVozEstado != 0:
    let estavaGravando = statusVozEstado == 1
    descartarVozStatus(atualizarUi = true)
    if hwndEditRespStatus != 0 and IsWindowVisible(hwndEditRespStatus) != 0:
      discard SetFocus(hwndEditRespStatus)
    falar(if estavaGravando: t("Cancelado.", "Canceled.", "Cancelado.") else: t("Gravação descartada.", "Recording discarded.", "Grabación descartada."))
  else:
    fecharBarraRespostaStatus(true)

proc enviarRespostaStatusAtual() =
  if statusVozEstado == 2:
    enviarVozStatusRevisada()
    return
  if statusVozEstado == 1:
    atalhoGravacaoStatus()
    return
  var it: ItemStatusUi
  if statusGrupoAtual < 0 or not statusItemEmFoco(it) or it.fromMe or it.messageId.len == 0:
    falar(t("Nenhum status válido para responder.", "No valid status to reply to.", "Ningún estado válido para responder."))
    return
  let txt = if hwndEditRespStatus != 0: getWinText(hwndEditRespStatus).strip() else: ""
  if txt.len == 0:
    falar(t("Digite a resposta primeiro.", "Type the reply first.", "Escribe la respuesta primero."))
    if hwndEditRespStatus != 0: discard SetFocus(hwndEditRespStatus)
    return
  statusRespondendoId = it.messageId
  responderStatus(it.chatId, it.messageId, txt)
  finalizarBarraRespostaEnvio()

proc reagirStatusAtualCom(emoji: string) =
  var it: ItemStatusUi
  if statusGrupoAtual < 0 or not statusItemEmFoco(it) or it.messageId.len == 0:
    falar(t("Abra um status para reagir.", "Open a status to react.", "Abre un estado para reaccionar."))
    return
  if it.fromMe:
    falar(t("Você só pode reagir aos status de outros contatos.", "You can only react to other people's status.", "Solo puedes reaccionar a los estados de otros contactos."))
    return
  let previa = if it.texto.strip().len > 0: it.texto.strip() else: "[" & it.tipo & "]"
  reagirStatus(it.chatId, it.messageId, emoji, it.contato, previa, kind = "quick")
  falar(emoji)

proc alternarCurtirStatusAtual() =
  var it: ItemStatusUi
  if statusGrupoAtual < 0 or not statusItemEmFoco(it) or it.messageId.len == 0:
    falar(t("Abra um status para curtir.", "Open a status to like.", "Abre un estado para dar me gusta."))
    return
  if it.fromMe:
    falar(t("Você só pode curtir os status de outros contatos.", "You can only like other people's status.", "Solo puedes dar me gusta a los estados de otros contactos."))
    return
  let prevLike = it.reacaoMinha
  let remover = prevLike in ["❤️", "❤", "💚", "🩷"]
  let emojiFinal = if remover: "" else: "❤️"
  statusCurtidaPrev[it.messageId] = prevLike
  for item in itensStatus.mitems:
    if item.messageId == it.messageId:
      item.reacaoMinha = emojiFinal
      break
  atualizarReacaoItemAtualPlayer(it.messageId, emojiFinal)
  atualizarBotoesPlayerStatus()
  let previa = if it.texto.strip().len > 0: it.texto.strip() else: "[" & it.tipo & "]"
  reagirStatus(it.chatId, it.messageId, emojiFinal, it.contato, previa, kind = "like")
  falar(if remover: t("Curtida removida.", "Like removed.", "Me gusta quitado.") else: t("Curtido ❤️", "Liked ❤️", "Te gusta ❤️"))

proc processarMensagemStatus*(msg: ptr MSG): bool =
  if hwndJanelaStatus == 0: return false
  let foco = GetFocus()
  let naCaixaTexto = hwndEditTextoStatus != 0 and foco == hwndEditTextoStatus
  let naCaixaResp = hwndEditRespStatus != 0 and foco == hwndEditRespStatus
  let ctrlOn = (GetKeyState(VK_CONTROL) and 0x8000) != 0
  let shiftOn = (GetKeyState(VK_SHIFT) and 0x8000) != 0
  let altOn = (GetKeyState(VK_MENU) and 0x8000) != 0

  if msg.message in [WM_CHAR.UINT, WM_SYSCHAR.UINT]:
    if altOn and (msg.wParam == ord('r').WPARAM or msg.wParam == ord('R').WPARAM or
                  msg.wParam == ord('v').WPARAM or msg.wParam == ord('V').WPARAM):
      return true
    if naCaixaResp and msg.message == WM_CHAR and msg.wParam == VK_RETURN.WPARAM and not shiftOn:
      return true
    if not naCaixaResp and not statusRespAberta and not ctrlOn and not altOn and not shiftOn and
       statusGrupoAtual >= 0 and not meuStatusAtivo() and
       (msg.wParam in ord('1').WPARAM .. ord('8').WPARAM or
        msg.wParam == ord('r').WPARAM or msg.wParam == ord('R').WPARAM or
        msg.wParam == ord('l').WPARAM or msg.wParam == ord('L').WPARAM or
        (msg.wParam == VK_RETURN.WPARAM and foco != hwndListaStatus and
         foco notin [hwndBtnStatusAnterior, hwndBtnStatusPausar,
                     hwndBtnStatusProximo, hwndBtnStatusVistos, hwndBtnStatusExcluir,
                     hwndBtnStatusResponder, hwndBtnStatusCurtir, hwndFecharStatus])):
      return true
    return IsDialogMessage(hwndJanelaStatus, msg) != 0

  if msg.message in [WM_KEYDOWN.UINT, WM_SYSKEYDOWN.UINT]:
    let rep = (msg.lParam and (1 shl 30)) != 0
    if msg.wParam == VK_ESCAPE:
      if statusVozEstado != 0:
        cancelarOuDescartarRespostaStatus()
      elif statusRespAberta:
        fecharBarraRespostaStatus(true)
      else:
        fecharJanelaStatus()
      return true
    if statusVozEstado == 1 and msg.wParam == VK_SPACE and not ctrlOn and not altOn:
      if not rep: discard alternarPausaGravacao()
      return true
    if naCaixaResp:
      if msg.wParam == VK_RETURN and not shiftOn and not ctrlOn and not altOn:
        if not rep: enviarRespostaStatusAtual()
        return true
      if msg.wParam == ord('A').WPARAM and ctrlOn and not altOn and not shiftOn:
        discard SendMessageW(hwndEditRespStatus, EM_SETSEL, 0, -1)
        return true
      if not (msg.wParam == ord('R').WPARAM and ctrlOn and not altOn and not shiftOn) and
         msg.wParam != VK_TAB:
        return false
    if msg.wParam in [VK_RETURN.WPARAM, VK_SPACE.WPARAM] and not rep and not ctrlOn and not altOn and
       foco in [hwndBtnStatusAnterior, hwndBtnStatusPausar,
                hwndBtnStatusProximo, hwndBtnStatusVistos, hwndBtnStatusExcluir,
                hwndBtnStatusResponder, hwndBtnStatusCurtir, hwndBtnRespEmojisStatus, hwndBtnRespVozStatus,
                hwndBtnRespReprodStatus, hwndBtnRespEnviarStatus, hwndBtnRespCancelarStatus,
                hwndFecharStatus]:
      discard SendMessageW(foco, BM_CLICK, 0, 0)
      return true
    if msg.wParam == VK_DELETE.WPARAM and not rep and not ctrlOn and not altOn and not shiftOn and
       not naCaixaTexto and meuStatusAtivo():
      excluirMeuStatusAtual()
      return true
    if altOn and not ctrlOn and not shiftOn:
      if msg.wParam == ord('R').WPARAM and not rep and not meuStatusAtivo():
        if statusGrupoAtual < 0:
          falar(t("Reproduza o status de um contato para reagir.", "Play someone's status to react.", "Reproduce el estado de un contacto para reaccionar."))
        else:
          let focoAnt = foco
          var emojiEsc = ""
          let escolheu = escolherReacaoRapida(hwndJanelaStatus, true, emojiEsc)
          if focoAnt != 0 and IsWindow(focoAnt) != 0 and IsWindowVisible(focoAnt) != 0:
            discard SetFocus(focoAnt)
          if escolheu:
            reagirStatusAtualCom(emojiEsc)
        return true
      if msg.wParam == ord('V').WPARAM and not rep and meuStatusAtivo():
        consultarQuemViuStatusAtual()
        return true
    if msg.wParam == VK_TAB.WPARAM and not ctrlOn and not altOn:
      let focoAtual =
        if hwndCanvasStatus != 0 and GetParent(foco) == hwndCanvasStatus: hwndCanvasStatus
        else: foco
      var visiveis: seq[HWND]
      let ordem =
        if meuStatusAtivo():
          @[
            hwndBtnStatusVistos,
            hwndBtnStatusExcluir,
            hwndBtnStatusAnterior,
            hwndBtnStatusProximo,
            hwndFecharStatus,
            hwndListaStatus,
            hwndCanvasStatus,
            hwndEditTextoStatus,
            hwndBtnStatusPausar,
            hwndTrackVolumeStatus
          ]
        else:
          @[
            hwndListaStatus,
            hwndCanvasStatus,
            hwndEditTextoStatus,
            hwndEditRespStatus,
            hwndBtnRespEmojisStatus,
            hwndBtnRespVozStatus,
            hwndBtnRespReprodStatus,
            hwndBtnRespEnviarStatus,
            hwndBtnRespCancelarStatus,
            hwndBtnStatusResponder,
            hwndBtnStatusCurtir,
            hwndBtnStatusAnterior,
            hwndBtnStatusPausar,
            hwndBtnStatusProximo,
            hwndTrackVolumeStatus,
            hwndFecharStatus
          ]
      for h in ordem:
        if h != 0 and IsWindowVisible(h) != 0 and IsWindowEnabled(h) != 0:
          visiveis.add h
      if visiveis.len > 0:
        let pos = visiveis.find(focoAtual)
        let prox =
          if pos < 0: 0
          elif shiftOn: (pos - 1 + visiveis.len) mod visiveis.len
          else: (pos + 1) mod visiveis.len
        discard SetFocus(visiveis[prox])
      return true
    if ctrlOn and not altOn:
      if msg.wParam == ord('A').WPARAM and not shiftOn and naCaixaTexto:
        discard SendMessageW(hwndEditTextoStatus, EM_SETSEL, 0, -1)
        return true
      if msg.wParam == ord('R').WPARAM and not shiftOn and not rep and not meuStatusAtivo() and statusGrupoAtual >= 0:
        atalhoGravacaoStatus()
        return true
      if msg.wParam == VK_RIGHT.WPARAM and not naCaixaTexto:
        avancarStatus()
        return true
      if msg.wParam == VK_LEFT.WPARAM and not naCaixaTexto:
        voltarStatus()
        return true
    elif not altOn and not shiftOn and not statusRespAberta and statusGrupoAtual >= 0 and not meuStatusAtivo():
      let k = msg.wParam.int
      if k == ord('L') and not naCaixaTexto:
        if not rep: alternarCurtirStatusAtual()
        return true
      let dig =
        if k >= ord('1') and k <= ord('8'): k - ord('1')
        elif k >= VK_NUMPAD1 and k <= VK_NUMPAD8: k - VK_NUMPAD1
        else: -1
      if dig >= 0 and dig < REACOES_STATUS.len:
        if not rep: reagirStatusAtualCom(REACOES_STATUS[dig])
        return true
    if not altOn:
      if msg.wParam in [VK_RIGHT.WPARAM, VK_LEFT.WPARAM] and
         (foco == hwndCanvasStatus or ((playerTemMidiaTemporal() or videoWebNoStatus()) and foco == hwndListaStatus)):
        if videoWebNoStatus():
          saltarVideoWebStatus(if msg.wParam == VK_RIGHT.WPARAM: 5 else: -5)
        elif playerTemMidiaTemporal():
          discard buscarPlayerStatus(if msg.wParam == VK_RIGHT.WPARAM: 5.0 else: -5.0)
        return true
      if msg.wParam == ord('T').WPARAM and not shiftOn and not ctrlOn and not naCaixaTexto and not statusRespAberta and
         videoWebNoStatus() and (foco == hwndCanvasStatus or foco == hwndListaStatus):
        if not rep: falarTempoVideoWebStatus()
        return true
      if not shiftOn and msg.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM] and foco == hwndCanvasStatus:
        if playerTemMidiaTemporal() or videoWebNoStatus():
          discard ajustarVolumeComFala(if msg.wParam == VK_UP.WPARAM: 5 else: -5)
        return true
      if msg.wParam == VK_RETURN and not shiftOn and not ctrlOn and not altOn and not rep and
         not statusRespAberta and statusGrupoAtual >= 0 and not meuStatusAtivo() and
         foco != hwndListaStatus:
        abrirBarraRespostaStatus()
        return true
      if not naCaixaTexto and msg.wParam == VK_SPACE.WPARAM and
         foco notin [hwndBtnStatusAnterior, hwndBtnStatusProximo,
                     hwndBtnStatusVistos, hwndBtnStatusExcluir, hwndBtnStatusResponder, hwndFecharStatus]:
        alternarPausaStatus()
        return true
      if msg.wParam == ord('R').WPARAM and not shiftOn and not rep:
        if statusGrupoAtual >= 0 and not meuStatusAtivo() and not statusRespAberta:
          abrirBarraRespostaStatus()
        else:
          repetirLeituraStatus()
        return true
      if not naCaixaTexto and msg.wParam == ord('L').WPARAM:
        repetirLeituraStatus()
        return true
      if not naCaixaTexto:
        if msg.wParam in [VK_PRIOR.WPARAM, ord('P').WPARAM]:
          voltarStatus()
          return true
        if msg.wParam in [VK_NEXT.WPARAM, ord('N').WPARAM]:
          avancarStatus()
          return true
  IsDialogMessage(hwndJanelaStatus, msg) != 0

proc statusEstaTocando*(): bool = statusJanelaAberta() and statusGrupoAtual >= 0 and tocando

proc normalizarTextoCaixaWindows(s: string): string =
  s.replace("\r\n", "\n").replace("\r", "\n").replace("\n", "\r\n")

proc atualizarCaixaTextoStatus() =
  ## Exibe caixa de leitura (EDIT somente leitura) somente quando o Status tiver texto ou legenda.
  if hwndEditTextoStatus == 0: return
  let texto = normalizarTextoCaixaWindows(textoCaixaStatusAtual()).strip()
  let temTexto = texto.len > 0
  if temTexto:
    if getWinText(hwndEditTextoStatus) != texto:
      setWinText(hwndEditTextoStatus, texto)
      discard SendMessageW(hwndEditTextoStatus, EM_SETSEL, 0, 0)
    discard EnableWindow(hwndEditTextoStatus, TRUE)
    if hwndLblTextoStatus != 0 and IsWindowVisible(hwndLblTextoStatus) == 0:
      discard ShowWindow(hwndLblTextoStatus, SW_SHOW)
    if IsWindowVisible(hwndEditTextoStatus) == 0:
      discard ShowWindow(hwndEditTextoStatus, SW_SHOW)
      posicionarControlesStatus(hwndJanelaStatus)
  else:
    if GetFocus() == hwndEditTextoStatus and hwndCanvasStatus != 0:
      discard SetFocus(hwndCanvasStatus)
    if getWinText(hwndEditTextoStatus).len > 0:
      setWinText(hwndEditTextoStatus, "")
    discard EnableWindow(hwndEditTextoStatus, FALSE)
    if hwndLblTextoStatus != 0 and IsWindowVisible(hwndLblTextoStatus) != 0:
      discard ShowWindow(hwndLblTextoStatus, SW_HIDE)
    if IsWindowVisible(hwndEditTextoStatus) != 0:
      discard ShowWindow(hwndEditTextoStatus, SW_HIDE)
      posicionarControlesStatus(hwndJanelaStatus)

proc atualizarBotoesPlayerStatus*() =
  # Os botões permanecem sempre habilitados para continuarem alcançáveis por Tab/setas.
  if hwndBtnStatusPausar != 0:
    let tocandoAgora =
      if videoWebNoStatus(): estadoVideoWeb() in {vwCarregando, vwTocando}
      else: playerPodePausar() and not playerStatusPausado()
    let rot = if tocandoAgora: t("Pausar", "Pause", "Pausar")
              else: t("Reproduzir", "Play", "Reproducir")
    setWinText(hwndBtnStatusPausar, rot)
  let meu = meuStatusAtivo()
  var itAtivo: ItemStatusUi
  let temTerceiro = statusGrupoAtual >= 0 and statusItemEmFoco(itAtivo) and not itAtivo.fromMe
  for b in [hwndBtnStatusVistos, hwndBtnStatusExcluir]:
    if b != 0:
      discard EnableWindow(b, if meu: TRUE else: FALSE)
      discard ShowWindow(b, if meu: SW_SHOW else: SW_HIDE)
  if hwndBtnStatusResponder != 0:
    discard EnableWindow(hwndBtnStatusResponder, if temTerceiro: TRUE else: FALSE)
    discard ShowWindow(hwndBtnStatusResponder, if temTerceiro: SW_SHOW else: SW_HIDE)
  if hwndBtnStatusCurtir != 0:
    let curtido = temTerceiro and itAtivo.reacaoMinha in ["❤️", "❤", "💚", "🩷"]
    setWinText(hwndBtnStatusCurtir, if curtido: t("Curtido ❤️", "Liked ❤️", "Te gusta ❤️") else: t("Curtir ❤️", "Like ❤️", "Me gusta ❤️"))
    discard EnableWindow(hwndBtnStatusCurtir, if temTerceiro: TRUE else: FALSE)
    discard ShowWindow(hwndBtnStatusCurtir, if temTerceiro: SW_SHOW else: SW_HIDE)
  if not temTerceiro and statusRespAberta:
    fecharBarraRespostaStatus(false)
  atualizarCaixaTextoStatus()
  darTeclasStatus()

proc atualizarTextoReproduzir() =
  ## Seleção da lista mudou: o botão único Reproduzir/Pausar acompanha.
  atualizarBotoesPlayerStatus()

proc atualizarDetalheStatus() =
  let grupoIx = SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int
  if grupoIx != statusGrupoAtual or gruposStatus.len == 0: pararVideoWebStatus()   # o resumo toma o quadro
  atualizarTextoReproduzir()
  if gruposStatus.len == 0:
    exibirResumoStatus(t("Nenhum status disponível.", "No status available.", "Ningún estado disponible."))
    return
  if grupoIx < 0 or grupoIx >= gruposStatus.len:
    exibirResumoStatus(t("Selecione um contato na lista.", "Select a contact in the list.", "Selecciona un contacto de la lista."))
    return
  if grupoIx == statusGrupoAtual: return   # já está sendo reproduzido; não sobrescreve o player
  let grupo = gruposStatus[grupoIx]
  let naoVistos = naoVistosDoGrupo(grupo, itensStatus)
  let lidas = grupo.indices.len - naoVistos
  var texto = grupo.contato & " — " &
    (if naoVistos > 0:
       $naoVistos & (if naoVistos == 1: t(" não lida", " unread", " no leída") else: t(" não lidas", " unread", " no leídas")) &
       (if lidas > 0: ", " & $lidas & (if lidas == 1: t(" lida", " read", " leída") else: t(" lidas", " read", " leídas")) else: "")
     else:
       $grupo.indices.len & (if grupo.indices.len == 1: t(" lida", " read", " leída") else: t(" lidas", " read", " leídas"))) & "\r\n\r\n"
  for statusIx in grupo.indices:
    let item = itensStatus[statusIx]
    let visTxt =
      if grupo.fromMe:
        (if item.viewCount == 1: t(" — 1 visualização", " — 1 view", " — 1 visualización")
         elif item.viewCount > 1: " — " & $item.viewCount & t(" visualizações", " views", " visualizaciones")
         else: "")
      elif item.visto: t(" (lida)", " (read)", " (leída)")
      else: ""
    texto.add (if item.horario.len > 0: item.horario & " — " else: "") & rotuloTipoStatus(item.tipo) & visTxt & "\r\n"
  texto.add t("\r\nPressione Enter, ou use o botão Reproduzir Status, para tocar os Status desta pessoa.", "\r\nPress Enter, or use the Play status button, to play this person's status.", "\r\nPulsa Enter, o usa el botón Reproducir estado, para ver los estados de esta persona.")
  exibirResumoStatus(texto)

proc agruparStatus(itens: seq[ItemStatusUi]): seq[GrupoStatusUi]
proc renderizarListaStatus(selecionarPrimeiro: bool, manterChatId: string = "", avisoVazio: string = "")
proc localizarStatusPosReagrupamento(msgIdAlvo, contatoAlvo: string)
proc chatIdGrupoAtivo(fallback = ""): string
proc capturarReproducaoAtiva(): tuple[ativa: bool, msgId, contato: string]
proc podarStatusExpiradosMemoria(): bool {.discardable.}
proc marcarStatusItemVisto(messageId: string)
proc marcarItemAtualVistoEReordenar()

proc acharGrupoPorChave(chave: string): int =
  let k = chave.toLowerAscii()
  for i, g in gruposStatus:
    if g.contato.toLowerAscii() == k:
      return i
  -1

proc primeiroIdxNaoVisto(g: GrupoStatusUi): int =
  for sIx, itemIx in g.indices:
    if itemIx >= 0 and itemIx < itensStatus.len and not itensStatus[itemIx].visto:
      return sIx
  0

proc proximoContatoNaoLidoNaFila(): tuple[posFila, grupoIx: int] =
  result = (-1, -1)
  if not statusGrupoVeioDeRecentes: return
  for p in (posFilaRecentesSessao + 1) ..< filaRecentesSessao.len:
    let gx = acharGrupoPorChave(filaRecentesSessao[p])
    if gx >= 0 and not gruposStatus[gx].fromMe and naoVistosDoGrupo(gruposStatus[gx], itensStatus) > 0:
      return (p, gx)
  for gx, g in gruposStatus:
    if not g.fromMe and naoVistosDoGrupo(g, itensStatus) > 0:
      let ch = g.contato.toLowerAscii()
      if ch notin filaRecentesSessao:
        filaRecentesSessao.add ch
        return (filaRecentesSessao.high, gx)

proc proximoItemStatusParaPrefetch(): tuple[chatId, messageId: string] =
  if statusGrupoAtual < 0 or statusGrupoAtual >= gruposStatus.len: return ("", "")
  let grupo = gruposStatus[statusGrupoAtual]
  if statusIdxAtual + 1 < grupo.indices.len:
    let it = itensStatus[grupo.indices[statusIdxAtual + 1]]
    if it.media: return (it.chatId, it.messageId)
  elif statusGrupoVeioDeRecentes:
    let prox = proximoContatoNaoLidoNaFila()
    if prox.grupoIx >= 0:
      let gProx = gruposStatus[prox.grupoIx]
      if gProx.indices.len > 0:
        let sIx = primeiroIdxNaoVisto(gProx)
        let it = itensStatus[gProx.indices[sIx]]
        if it.media: return (it.chatId, it.messageId)
  ("", "")

proc tocarStatusAtual(prefixoFala = "") =
  if statusGrupoAtual < 0 or statusGrupoAtual >= gruposStatus.len: return
  let grupo = gruposStatus[statusGrupoAtual]
  if statusIdxAtual < 0 or statusIdxAtual >= grupo.indices.len: return
  let item = itensStatus[grupo.indices[statusIdxAtual]]
  if item.t > 0 and item.t < int64(epochTime()) - DURACAO_STATUS_SEG:
    let contatoAlvo = grupo.contato.toLowerAscii()
    if podarStatusExpiradosMemoria():
      localizarStatusPosReagrupamento("", contatoAlvo)
      if statusGrupoAtual < 0 or statusGrupoAtual >= gruposStatus.len or
         gruposStatus[statusGrupoAtual].indices.len == 0:
        falar(t("Este status expirou.", "This status has expired.", "Este estado ha caducado."))
        fecharJanelaStatus()
        return
      if statusIdxAtual < 0 or statusIdxAtual >= gruposStatus[statusGrupoAtual].indices.len:
        statusIdxAtual = 0
      renderizarListaStatus(false, chatIdGrupoAtivo())
      tocarStatusAtual(prefixoFala)
      return
  let total = grupo.indices.len
  let prox = proximoItemStatusParaPrefetch()
  if hwndJanelaStatus != 0:
    setWinText(hwndJanelaStatus, t("Status de ", "Status from ", "Estado de ") & item.contato & " (" & $(statusIdxAtual + 1) & t(" de ", " of ", " de ") & $total & ")")
  let focoMudou = hwndCanvasStatus != 0 and GetFocus() != hwndCanvasStatus
  let caminhoCache =
    if item.media and item.messageId.len > 0:
      buscarCacheStatusWpp(item.messageId, pastaCacheStatus())
    else: ""
  fecharBarraRespostaStatus(false, retomarPlayback = false)
  pararVideoWebStatus()
  pararMidiaChat()   # um som por vez: a mensagem de áudio/vídeo da conversa para ao abrir um Status
  iniciarItemStatus(
    ItemPlayerStatus(
      contato: item.contato,
      chatId: item.chatId,
      tipo: item.tipo,
      texto: item.texto,
      horario: item.horario,
      messageId: item.messageId,
      media: item.media,
      jaVisto: item.visto or item.fromMe,
      fromMe: item.fromMe,
      viewCount: item.viewCount,
      curtidasCount: item.curtidasCount,
      reacaoMinha: item.reacaoMinha,
      corFundo: item.corFundo,
      corTexto: item.corTexto,
      indice: statusIdxAtual + 1,
      total: total
    ),
    prox.chatId,
    prox.messageId,
    baixarMidiaStatusWpp,
    prefixoFala,
    focoMudou,
    caminhoCache
  )
  iniciarVideoWebStatus(item)   # Status de texto com link de vídeo: toca sozinho
  atualizarBotoesPlayerStatus()

proc podarStatusExpiradosMemoria(): bool {.discardable.} =
  ## Remove imediatamente da UI qualquer Status cujo prazo de 24h acabou de vencer.
  if itensStatus.len == 0: return false
  let corte24h = int64(epochTime()) - DURACAO_STATUS_SEG
  var ativos: seq[ItemStatusUi]
  var mudou = false
  for it in itensStatus:
    if it.t > 0 and it.t < corte24h:
      mudou = true
      continue
    ativos.add it
  if mudou:
    itensStatus = ativos
    gruposStatus = agruparStatus(itensStatus)
  mudou

proc abrirStatusDoGrupo(grupoIx: int) =
  discard podarStatusExpiradosMemoria()
  if gruposStatus.len == 0:
    falar(t("Nenhum status disponível.", "No status available.", "Ningún estado disponible."))
    return
  if grupoIx < 0 or grupoIx >= gruposStatus.len:
    falar(t("Selecione um contato na lista antes de reproduzir.", "Select a contact in the list before playing.", "Selecciona un contacto de la lista antes de reproducir."))
    return
  let alvoContato = gruposStatus[grupoIx].contato.toLowerAscii()
  let alvoChatId =
    if gruposStatus[grupoIx].indices.len > 0: itensStatus[gruposStatus[grupoIx].indices[0]].chatId
    else: ""
  gruposStatus = agruparStatus(itensStatus)
  var novoIx = acharGrupoPorChave(alvoContato)
  if novoIx < 0: novoIx = min(grupoIx, gruposStatus.high)
  let gSel = gruposStatus[novoIx]
  filaRecentesSessao.setLen(0)
  posFilaRecentesSessao = -1
  statusGrupoVeioDeRecentes = not gSel.fromMe and naoVistosDoGrupo(gSel, itensStatus) > 0
  if statusGrupoVeioDeRecentes:
    for cg in gruposStatus:
      if not cg.fromMe and naoVistosDoGrupo(cg, itensStatus) > 0:
        filaRecentesSessao.add cg.contato.toLowerAscii()
    posFilaRecentesSessao = filaRecentesSessao.find(alvoContato)
    statusIdxAtual = primeiroIdxNaoVisto(gSel)
  else:
    statusIdxAtual = 0
  statusGrupoAtual = novoIx
  renderizarListaStatus(false, manterChatId = alvoChatId)
  tocarStatusAtual()

proc fimDosStatus() =
  pararVideoWebStatus()
  pararMidiaStatus()
  falar(t("Fim dos status.", "End of status.", "Fin de los estados."))
  fecharJanelaStatus()

proc avancarStatus*() =
  if statusGrupoAtual < 0 or statusGrupoAtual >= gruposStatus.len: return
  if statusIdxAtual + 1 < gruposStatus[statusGrupoAtual].indices.len:
    inc statusIdxAtual
    tocarStatusAtual()
  elif statusGrupoVeioDeRecentes:
    gruposStatus = agruparStatus(itensStatus)
    let prox = proximoContatoNaoLidoNaFila()
    if prox.grupoIx >= 0:
      posFilaRecentesSessao = prox.posFila
      statusGrupoAtual = prox.grupoIx
      statusIdxAtual = primeiroIdxNaoVisto(gruposStatus[prox.grupoIx])
      renderizarListaStatus(false, manterChatId = chatIdGrupoAtivo())
      tocarStatusAtual(t("Próximo contato: ", "Next contact: ", "Siguiente contacto: ") & gruposStatus[statusGrupoAtual].contato & ". ")
    else:
      fimDosStatus()
  else:
    fimDosStatus()

proc voltarStatus() =
  if statusGrupoAtual < 0:
    falar(t("Não há status anterior.", "There is no previous status.", "No hay un estado anterior."))
    return
  if statusIdxAtual > 0:
    dec statusIdxAtual
    tocarStatusAtual()
    return
  if statusGrupoVeioDeRecentes and posFilaRecentesSessao > 0:
    gruposStatus = agruparStatus(itensStatus)
    for p in countdown(posFilaRecentesSessao - 1, 0):
      let prevG = acharGrupoPorChave(filaRecentesSessao[p])
      if prevG >= 0 and gruposStatus[prevG].indices.len > 0:
        posFilaRecentesSessao = p
        statusGrupoAtual = prevG
        statusIdxAtual = gruposStatus[prevG].indices.high
        renderizarListaStatus(false, manterChatId = chatIdGrupoAtivo())
        tocarStatusAtual()
        return
  falar(t("Não há status anterior.", "There is no previous status.", "No hay un estado anterior."))

proc alternarPausaStatus() =
  ## Botão único Reproduzir/Pausar (e Espaço): contato da lista ainda não aberto = começa a tocar os
  ## Status dele; senão pausa ou retoma o que está tocando.
  let sel = if hwndListaStatus != 0: SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int else: -1
  if sel >= 0 and sel != statusGrupoAtual:
    abrirStatusDoGrupo(sel)
  elif statusGrupoAtual < 0:
    falar(t("Selecione um contato na lista de Status.", "Select a contact in the Status list.", "Selecciona un contacto de la lista de Estados."))
  elif videoWebNoStatus():
    alternarPausaVideoWebStatus()
  elif not alternarPausaPlayerStatus():
    falar(t("Este status não pode ser pausado.", "This status can't be paused.", "Este estado no se puede pausar."))
  atualizarBotoesPlayerStatus()

proc retomarStatusSeAguardandoConexao*() =
  if hwndJanelaStatus != 0 and statusGrupoAtual >= 0 and playerAguardandoConexao():
    tocarStatusAtual()

proc mostrarJanelaStatus(pai: HWND, focarLista = true) =
  if hwndJanelaStatus != 0:
    discard SetForegroundWindow(hwndJanelaStatus)
    return
  cbMarcarVisto = proc (chatId, messageId: string) =
    marcarStatusItemVisto(messageId)
    if chatId.len > 0 and messageId.len > 0:
      enviarComando(CMD_MARCAR_STATUS_VISTO, chatId & SEP_CAMPO & messageId)
  cbFimMidia = proc () = avancarStatus()
  cbEstadoMudou = proc () = atualizarBotoesPlayerStatus()

  let inst = GetModuleHandle(nil)
  let nomeClasse = "LiteZappStatusView"
  var wc = WNDCLASSW(lpfnWndProc: wndProcStatus, hInstance: inst,
    lpszClassName: nomeClasse, hCursor: LoadCursor(0, IDC_ARROW),
    hbrBackground: cast[HBRUSH](COLOR_WINDOW + 1))
  discard RegisterClassW(wc.addr)
  hwndJanelaStatus = CreateWindowExW(WS_EX_APPWINDOW or WS_EX_CONTROLPARENT, nomeClasse, t("Status do WhatsApp", "WhatsApp status", "Estados de WhatsApp"),
    WS_OVERLAPPEDWINDOW or WS_VISIBLE, CW_USEDEFAULT, CW_USEDEFAULT, 900, 620,
    pai, 0, inst, nil)
  if hwndJanelaStatus == 0: return
  hwndBarraStatus = CreateWindowExW(0, "msctls_progress32", "",
    WS_CHILD or PBS_MARQUEE_STATUS, 12, 12, 876, 22, hwndJanelaStatus, cast[HMENU](ID_STATUS_BARRA), inst, nil)
  hwndListaStatus = CreateWindowExW(WS_EX_CLIENTEDGE, "LISTBOX", "",
    WS_CHILD or WS_VISIBLE or WS_TABSTOP or WS_VSCROLL or LBS_NOTIFY or LBS_NOINTEGRALHEIGHT or LBS_WANTKEYBOARDINPUT,
    12, 12, 290, 540, hwndJanelaStatus, cast[HMENU](ID_STATUS_LISTA), inst, nil)
  definirNomeAcessivel(hwndBarraStatus, t("Carregando status", "Loading status", "Cargando estados"))
  definirNomeAcessivel(hwndListaStatus, t("Contatos com status", "Contacts with status", "Contactos con estado"))
  hwndCanvasStatus = criarCanvasStatus(hwndJanelaStatus, inst, 314, 12, 560, 440, ID_STATUS_DETALHE)
  # Saída do vídeo de link (WebView2): filha do quadro, sem WS_TABSTOP; o player a desabilita, então nunca
  # recebe foco nem teclas. Oculta; só aparece enquanto o vídeo de link de um Status de texto toca.
  if hwndCanvasStatus != 0:
    hwndPainelVideoStatus = CreateWindowExW(0, "STATIC", "",
      WS_CHILD or WS_CLIPSIBLINGS or WS_CLIPCHILDREN or SS_BLACKRECT, 0, 34, 1, 1, hwndCanvasStatus, 0, inst, nil)
  hwndLblTextoStatus = CreateWindowExW(0, "STATIC", t("Texto do status", "Status text", "Texto del estado"),
    WS_CHILD or SS_LEFT, 314, 356, 560, 18, hwndJanelaStatus, 0, inst, nil)
  hwndEditTextoStatus = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", "",
    WS_CHILD or WS_TABSTOP or WS_VSCROLL or ES_MULTILINE or ES_READONLY or ES_AUTOVSCROLL,
    314, 376, 560, 76, hwndJanelaStatus, cast[HMENU](ID_STATUS_TEXTO), inst, nil)
  discard EnableWindow(hwndEditTextoStatus, FALSE)
  hwndBtnStatusAnterior = CreateWindowExW(0, "BUTTON", t("Anterior", "Previous", "Anterior"),
    WS_CHILD or WS_VISIBLE or WS_TABSTOP, 314, 500, 110, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_ANTERIOR), inst, nil)
  hwndBtnStatusPausar = CreateWindowExW(0, "BUTTON", t("Reproduzir", "Play", "Reproducir"),
    WS_CHILD or WS_VISIBLE or WS_TABSTOP, 432, 500, 110, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_PAUSAR), inst, nil)
  hwndBtnStatusProximo = CreateWindowExW(0, "BUTTON", t("Próximo", "Next", "Siguiente"),
    WS_CHILD or WS_VISIBLE or WS_TABSTOP, 550, 500, 110, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_PROXIMO), inst, nil)
  hwndLblVolumeStatus = CreateWindowExW(0, "STATIC", t("Volume", "Volume", "Volumen"),
    WS_CHILD or WS_VISIBLE or SS_LEFT, 668, 505, 70, 20, hwndJanelaStatus, 0, inst, nil)
  hwndTrackVolumeStatus = CreateWindowExW(0, "msctls_trackbar32", "",
    WS_CHILD or WS_VISIBLE or WS_TABSTOP or TBS_HORZ_STATUS or TBS_AUTOTICKS_STATUS,
    742, 500, 130, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_VOLUME), inst, nil)
  discard SendMessageW(hwndTrackVolumeStatus, TBM_SETRANGE_STATUS, 1, (0'i32 or (100'i32 shl 16)).LPARAM)
  discard SendMessageW(hwndTrackVolumeStatus, TBM_SETPOS_STATUS, 1, volumeReproducao.LPARAM)
  desligarVisualStyles(hwndTrackVolumeStatus)
  hwndBtnStatusVistos = CreateWindowExW(0, "BUTTON", t("Ver quem viu", "See who viewed", "Ver quién lo vio"),
    WS_CHILD or WS_TABSTOP, 314, 564, 180, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_VISTOS), inst, nil)
  hwndBtnStatusExcluir = CreateWindowExW(0, "BUTTON", t("Excluir status", "Delete status", "Eliminar estado"),
    WS_CHILD or WS_TABSTOP, 502, 564, 160, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_EXCLUIR), inst, nil)
  hwndBtnStatusResponder = CreateWindowExW(0, "BUTTON", t("Responder", "Reply", "Responder"),
    WS_CHILD or WS_TABSTOP, 314, 564, 130, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_RESPONDER), inst, nil)
  hwndBtnStatusCurtir = CreateWindowExW(0, "BUTTON", t("Curtir ❤️", "Like ❤️", "Me gusta ❤️"),
    WS_CHILD or WS_TABSTOP, 452, 564, 130, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_CURTIR), inst, nil)
  hwndLblRespStatus = CreateWindowExW(0, "STATIC", t("Resposta", "Reply", "Respuesta"),
    WS_CHILD or SS_LEFT, 314, 370, 560, 18, hwndJanelaStatus, 0, inst, nil)
  hwndEditRespStatus = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", "",
    WS_CHILD or WS_TABSTOP or WS_VSCROLL or ES_MULTILINE or ES_AUTOVSCROLL or ES_WANTRETURN,
    314, 390, 560, 52, hwndJanelaStatus, cast[HMENU](ID_STATUS_RESP_EDIT), inst, nil)
  hwndBtnRespEmojisStatus = CreateWindowExW(0, "BUTTON", t("Emojis", "Emojis", "Emojis"),
    WS_CHILD or WS_TABSTOP, 314, 446, 90, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_RESP_EMOJIS), inst, nil)
  hwndBtnRespVozStatus = CreateWindowExW(0, "BUTTON", t("Mensagem de voz", "Voice message", "Mensaje de voz"),
    WS_CHILD or WS_TABSTOP, 412, 446, 140, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_RESP_VOZ), inst, nil)
  hwndBtnRespReprodStatus = CreateWindowExW(0, "BUTTON", t("Reproduzir gravação", "Play recording", "Reproducir grabación"),
    WS_CHILD or WS_TABSTOP, 314, 446, 160, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_RESP_REPROD), inst, nil)
  hwndBtnRespEnviarStatus = CreateWindowExW(0, "BUTTON", t("Enviar", "Send", "Enviar"),
    WS_CHILD or WS_TABSTOP, 560, 446, 96, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_RESP_ENVIAR), inst, nil)
  hwndBtnRespCancelarStatus = CreateWindowExW(0, "BUTTON", t("Cancelar", "Cancel", "Cancelar"),
    WS_CHILD or WS_TABSTOP, 664, 446, 96, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_RESP_CANCELAR), inst, nil)
  for h in [hwndLblRespStatus, hwndEditRespStatus, hwndBtnRespEmojisStatus,
            hwndBtnRespVozStatus, hwndBtnRespReprodStatus,
            hwndBtnRespEnviarStatus, hwndBtnRespCancelarStatus]:
    discard EnableWindow(h, FALSE)
  statusRespAberta = false
  statusPausadoParaResposta = false
  statusVozEstado = 0
  statusVozArq = ""
  hwndFecharStatus = CreateWindowExW(0, "BUTTON", t("Fechar", "Close", "Cerrar"),
    WS_CHILD or WS_VISIBLE or WS_TABSTOP,
    754, 564, 120, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_FECHAR), inst, nil)
  discard SendMessageW(hwndListaStatus, WM_SETFONT, cast[WPARAM](GetStockObject(DEFAULT_GUI_FONT)), TRUE)
  for h in [hwndLblTextoStatus, hwndEditTextoStatus, hwndBtnStatusAnterior,
            hwndBtnStatusPausar, hwndBtnStatusProximo, hwndBtnStatusVistos, hwndBtnStatusExcluir,
            hwndBtnStatusResponder, hwndBtnStatusCurtir, hwndLblRespStatus, hwndEditRespStatus,
            hwndBtnRespEmojisStatus, hwndBtnRespVozStatus, hwndBtnRespReprodStatus,
            hwndBtnRespEnviarStatus, hwndBtnRespCancelarStatus,
            hwndLblVolumeStatus, hwndFecharStatus]:
    discard SendMessageW(h, WM_SETFONT, cast[WPARAM](GetStockObject(DEFAULT_GUI_FONT)), TRUE)
  discard SendMessageW(hwndJanelaStatus, WM_SIZE, 0, 0)
  atualizarBotoesPlayerStatus()
  discard ShowWindow(hwndJanelaStatus, SW_SHOW)
  discard UpdateWindow(hwndJanelaStatus)
  if focarLista:
    discard SetFocus(hwndListaStatus)

proc mostrarCarregandoStatus(ligado: bool) =
  carregandoStatus = ligado
  if hwndBarraStatus != 0:
    discard SendMessageW(hwndBarraStatus, PBM_SETMARQUEE_STATUS, ligado.WPARAM, 30)
    discard ShowWindow(hwndBarraStatus, if ligado: SW_SHOW else: SW_HIDE)
  if ligado:
    if statusGrupoAtual < 0:
      exibirResumoStatus(t("Carregando status...", "Loading status...", "Cargando estados..."))
  else:
    atualizarBotoesPlayerStatus()

proc nomeDoContatoConhecido(chatId: string): string =
  ## Título da conversa com o contato na lista principal ("" se não houver conversa).
  let idx = chatIds.find(chatId)
  if idx >= 0 and idx < chatNomes.len: chatNomes[idx] else: ""

proc temLetra(s: string): bool =
  for c in s:
    if c.isAlphaAscii or ord(c) >= 0x80: return true

proc ehNomeDefinitivo(nome: string): bool =
  ## Nome de verdade (agenda, perfil): não é vazio, nem só o número, nem o genérico "Contato".
  nome.len > 0 and nome != NOME_AUTOR_GENERICO and temLetra(nome)

proc nomeAutorStatus(chatId, doServico: string): string =
  ## O nome vem resolvido pelo serviço a cada envio da lista (agenda > "telefone ~perfil" > número), e é refeito
  ## quando a agenda e os perfis chegam. O título da conversa só entra quando o serviço não sabe nada ("Contato")
  ## ou só tem o número e a conversa já tem nome.
  let n = doServico.strip()
  if ehNomeDefinitivo(n): return n
  let daLista = nomeDoContatoConhecido(chatId)
  if daLista.len > 0 and (n.len == 0 or n == NOME_AUTOR_GENERICO or temLetra(daLista)): return daLista
  if n.len > 0: n else: NOME_AUTOR_GENERICO

proc renderizarStatusNaListaConv(erroVazio: string = "")
proc textoContagemStatus(): string
proc abrirJanelaStatusComGrupo(pai: HWND, grupoIx: int)

proc redesenharListasStatus(rep: tuple[ativa: bool, msgId, contato: string]) =
  ## Depois de reagrupar: mantém o Status que estava tocando e atualiza a aba Status e a janela de Status.
  if rep.ativa: localizarStatusPosReagrupamento(rep.msgId, rep.contato)
  if abaStatusAtiva(): renderizarStatusNaListaConv()
  if hwndJanelaStatus != 0 and hwndListaStatus != 0:
    renderizarListaStatus(false, chatIdGrupoAtivo())

proc reaplicarNomesStatusPelaLista*() =
  ## A lista de conversas ganhou nomes (agenda sincronizada): os Status que ficaram só com o número ou "Contato"
  ## passam a mostrar o nome já, sem esperar o serviço mandar a lista de Status de novo (ele só manda quando
  ## algo muda do lado dele, e antes isso só se resolvia fechando e abrindo o app).
  var mudou = false
  for it in itensStatus.mitems:
    if it.fromMe or ehNomeDefinitivo(it.contato): continue
    let novo = nomeAutorStatus(it.chatId, it.contato)
    if novo != it.contato:
      it.contato = novo
      mudou = true
  if not mudou: return
  let rep = capturarReproducaoAtiva()
  gruposStatus = agruparStatus(itensStatus)
  redesenharListasStatus(rep)

proc iniciarSincronizacaoStatusAoConectar*() =
  ## Carrega Status diretamente da sessão ao conectar e mantém em memória com atualizações ao vivo.
  statusSincronizadoUmaVez = false
  ultimoErroStatusLista = ""
  itensStatus.setLen(0)
  gruposStatus.setLen(0)
  statusGruposVisiveis.setLen(0)
  if abaStatusAtiva():
    renderizarStatusNaListaConv()
  if not carregandoStatus:
    carregandoStatus = true
    enviarComando(CMD_LISTAR_STATUS)

proc abrirJanelaStatusComGrupo(pai: HWND, grupoIx: int) =
  ## Abre a janela de Status diretamente no contato escolhido da lista principal.
  let temGrupo = grupoIx >= 0 and grupoIx < gruposStatus.len
  mostrarJanelaStatus(pai, focarLista = not temGrupo)
  if hwndJanelaStatus == 0: return
  mostrarCarregandoStatus(carregandoStatus)
  renderizarListaStatus(false)
  if temGrupo:
    discard SendMessageW(hwndListaStatus, LB_SETCURSEL_STATUS, grupoIx.WPARAM, 0)
    discard SendMessageW(hwndListaStatus, LB_SETCARETINDEX, grupoIx.WPARAM, 0)
    abrirStatusDoGrupo(grupoIx)
  else:
    atualizarDetalheStatus()

proc analisarStatusPayload(payload: string, erro: var string): seq[ItemStatusUi] =
  result = @[]
  try:
    let resposta = parseJson(payload)
    if resposta{"status"}.getStr() != "success":
      erro = resposta{"message"}.getStr(t("Não foi possível carregar os Status.", "Could not load status.", "No se pudieron cargar los estados."))
    else:
      let itens = resposta{"response"}
      if not itens.isNil and itens.kind == JArray:
        for item in itens.getElems():
          let chatId = item{"chatId"}.getStr()
          let meu = item{"fromMe"}.getBool(false) or ehConversaPropria(chatId)
          let messageId = item{"messageId"}.getStr()
          # "visto" vem de duas fontes: o que o próprio WhatsApp Web devolver (melhor esforço,
          # pode não existir em toda versão) OU o que o LiteZapp já confirmou e guardou em
          # disco (garantido, sobrevive a reiniciar o app).
          let rawReac = item{"myReaction"}.getStr("")
          let curtidaMinha = if rawReac in ["❤️", "❤", "💚", "🩷"]: "❤️" else: ""
          var nCurtidas = 0
          let rArr = item{"reactions"}
          if not rArr.isNil and rArr.kind == JArray:
            for rIt in rArr:
              if rIt{"emoji"}.getStr("").len > 0: inc nCurtidas
          result.add ItemStatusUi(
            contato: (if meu: t("Meu status", "My status", "Mi estado") else: nomeAutorStatus(chatId, item{"contact"}.getStr())),
            chatId: chatId,
            tipo: item{"type"}.getStr(t("Status", "Status", "Estado")),
            texto: item{"text"}.getStr(),
            horario: item{"time"}.getStr(),
            t: item{"t"}.getBiggestInt(0),
            messageId: messageId,
            media: item{"media"}.getBool(false),
            visto: item{"visto"}.getBool(false) or meu or statusVistoLocal(messageId),   # i18n-ok: JSON key
            fromMe: meu,
            viewCount: item{"viewCount"}.getInt(0),
            curtidasCount: nCurtidas,
            reacaoMinha: curtidaMinha,
            corFundo: uint32(item{"backgroundColor"}.getBiggestInt(0) and 0xFFFFFFFF'i64),
            corTexto: uint32(item{"textColor"}.getBiggestInt(0) and 0xFFFFFFFF'i64))
  except CatchableError:
    erro = t("Não consegui interpretar a resposta da lista de Status.", "Could not read the status list response.", "No pude interpretar la respuesta de la lista de estados.")

proc agruparStatus(itens: seq[ItemStatusUi]): seq[GrupoStatusUi] =
  result = @[]
  var gruposPorNome = initTable[string, int]()
  for i, item in itens:
    let nome = if item.fromMe: t("Meu status", "My status", "Mi estado")
               elif item.contato.strip().len > 0: item.contato.strip()
               else: NOME_AUTOR_GENERICO
    # Agrupa pelo contato (chatId), não pelo nome: dois contatos com o mesmo nome não viram um só.
    let chave = if item.fromMe: "__meu_status__"
                elif item.chatId.len > 0: item.chatId
                else: nome.toLowerAscii()
    var grupoIx: int
    if gruposPorNome.hasKey(chave):
      grupoIx = gruposPorNome[chave]
    else:
      grupoIx = result.len
      gruposPorNome[chave] = grupoIx
      result.add GrupoStatusUi(contato: nome, fromMe: item.fromMe, indices: @[])
    result[grupoIx].indices.add i
  for grupo in result.mitems:
    # Ordem cronológica natural (mais antigo -> mais recente) para o player e para a navegação.
    grupo.indices.sort(proc (a, b: int): int =
      let ct = cmp(itens[a].t, itens[b].t)
      if ct != 0: return ct
      cmp(a, b))
    grupo.visto = true
    for ix in grupo.indices:
      if not itens[ix].visto:
        grupo.visto = false
        break
  result.sort(proc (a, b: GrupoStatusUi): int =
    if a.fromMe != b.fromMe: return cmp(b.fromMe, a.fromMe)   # Meu status sempre no topo
    if a.visto != b.visto: return cmp(a.visto, b.visto)       # Não lidos primeiro, 100% lidos depois
    let ta = itens[a.indices[^1]].t
    let tb = itens[b.indices[^1]].t
    let c = cmp(tb, ta)
    if c != 0: return c
    cmp(a.contato.toLowerAscii(), b.contato.toLowerAscii()))

proc mesclarStatus(novos: seq[ItemStatusUi], reconciliarAusentes = false): bool {.discardable.} =
  ## Junta novidades sem perder o estado otimista local; na resposta completa, poda expirados/apagados.
  let agora = int64(epochTime())
  let corte24h = agora - DURACAO_STATUS_SEG
  let margemWebhook = agora - 120'i64
  var mudou = false

  if reconciliarAusentes:
    var idsSrv = initHashSet[string]()
    for item in novos:
      if item.messageId.len > 0: idsSrv.incl item.messageId
    var filtrados: seq[ItemStatusUi]
    for item in itensStatus:
      if item.t > 0 and item.t < corte24h:
        mudou = true
        continue
      if item.messageId.len > 0 and item.messageId notin idsSrv and item.t > 0 and item.t < margemWebhook:
        mudou = true
        continue
      filtrados.add item
    itensStatus = filtrados
  else:
    var ativos: seq[ItemStatusUi]
    for item in itensStatus:
      if item.t <= 0 or item.t >= corte24h: ativos.add item
      else: mudou = true
    itensStatus = ativos

  var posPorId = initTable[string, int]()
  for i, item in itensStatus:
    if item.messageId.len > 0: posPorId[item.messageId] = i
  let agoraF = epochTime()
  for item in novos:
    if item.t > 0 and item.t < corte24h: continue
    if item.messageId.len > 0 and statusRemovidosRecentes.hasKey(item.messageId):
      if agoraF < statusRemovidosRecentes[item.messageId]: continue
      statusRemovidosRecentes.del(item.messageId)
    if item.messageId.len > 0 and posPorId.hasKey(item.messageId):
      let ix = posPorId[item.messageId]
      if item.visto and not itensStatus[ix].visto:
        itensStatus[ix].visto = true
        marcarStatusVistoLocal(item.messageId)
        mudou = true
      if item.fromMe and not itensStatus[ix].fromMe:
        itensStatus[ix].fromMe = true
        itensStatus[ix].contato = t("Meu status", "My status", "Mi estado")
        mudou = true
      elif not itensStatus[ix].fromMe and item.contato.len > 0 and item.contato != itensStatus[ix].contato:
        # Nome do autor que chegou depois (agenda ou perfil sincronizados após a primeira lista).
        itensStatus[ix].contato = item.contato
        mudou = true
      if item.viewCount > itensStatus[ix].viewCount:
        itensStatus[ix].viewCount = item.viewCount
        mudou = true
      if item.curtidasCount != itensStatus[ix].curtidasCount:
        itensStatus[ix].curtidasCount = item.curtidasCount
        mudou = true
      if item.reacaoMinha.len > 0 and itensStatus[ix].reacaoMinha != item.reacaoMinha:
        itensStatus[ix].reacaoMinha = item.reacaoMinha
        mudou = true
      continue
    if item.messageId.len > 0: posPorId[item.messageId] = itensStatus.len
    itensStatus.add item
    mudou = true
  gruposStatus = agruparStatus(itensStatus)
  if reconciliarAusentes and statusVistos.len > 0:
    var idsAtivos = initHashSet[string]()
    for it in itensStatus:
      if it.messageId.len > 0: idsAtivos.incl it.messageId
    var removeuVisto = false
    var mantidos = initHashSet[string]()
    for sid in statusVistos:
      if sid in idsAtivos: mantidos.incl sid
      else: removeuVisto = true
    if removeuVisto:
      statusVistos = mantidos
      salvarStatusVistos()
  mudou

proc localizarStatusPosReagrupamento(msgIdAlvo, contatoAlvo: string) =
  ## Mantém statusGrupoAtual e statusIdxAtual apontando para o item correto após reordenação.
  if msgIdAlvo.len > 0:
    for gIx, g in gruposStatus:
      for sIx, itemIx in g.indices:
        if itensStatus[itemIx].messageId == msgIdAlvo:
          statusGrupoAtual = gIx
          statusIdxAtual = sIx
          return
  if contatoAlvo.len > 0:
    for gIx, g in gruposStatus:
      if g.contato.toLowerAscii() == contatoAlvo:
        statusGrupoAtual = gIx
        if statusIdxAtual < 0 or statusIdxAtual >= g.indices.len:
          statusIdxAtual = 0
        return
  statusGrupoAtual = -1
  statusIdxAtual = -1

proc renderizarListaStatus(selecionarPrimeiro: bool, manterChatId: string = "", avisoVazio: string = "") =
  if hwndListaStatus == 0: return
  discard SendMessageW(hwndListaStatus, WM_SETREDRAW, 0, 0)
  try:
    discard SendMessageW(hwndListaStatus, LB_RESETCONTENT_STATUS, 0, 0)
    if gruposStatus.len == 0:
      let msgVazia = if avisoVazio.len > 0: avisoVazio else: t("Nenhum status disponível.", "No status available.", "Ningún estado disponible.")
      listaAdicionar(hwndListaStatus, msgVazia)
      discard SendMessageW(hwndListaStatus, LB_SETCURSEL_STATUS, 0, 0)
      discard SendMessageW(hwndListaStatus, LB_SETCARETINDEX, 0, 0)
      atualizarTextoReproduzir()
    else:
      var linhaDoChatId = -1
      for ix, grupo in gruposStatus:
        listaAdicionar(hwndListaStatus, textoLinhaGrupoStatus(grupo, itensStatus))
        if manterChatId.len > 0 and linhaDoChatId < 0:
          for i in grupo.indices:
            if itensStatus[i].chatId == manterChatId:
              linhaDoChatId = ix
              break
      if linhaDoChatId >= 0:
        discard SendMessageW(hwndListaStatus, LB_SETCURSEL_STATUS, linhaDoChatId.WPARAM, 0)
        discard SendMessageW(hwndListaStatus, LB_SETCARETINDEX, linhaDoChatId.WPARAM, 0)
        if statusGrupoAtual < 0: atualizarDetalheStatus()
        else: atualizarTextoReproduzir()
      elif selecionarPrimeiro:
        discard SendMessageW(hwndListaStatus, LB_SETCURSEL_STATUS, 0, 0)
        discard SendMessageW(hwndListaStatus, LB_SETCARETINDEX, 0, 0)
        atualizarDetalheStatus()
      else:
        atualizarTextoReproduzir()
  finally:
    discard SendMessageW(hwndListaStatus, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hwndListaStatus, nil, TRUE)
  atualizarBotoesPlayerStatus()

proc capturarReproducaoAtiva(): tuple[ativa: bool, msgId, contato: string] =
  if statusGrupoAtual >= 0 and statusGrupoAtual < gruposStatus.len:
    result.ativa = true
    result.contato = gruposStatus[statusGrupoAtual].contato.toLowerAscii()
    if statusIdxAtual >= 0 and statusIdxAtual < gruposStatus[statusGrupoAtual].indices.len:
      result.msgId = itensStatus[gruposStatus[statusGrupoAtual].indices[statusIdxAtual]].messageId

proc chatIdGrupoAtivo(fallback = ""): string =
  if statusGrupoAtual >= 0 and statusGrupoAtual < gruposStatus.len and gruposStatus[statusGrupoAtual].indices.len > 0:
    return itensStatus[gruposStatus[statusGrupoAtual].indices[0]].chatId
  fallback

proc mostrarListaStatus*(pai: HWND, payload: string) =
  let rep = capturarReproducaoAtiva()
  let selJanelaAntes =
    if hwndListaStatus != 0: SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int else: -1
  let chatIdSelJanela =
    if selJanelaAntes >= 0 and selJanelaAntes < gruposStatus.len and gruposStatus[selJanelaAntes].indices.len > 0:
      itensStatus[gruposStatus[selJanelaAntes].indices[0]].chatId
    else: ""

  var erro = ""
  var aindaConectando = false
  try:
    aindaConectando = parseJson(payload){"status"}.getStr() == "loading"
  except CatchableError: discard
  if aindaConectando:
    carregandoStatus = true
    ultimoErroStatusLista = ""
    if abaStatusAtiva():
      renderizarStatusNaListaConv()
    if hwndJanelaStatus != 0 and hwndListaStatus != 0 and itensStatus.len == 0:
      mostrarCarregandoStatus(true)
      renderizarListaStatus(true, avisoVazio = t("Carregando status...", "Loading status...", "Cargando estados..."))
    return
  let novos = analisarStatusPayload(payload, erro)
  var mudou = false
  if erro.len == 0:
    mudou = mesclarStatus(novos, reconciliarAusentes = true)
    ultimoErroStatusLista = ""
    statusSincronizadoUmaVez = true
    var agendados = 0
    let pastaCache = pastaCacheStatus()
    for g in gruposStatus:
      if g.fromMe or g.indices.len == 0: continue
      var idxAlvo = g.indices[0]
      for idx in g.indices:
        if not itensStatus[idx].visto:
          idxAlvo = idx
          break
      let it = itensStatus[idxAlvo]
      if it.media and it.chatId.len > 0 and it.messageId.len > 0 and
         buscarCacheStatusWpp(it.messageId, pastaCache).len == 0:
        agendarPrefetchStatus(it.chatId, it.messageId, baixarMidiaStatusWpp)
        inc agendados
        if agendados >= 8: break
  else:
    ultimoErroStatusLista = erro
    if itensStatus.len == 0:
      gruposStatus = @[]
      mudou = true
  let estavaCarregando = carregandoStatus
  carregandoStatus = false

  let abaAtual = if hwndTabs != 0: SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int else: -1
  if abaAtual == ABA_STATUS:
    let estavaVazioCarregando = statusGruposVisiveis.len == 0
    renderizarStatusNaListaConv(ultimoErroStatusLista)
    if focarMeuStatusAoAtualizar:
      focarMeuStatusAoAtualizar = false
      if gruposStatus.len > 0 and gruposStatus[0].fromMe:
        let nMeu = gruposStatus[0].indices.len
        for visIx, gIx in statusGruposVisiveis:
          if gIx == 0 and hwndListConv != 0:
            discard SendMessageW(hwndListConv, LB_SETCURSEL, visIx.WPARAM, 0)
            discard SendMessageW(hwndListConv, LB_SETCARETINDEX, visIx.WPARAM, 0)
            discard SetFocus(hwndListConv)
            break
        falar(t("Meu status, ", "My status, ", "Mi estado, ") & (if nMeu == 1: t("1 atualização", "1 update", "1 actualización") else: $nMeu & t(" atualizações", " updates", " actualizaciones")) & t(", agora.", ", now.", ", ahora."), false)
    elif itensStatus.len == 0:
      if estavaVazioCarregando or estavaCarregando:
        falar(if erro.len > 0: erro else: t("Nenhum status disponível.", "No status available.", "Ningún estado disponible."))
    elif estavaVazioCarregando:
      falar(textoContagemStatus(), false)

  if hwndJanelaStatus != 0:
    if rep.ativa:
      localizarStatusPosReagrupamento(rep.msgId, rep.contato)
    else:
      statusGrupoAtual = -1
      statusIdxAtual = -1
    if estavaCarregando:
      mostrarCarregandoStatus(false)
    if hwndListaStatus != 0:
      let msgVazia = if erro.len > 0: erro else: t("Nenhum status disponível", "No status available", "Ningún estado disponible")
      let chatManter = chatIdGrupoAtivo(chatIdSelJanela)
      renderizarListaStatus(chatManter.len == 0, manterChatId = chatManter, avisoVazio = msgVazia)
      if itensStatus.len == 0:
        exibirResumoStatus(msgVazia)
        if abaAtual != ABA_STATUS and estavaCarregando: falar(msgVazia)
      elif erro.len > 0 and estavaCarregando:
        falar(erro, false)
    if erro.len == 0 and statusGrupoAtual >= 0 and playerAguardandoConexao():
      tocarStatusAtual()
    if estavaCarregando or mudou:
      discard RedrawWindow(hwndJanelaStatus, nil, 0, RDW_INVALIDATE or RDW_UPDATENOW or RDW_ALLCHILDREN)
      discard SetWindowPos(hwndJanelaStatus, 0, 0, 0, 0, 0,
        SWP_NOMOVE or SWP_NOSIZE or SWP_NOZORDER or SWP_NOACTIVATE or SWP_FRAMECHANGED)
      if hwndListaStatus != 0 and not rep.ativa:
        notifyWinEvent(EVENT_OBJECT_NAMECHANGE, hwndListaStatus, OBJID_CLIENT, 1)

proc registrarStatusAoVivo*(payload: string) =
  ## Um Status novo chegou pelo webhook (tempo real), independente da janela estar aberta.
  var erro = ""
  let novos = analisarStatusPayload(payload, erro)
  if novos.len == 0: return
  let rep = capturarReproducaoAtiva()
  if not mesclarStatus(novos): return
  redesenharListasStatus(rep)

proc marcarStatusItemVisto(messageId: string) =
  ## Marca um Status como visto por ID, preservando a seleção/reprodução ativa após reordenar.
  if messageId.len == 0: return
  var ixAlvo = -1
  for i, item in itensStatus:
    if item.messageId == messageId:
      ixAlvo = i
      break
  if ixAlvo < 0 or itensStatus[ixAlvo].visto: return
  itensStatus[ixAlvo].visto = true
  marcarStatusVistoLocal(messageId)

  let rep = capturarReproducaoAtiva()
  let chatIdAlvo = itensStatus[ixAlvo].chatId
  # A ordem da lista só muda quando ela é carregada de novo: ao ver, só atualiza "lida"/"não lidas",
  # sem tirar o contato do lugar enquanto a pessoa navega.
  for g in gruposStatus.mitems:
    if ixAlvo in g.indices:
      g.visto = true
      for ix in g.indices:
        if not itensStatus[ix].visto:
          g.visto = false
          break

  if hwndTabs != 0 and SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == ABA_STATUS:
    renderizarStatusNaListaConv()
  if hwndJanelaStatus != 0 and hwndListaStatus != 0:
    renderizarListaStatus(false, chatIdGrupoAtivo(chatIdAlvo))
    if not rep.ativa:
      atualizarDetalheStatus()

proc marcarItemAtualVistoEReordenar() =
  ## Marca o Status atual como visto e atualiza a contagem imediatamente.
  if statusGrupoAtual < 0 or statusGrupoAtual >= gruposStatus.len: return
  if statusIdxAtual < 0 or statusIdxAtual >= gruposStatus[statusGrupoAtual].indices.len: return
  let ix = gruposStatus[statusGrupoAtual].indices[statusIdxAtual]
  marcarStatusItemVisto(itensStatus[ix].messageId)

proc aoStatusVistoExterno*(statusId: string) =
  ## Atualiza a lista/contador quando um Status é marcado como visto no celular (onack).
  marcarStatusItemVisto(statusId.strip())

proc aoStatusVisto*(payload: string) =
  try:
    let resposta = parseJson(payload)
    if resposta{"status"}.getStr() == "success":
      let sid = resposta{"response", "statusId"}.getStr()
      if sid.len > 0: marcarStatusItemVisto(sid)
      else: marcarItemAtualVistoEReordenar()
  except CatchableError:
    discard

proc consultarQuemViuStatusAtual() =
  var it: ItemStatusUi
  if not statusItemEmFoco(it) or not it.fromMe or it.messageId.len == 0:
    falar(t("Selecione um status publicado por você para ver quem visualizou.", "Select a status you posted to see who viewed it.", "Selecciona un estado que hayas publicado para ver quién lo vio."))
    return
  statusConsultandoVistosId = it.messageId
  falar(t("Consultando visualizações...", "Checking views...", "Consultando visualizaciones..."))
  enviarComando(CMD_VISTOS_STATUS, it.messageId)

proc excluirMeuStatusAtual() =
  var it: ItemStatusUi
  if not statusItemEmFoco(it) or not it.fromMe or it.messageId.len == 0:
    falar(t("Selecione um status seu para excluir.", "Select one of your status updates to delete.", "Selecciona un estado tuyo para eliminar."))
    return
  let paiDlg = if hwndJanelaStatus != 0: hwndJanelaStatus else: hwndPai
  if not confirmarSimNaoAcessivel(paiDlg, hFonteChat, t("Excluir status", "Delete status", "Eliminar estado"),
      t("Excluir este status? Ele sai para todos que podem vê-lo.", "Delete this status? It will disappear for everyone who can see it.", "¿Eliminar este estado? Desaparece para todos los que pueden verlo."),
      t("Não, manter", "No, keep it", "No, mantener"), t("Sim, excluir", "Yes, delete", "Sí, eliminar")):
    return
  statusExcluindoId = it.messageId
  falar(t("Excluindo status...", "Deleting status...", "Eliminando estado..."))
  enviarComando(CMD_REMOVER_STATUS, it.messageId)

proc aoResultadoPublicarStatus*(payload: string) =
  var ok = false
  var kind = ""
  var msg = ""
  try:
    let j = parseJson(payload)
    ok = j{"status"}.getStr() == "success"
    kind = j{"kind"}.getStr()
    msg = j{"message"}.getStr()
  except CatchableError:
    ok = false
    msg = t("Não foi possível publicar. Seu conteúdo continua aqui.", "Could not post. Your content is still here.", "No se pudo publicar. Tu contenido sigue aquí.")
  if ok:
    focarMeuStatusAoAtualizar = true
    notificarPublicacaoStatus(true, kind, "")
    if hwndTabs != 0 and SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int != ABA_STATUS:
      discard SendMessageW(hwndTabs, TABM_DEF_SEL, ABA_STATUS.WPARAM, 0)
    renderizarStatusNaListaConv()
  else:
    notificarPublicacaoStatus(false, kind, msg)

proc aoResultadoRemoverStatus*(payload: string) =
  var ok = false
  var sid = ""
  var msg = ""
  try:
    let j = parseJson(payload)
    ok = j{"status"}.getStr() == "success"
    sid = j{"statusId"}.getStr()
    msg = j{"message"}.getStr()
  except CatchableError: discard
  statusExcluindoId = ""
  if not ok:
    falar(if msg.len > 0: msg else: t("Não foi possível excluir este status.", "Could not delete this status.", "No se pudo eliminar este estado."))
    return
  if sid.len > 0:
    statusRemovidosRecentes[sid] = epochTime() + 60.0
    for i in countdown(itensStatus.high, 0):
      if itensStatus[i].messageId == sid:
        itensStatus.delete(i)
    gruposStatus = agruparStatus(itensStatus)
  if hwndTabs != 0 and abaStatusAtiva():
    renderizarStatusNaListaConv()
  let msgFinal = if msg.len > 0: msg else: t("Status excluído.", "Status deleted.", "Estado eliminado.")
  if hwndJanelaStatus != 0:
    var temMeu = false
    for g in gruposStatus:
      if g.fromMe and g.indices.len > 0:
        temMeu = true
        break
    if gruposStatus.len == 0 or not temMeu:
      fecharJanelaStatus()
      falar(msgFinal, false)
    else:
      statusGrupoAtual = 0
      statusIdxAtual = 0
      statusGrupoVeioDeRecentes = false
      filaRecentesSessao.setLen(0)
      posFilaRecentesSessao = -1
      renderizarListaStatus(false, chatIdGrupoAtivo())
      tocarStatusAtual(msgFinal & " ")
  else:
    falar(msgFinal)

proc aoResultadoVistosStatus*(payload: string) =
  var supported = false
  var total = 0
  var msgIndisp = t("Lista de quem viu indisponível nesta versão.", "The viewer list is not available in this version.", "La lista de quién lo vio no está disponible en esta versión.")
  var viewers: seq[VisualizadorStatus]
  var sid = ""
  try:
    let j = parseJson(payload)
    sid = j{"statusId"}.getStr()
    let resp = j{"response"}
    if not resp.isNil and resp.kind == JObject:
      supported = resp{"supported"}.getBool(false)
      total = resp{"total"}.getInt(0)
      let m = resp{"message"}.getStr()
      if m.len > 0: msgIndisp = m
      let arr = resp{"viewers"}
      if not arr.isNil and arr.kind == JArray:
        for v in arr.getElems():
          let jidV = v{"jid"}.getStr()
          let nomeCon = nomeDoContatoConhecido(jidV)
          let nomeSalvo = buscarEmMapaPorId(mapaNomesSalvos, jidV)
          let nomeRaw = v{"name"}.getStr()
          let nomeFinal =
            if nomeSalvo.len > 0: nomeSalvo
            elif nomeCon.len > 0: nomeCon
            elif nomeRaw.len > 0: nomeRaw
            else: jidV
          viewers.add VisualizadorStatus(
            jid: jidV, nome: nomeFinal, horario: v{"time"}.getStr(),
            reacao: v{"reaction"}.getStr(""), t: v{"t"}.getBiggestInt(0))
  except CatchableError:
    supported = false
  statusConsultandoVistosId = ""
  if sid.len > 0 and supported:
    var curtV = 0
    for v in viewers:
      if v.reacao.len > 0: inc curtV
    for it in itensStatus.mitems:
      if it.messageId == sid:
        it.viewCount = total
        it.curtidasCount = curtV
    atualizarCurtidasItemAtualPlayer(sid, curtV)
    if abaStatusAtiva():
      renderizarStatusNaListaConv()
    if hwndJanelaStatus != 0 and hwndListaStatus != 0:
      renderizarListaStatus(false, chatIdGrupoAtivo())
      if statusGrupoAtual < 0: atualizarDetalheStatus()
  let paiDlg = if hwndJanelaStatus != 0 and IsWindowVisible(hwndJanelaStatus) != 0: hwndJanelaStatus else: hwndPai
  abrirVisualizadoresStatusDialogo(paiDlg, hFonteChat, viewers, total, supported, msgIndisp, sid)

proc aoResultadoResponderStatus*(payload: string) =
  statusRespondendoId = ""
  var ok = false
  var msg = ""
  try:
    let j = parseJson(payload)
    ok = j{"status"}.getStr() == "success"
    msg = j{"message"}.getStr()
  except CatchableError: discard
  if ok:
    falar(if msg.len > 0: msg else: t("Resposta enviada.", "Reply sent.", "Respuesta enviada."))
  else:
    falar(if msg.len > 0: msg else: t("Não foi possível responder a este status.", "Could not reply to this status.", "No se pudo responder a este estado."))

proc aoResultadoReacaoStatus*(payload: string) =
  try:
    let j = parseJson(payload)
    if j{"status"}.getStr() != "success":
      let sidErr = j{"statusId"}.getStr()
      if j{"kind"}.getStr() == "like" and sidErr.len > 0 and statusCurtidaPrev.hasKey(sidErr):
        let prev = statusCurtidaPrev[sidErr]
        statusCurtidaPrev.del(sidErr)
        for it in itensStatus.mitems:
          if it.messageId == sidErr:
            it.reacaoMinha = prev
            break
        atualizarReacaoItemAtualPlayer(sidErr, prev)
        if hwndJanelaStatus != 0: atualizarBotoesPlayerStatus()
      let msg = j{"message"}.getStr()
      if msg.len > 0: falar(msg)
      return
    let sid = j{"statusId"}.getStr()
    statusCurtidaPrev.del(sid)
    let emoji = j{"emoji"}.getStr()
    let kind = j{"kind"}.getStr("like")
    let fromMe = j{"fromMe"}.getBool(true)
    if fromMe:
      if kind == "like":
        let valLike = if emoji in ["❤️", "❤", "💚", "🩷"]: "❤️" else: ""
        for it in itensStatus.mitems:
          if it.messageId == sid:
            it.reacaoMinha = valLike
            break
        atualizarReacaoItemAtualPlayer(sid, valLike)
        if hwndJanelaStatus != 0: atualizarBotoesPlayerStatus()
    else:
      let jid = j{"senderJid"}.getStr()
      let nomeRaw = j{"senderName"}.getStr()
      let nomeCon = nomeDoContatoConhecido(jid)
      let nomeSalvo = buscarEmMapaPorId(mapaNomesSalvos, jid)
      let nome = if nomeSalvo.len > 0: nomeSalvo
                 elif nomeCon.len > 0: nomeCon
                 elif nomeRaw.len > 0: nomeRaw
                 else: jid
      let ts = j{"t"}.getBiggestInt(int64(epochTime()))
      let curtCnt = j{"curtidasCount"}.getInt(-1)
      if curtCnt >= 0:
        for it in itensStatus.mitems:
          if it.messageId == sid:
            it.curtidasCount = curtCnt
            break
        atualizarCurtidasItemAtualPlayer(sid, curtCnt)
      atualizarReacaoViewerAberto(sid, jid, nome, emoji, "", ts)
  except CatchableError:
    discard

proc abrirNovoStatus*() =
  ## Abre o diálogo modal acessível "Novo status".
  if hwndPai == 0: return
  enviarComando(CMD_LISTAR_CONTATOS)
  abrirNovoStatusDialogo(hwndPai, hFonteChat, contatosSalvosLista, proc(tipo: string) =
    if hwndTabs != 0 and not abaStatusAtiva():
      discard SendMessageW(hwndTabs, TABM_DEF_SEL, ABA_STATUS.WPARAM, 0)
    aplicarSelecaoAba(anunciarSempre = false)
  )

proc aoMidiaPronta*(payload: string) =
  try:
    let resposta = parseJson(payload)
    if resposta{"status"}.getStr() != "success":
      falar(resposta{"message"}.getStr(t("Não consegui preparar a prévia desta mídia.", "Could not prepare this media preview.", "No pude preparar la vista previa de este archivo.")))
      return
    let caminho = resposta{"response", "path"}.getStr()
    if caminho.len == 0:
      falar(t("O WhatsApp não retornou o arquivo para visualização.", "WhatsApp did not return the file to view.", "WhatsApp no devolvió el archivo para verlo."))
      return
    let abriu = abrirArquivoMidia(hwndPai, caminho)
    if abriu.ok: falar(t("Mídia aberta no aplicativo padrão.", "Media opened in the default app.", "Archivo abierto en la aplicación predeterminada."))
    else: falar(abriu.mensagem)
  except CatchableError:
    falar(t("Não consegui interpretar o resultado da prévia de mídia.", "Could not read the media preview result.", "No pude interpretar el resultado de la vista previa."))
