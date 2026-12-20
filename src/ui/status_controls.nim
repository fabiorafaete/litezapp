## Status window: handles and ids of its controls, where each one goes, and which Status has the focus.
import winim/lean
import winutil, web_video, status_data

proc setWindowThemeRaw(hwnd: HWND, pszSubAppName, pszSubIdList: pointer): clong
  {.stdcall, dynlib: "uxtheme", importc: "SetWindowTheme".}

const
  ID_STATUS_LISTA* = 241
  ID_STATUS_DETALHE* = 242
  ID_STATUS_ANTERIOR* = 243
  ID_STATUS_FECHAR* = 244
  ID_STATUS_BARRA* = 245
  ID_STATUS_PAUSAR* = 246
  ID_STATUS_PROXIMO* = 247
  ID_STATUS_VOLUME* = 248
  ID_STATUS_TEXTO* = 250
  ID_STATUS_VISTOS* = 251
  ID_STATUS_EXCLUIR* = 252
  ID_STATUS_RESPONDER* = 253
  ID_STATUS_RESP_EDIT* = 254
  ID_STATUS_RESP_ENVIAR* = 255
  ID_STATUS_RESP_CANCELAR* = 256
  ID_STATUS_RESP_VOZ* = 257
  ID_STATUS_RESP_REPROD* = 258
  ID_STATUS_RESP_EMOJIS* = 259
  ID_STATUS_CURTIR* = 260
  LB_RESETCONTENT_STATUS* = 0x0184
  LB_SETCURSEL_STATUS* = 0x0186
  LB_GETCURSEL_STATUS* = 0x0188
  LBN_SELCHANGE_STATUS* = 1
  LBN_DBLCLK_STATUS* = 2
  LBN_SETFOCUS_STATUS* = 4
  PBM_SETMARQUEE_STATUS* = 0x040A
  PBS_MARQUEE_STATUS* = 0x08
  TBM_SETRANGE_STATUS* = 0x0406
  TBM_SETPOS_STATUS* = 0x0405
  TBM_GETPOS_STATUS* = 0x0400
  TBS_HORZ_STATUS* = 0x0
  TBS_AUTOTICKS_STATUS* = 0x1

var
  hwndJanelaStatus*, hwndListaStatus*, hwndCanvasStatus*, hwndFecharStatus*: HWND
  hwndBarraStatus*: HWND
  hwndLblTextoStatus*, hwndEditTextoStatus*: HWND
  hwndBtnStatusAnterior*, hwndBtnStatusPausar*, hwndBtnStatusProximo*: HWND
  hwndBtnStatusVistos*, hwndBtnStatusExcluir*: HWND
  hwndBtnStatusResponder*, hwndBtnStatusCurtir*: HWND
  hwndLblRespStatus*, hwndEditRespStatus*, hwndBtnRespEmojisStatus*, hwndBtnRespVozStatus*,
    hwndBtnRespReprodStatus*, hwndBtnRespEnviarStatus*, hwndBtnRespCancelarStatus*: HWND
  hwndLblVolumeStatus*, hwndTrackVolumeStatus*: HWND
  hwndPainelVideoStatus*: HWND   ## vídeo de link de um Status de texto: filho do quadro, oculto fora do vídeo
  videoWebStatusUrl* = ""         ## endereço do vídeo de link aberto no Status ("" = nenhum)
  statusRespAberta* = false
  statusVozEstado* = 0          ## 0 = normal, 1 = gravando resposta, 2 = gravação pronta

proc desligarVisualStyles*(hwnd: HWND) =
  ## Alguns temas visuais (XP/Aero/moderno) têm um defeito conhecido em controles trackbar
  ## dentro de janelas sem DialogBox nativa: a seta do teclado move o cursor (o valor correto
  ## chega a ser lido e falado), mas o controle "escorrega" de volta pro fim da régua ao soltar
  ## a tecla, porque o retângulo do cursor temático não foi recalculado. Pedir renderização
  ## clássica (sem tema) só para este controle evita o problema.
  var vazio = utf8ToWchar("")
  discard setWindowThemeRaw(hwnd, vazio[0].addr, vazio[0].addr)

proc darTeclasStatus*() = darTeclas(hwndJanelaStatus, {'R', 'V'})
  ## Alt+R e Alt+V já são Responder e mensagem de voz nesta janela (processarMensagemStatus).

proc posicionarPainelVideoStatus*() =
  ## Mesma área do vídeo de um Status de vídeo: o quadro todo, menos o cabeçalho com o nome.
  if hwndPainelVideoStatus == 0 or hwndCanvasStatus == 0: return
  var rc: RECT
  discard GetClientRect(hwndCanvasStatus, rc.addr)
  let yVid = 34'i32
  discard MoveWindow(hwndPainelVideoStatus, 0, yVid, max(1, rc.right), max(1, rc.bottom - yVid), TRUE)
  if videoWebStatusUrl.len > 0: ajustarVideoWeb()

proc posicionarControlesStatus*(hwnd: HWND) =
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

proc definirControlesBarraRespStatus*(visivel: bool) =
  let flag: WINBOOL = if visivel: TRUE else: FALSE
  let cmdShow: int32 = if visivel: SW_SHOW.int32 else: SW_HIDE.int32
  for h in [hwndLblRespStatus, hwndEditRespStatus, hwndBtnRespEmojisStatus,
            hwndBtnRespVozStatus, hwndBtnRespReprodStatus,
            hwndBtnRespEnviarStatus, hwndBtnRespCancelarStatus]:
    if h != 0:
      discard EnableWindow(h, flag)
      discard ShowWindow(h, cmdShow)

proc statusJanelaAberta*(): bool = hwndJanelaStatus != 0 and IsWindowVisible(hwndJanelaStatus) != 0

proc statusItemEmFoco*(itemOut: var ItemStatusUi): bool =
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

proc meuStatusAtivo*(): bool =
  var it: ItemStatusUi
  statusItemEmFoco(it) and it.fromMe

proc forgetStatusControls*() =
  ## The window was destroyed: its handles are no longer valid.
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
