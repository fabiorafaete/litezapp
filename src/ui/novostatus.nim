## Accessible "New status" dialog: text, photo or video, voice, and who can view it.
## The audience rules are in statusaudience.nim, the shared modal base in statusmodal.nim, the controls in
## newstatuscontrols.nim and the choice of apps to record in statusaudiopicker.nim.
import winim/lean
import std/[os, strutils, json]
import acessibilidade, winutil, anexos, emojiview, audio, contatos, statusregras, msgmenu, i18n
import statusaudience, statusmodal, statusaudiopicker, newstatuscontrols
from wppapi import enviarComando, CMD_PUBLICAR_STATUS

const
  ID_NS_MENU_AUDIO_SISTEMA = 9761
  ID_NS_MENU_AUDIO_APPS    = 9762
  ID_NS_MENU_AUDIO_VOZ     = 9763

  EN_CHANGE_NS             = 0x0300
  LBN_SELCHANGE_NS         = 1
  TIMER_VOZ_NS             = 11.UINT_PTR
  TIMER_PREVIA_NS          = 12.UINT_PTR
  TIMER_BUSCA_PRIV         = 13.UINT_PTR

type
  SubTelaNovoStatus = enum
    stMenu, stTexto, stMidiaEscolher, stMidiaPronta, stVoz, stPrivacidade

  EstadoVozStatus = enum
    evsOcioso, evsGravando, evsPronto

  CbStatusPublicado* = proc(tipo: string) {.closure.}

  ## Everything one open "New status" window needs. Created per call, so nothing leaks to the next one.
  NewStatusDialog = ref object
    dlg: HWND
    hFont: HFONT
    aoPublicar: CbStatusPublicado
    ready: bool                     ## the controls exist: commands are handled from now on
    encerrarDlg: bool               ## ends the loop
    ui: NewStatusControls
    telaAtual, telaOrigemPriv: SubTelaNovoStatus
    btnOrigemPriv: HWND             ## gets the focus back when the privacy screen closes
    corIdx, fonteIdx: int
    textoAnterior: string
    avisou650, avisou700: bool
    midiaCaminho: string
    midiaVal: ValidacaoMidiaStatus
    vozArq: string
    vozEstado: EstadoVozStatus
    vozPausada, vozPreviaTocando: bool
    vozSegundos: int
    audience: StatusAudience
    contatosPrivVisiveis: seq[ItemContatoUi]   ## same order as the rows of lstPrivCont

  KeyPress = object
    foco: HWND
    rep, shiftOn, ctrlOn, altOn: bool

var
  dlgNovoStatus: HWND = 0
  pubPendente, pubFinalizada, pubOk = false
  pubKind, pubErro = ""
  contatosNsAtualizados: seq[ItemContatoUi]
  precisaRecarregarContatosNs = false
  nsIncluirMinhaVozAudio = true

proc atualizarContatosNovoStatus*(novos: seq[ItemContatoUi]) =
  ## Mantém a lista de privacidade sincronizada caso `/all-contacts` termine com o diálogo aberto.
  if dlgNovoStatus == 0 or IsWindow(dlgNovoStatus) == 0: return
  contatosNsAtualizados = novos
  precisaRecarregarContatosNs = true

proc notificarPublicacaoStatus*(ok: bool, kind, erroMsg: string) =
  ## Chamado pelo laço de eventos da janela principal ao chegar EV_STATUS_PUBLICADO.
  if not pubPendente: return
  pubPendente = false
  if dlgNovoStatus == 0:   # closed while posting: the result is only spoken
    falar(if ok: t("Status publicado.", "Status posted.", "Estado publicado.")
          else: t("Não foi possível publicar o status. ", "Could not post the status. ", "No se pudo publicar el estado. ") & erroMsg)
    return
  pubFinalizada = true
  pubOk = ok
  pubKind = kind
  pubErro = erroMsg

proc ciclarIndice(atual, delta, total: int): int {.inline.} =
  if total <= 0: 0 else: (atual + delta + total) mod total

# ---------------------------------------------------------------------------------------------
# What is on screen
# ---------------------------------------------------------------------------------------------

proc controlesVisiveisAtual(d: NewStatusDialog): seq[HWND] =
  case d.telaAtual
  of stMenu: result = @[d.ui.btnMenuTexto, d.ui.btnMenuMidia, d.ui.btnMenuVoz, d.ui.btnMenuFechar]
  of stTexto: result = @[d.ui.lblTexto, d.ui.edTexto, d.ui.btnTxtEmojis, d.ui.btnTxtCor, d.ui.btnTxtFonte, d.ui.btnTxtPriv, d.ui.btnTxtPub, d.ui.btnTxtCanc]
  of stMidiaEscolher: result = @[d.ui.lblMidiaDica, d.ui.btnMidiaEscolher, d.ui.btnMidiaCanc0]
  of stMidiaPronta: result = @[d.ui.btnMidiaDet, d.ui.lblLegenda, d.ui.edLegenda, d.ui.btnLegEmojis, d.ui.btnMidiaTrocar, d.ui.btnMidiaRem, d.ui.btnMidiaPriv, d.ui.btnMidiaPub, d.ui.btnMidiaCanc1]
  of stVoz:
    case d.vozEstado
    of evsOcioso: result = @[d.ui.btnVozGravar, d.ui.btnVozAudioPc, d.ui.btnVozPriv, d.ui.btnVozCanc]
    of evsGravando: result = @[d.ui.btnVozPausar, d.ui.btnVozParar, d.ui.btnVozDesc]
    of evsPronto: result = @[d.ui.btnVozOuvir, d.ui.btnVozRegravar, d.ui.btnVozDesc, d.ui.btnVozPriv, d.ui.btnVozPub, d.ui.btnVozCanc]
  of stPrivacidade:
    result = @[d.ui.lblPrivTit, d.ui.chkPrivCont, d.ui.chkPrivExc, d.ui.chkPrivApenas]
    if d.audience.modoPriv != mpsContatos and (isChecked(d.ui.chkPrivExc) or isChecked(d.ui.chkPrivApenas)):
      result.add [d.ui.lblPrivBusca, d.ui.edPrivBusca, d.ui.lblPrivContag]
      if d.contatosPrivVisiveis.len > 0: result.add d.ui.lstPrivCont
    result.add d.ui.btnPrivOk

proc ordemTabAtual(d: NewStatusDialog): seq[HWND] =
  for h in d.controlesVisiveisAtual():
    if h notin [d.ui.lblTexto, d.ui.lblMidiaDica, d.ui.lblLegenda, d.ui.lblPrivTit, d.ui.lblPrivBusca, d.ui.lblPrivContag] and
       IsWindowEnabled(h) != 0:
      result.add h

proc atualizarControlesTela(d: NewStatusDialog, focar: HWND = 0, anuncio: string = "") =
  let vis = d.controlesVisiveisAtual()
  let rPriv = t("Quem pode ver, ", "Who can view, ", "Quién puede ver, ") & d.audience.rotuloPrivacidade()
  for b in [d.ui.btnTxtPriv, d.ui.btnMidiaPriv, d.ui.btnVozPriv]: setWinText(b, rPriv)
  for h in vis: mostrarCtrl(h, true)
  if d.telaAtual == stTexto:
    discard EnableWindow(d.ui.btnTxtPub, if getWinText(d.ui.edTexto).strip().len > 0: TRUE else: FALSE)
  if focar != 0 and IsWindowEnabled(focar) != 0:
    if GetFocus() != focar: discard SetFocus(focar)
    if focar == d.ui.edTexto or focar == d.ui.edLegenda or focar == d.ui.edPrivBusca:
      let n = GetWindowTextLengthW(focar)
      discard SendMessageW(focar, EM_SETSEL, n.WPARAM, n.LPARAM)
  for h in d.ui.todosControles:
    if h notin vis: mostrarCtrl(h, false)
  darTeclas(d.dlg)
  if anuncio.len > 0:
    falar(anuncio, not leitorDeTelaAtivo())

# ---------------------------------------------------------------------------------------------
# Discarding what was not posted
# ---------------------------------------------------------------------------------------------

proc limparAudioVozTemp(d: NewStatusDialog) =
  if d.vozPreviaTocando:
    pararReproducao()
    d.vozPreviaTocando = false
  if gravando and d.vozEstado == evsGravando: discard pararGravacao(false)   # never a recording of the conversation
  if d.vozArq.len > 0 and fileExists(d.vozArq):
    try: removeFile(d.vozArq)
    except CatchableError: discard
  d.vozArq = ""
  d.vozEstado = evsOcioso
  d.vozPausada = false
  d.vozSegundos = 0
  discard KillTimer(d.dlg, TIMER_VOZ_NS)
  discard KillTimer(d.dlg, TIMER_PREVIA_NS)

proc temConteudoNaoPublicado(d: NewStatusDialog): bool =
  (d.telaAtual == stTexto and getWinText(d.ui.edTexto).strip().len > 0) or
    d.midiaCaminho.len > 0 or getWinText(d.ui.edLegenda).strip().len > 0 or
    d.vozEstado != evsOcioso or d.vozArq.len > 0

proc confirmarDescarte(d: NewStatusDialog): bool =
  if not d.temConteudoNaoPublicado(): return true
  confirmarSimNaoAcessivel(d.dlg, d.hFont, t("Novo status", "New status", "Nuevo estado"),
    t("Descartar o conteúdo deste status?", "Discard this status?", "¿Descartar el contenido de este estado?"),
    t("Não", "No", "No"), t("Sim", "Yes", "Sí"))

# ---------------------------------------------------------------------------------------------
# Text status
# ---------------------------------------------------------------------------------------------

proc sincronizarEstadoTexto(d: NewStatusDialog) =
  if d.telaAtual != stTexto: return
  let t = getWinText(d.ui.edTexto)
  if t == d.textoAnterior: return
  d.textoAnterior = t
  let n = contarCaracteresStatus(t)
  discard EnableWindow(d.ui.btnTxtPub, if t.strip().len > 0: TRUE else: FALSE)
  if n < MAX_TEXTO_STATUS: d.avisou700 = false   # reaching the limit again is announced again
  if n < AVISO_CONTADOR_TEXTO_STATUS:
    d.avisou650 = false
  elif n >= MAX_TEXTO_STATUS:
    if not d.avisou700:
      d.avisou700 = true
      d.avisou650 = true
      falar(i18n.t("700 de 700 caracteres. Limite atingido.", "700 of 700 characters. Limit reached.", "700 de 700 caracteres. Límite alcanzado."), false)
  elif not d.avisou650:
    d.avisou650 = true
    falar(i18n.t("650 de 700 caracteres.", "650 of 700 characters.", "650 de 700 caracteres."), false)

proc abrirEmojisPara(d: NewStatusDialog, edAlvo: HWND) =
  if edAlvo == 0: return
  abrirSeletorEmojisParaEdit(d.dlg, d.hFont, edAlvo)
  d.sincronizarEstadoTexto()

proc ciclarCorOuFonte(d: NewStatusDialog, ehCor: bool, delta: int) =
  if ehCor:
    d.corIdx = ciclarIndice(d.corIdx, delta, CORES_FUNDO_STATUS.len)
    let r = t("Cor de fundo, ", "Background color, ", "Color de fondo, ") & statusColorName(d.corIdx)
    setWinText(d.ui.btnTxtCor, r)
    falar(r & ".")
  else:
    d.fonteIdx = ciclarIndice(d.fonteIdx, delta, FONTES_STATUS.len)
    let r = t("Fonte, ", "Font, ", "Fuente, ") & statusFontName(d.fonteIdx)
    setWinText(d.ui.btnTxtFonte, r)
    falar(r & ".")

# ---------------------------------------------------------------------------------------------
# Photo or video
# ---------------------------------------------------------------------------------------------

proc detalhesMidiaTexto(d: NewStatusDialog): string =
  let nome = extractFilename(d.midiaCaminho)
  let tamTxt = formatFileSize(d.midiaVal.tamanho)
  if d.midiaVal.tipo == tmsVideo:
    t("Detalhes da mídia: ", "Media details: ", "Detalles del archivo: ") & nome & t(", vídeo ", ", video ", ", video ") & d.midiaVal.formato & ", " &
      formatarDuracaoFalada(d.midiaVal.duracaoSeg) & ", " & tamTxt
  else:
    t("Detalhes da mídia: ", "Media details: ", "Detalles del archivo: ") & nome & t(", foto ", ", photo ", ", foto ") & d.midiaVal.formato & ", " & tamTxt

proc confirmTextToMedia(d: NewStatusDialog): bool =
  ## Media pasted over a text status: asks first, then the text becomes the caption.
  if not confirmarSimNaoAcessivel(d.dlg, d.hFont, t("Novo status", "New status", "Nuevo estado"),
      t("Colar essa mídia muda o status para foto ou vídeo. Continuar?", "Pasting this media changes the status to photo or video. Continue?", "Pegar este archivo cambia el estado a foto o video. ¿Seguir?"),
      t("Não", "No", "No"), t("Sim", "Yes", "Sí")):
    discard SetFocus(d.ui.edTexto)
    return false
  let txtAtual = getWinText(d.ui.edTexto)
  if txtAtual.len > 0:
    if textoCabeNoLimite(txtAtual, MAX_LEGENDA_STATUS):
      setWinText(d.ui.edLegenda, txtAtual)
    else:
      falar(t("A legenda foi limitada a 1.024 caracteres.", "The caption was limited to 1,024 characters.", "La leyenda se limitó a 1.024 caracteres."))
      setWinText(d.ui.edLegenda, txtAtual[0 ..< min(txtAtual.len, MAX_LEGENDA_STATUS)])
  true

proc confirmReplaceMedia(d: NewStatusDialog, focoErro: HWND): bool =
  if not confirmarSimNaoAcessivel(d.dlg, d.hFont, t("Novo status", "New status", "Nuevo estado"),
      t("Substituir a mídia atual?", "Replace the current media?", "¿Reemplazar el archivo actual?"),
      t("Não", "No", "No"), t("Sim", "Yes", "Sí")):
    if focoErro != 0: discard SetFocus(focoErro)
    return false
  true

proc mediaAddedText(val: ValidacaoMidiaStatus, caminho: string, deClipboard: bool): string =
  let nome = extractFilename(caminho)
  if deClipboard:
    (if val.tipo == tmsVideo: t("Vídeo colado, ", "Pasted video, ", "Video pegado, ") & nome & t(", adicionado ao status.", ", added to the status.", ", añadido al estado.")
     else: t("Imagem colada, ", "Pasted image, ", "Imagen pegada, ") & nome & t(", adicionada ao status.", ", added to the status.", ", añadida al estado."))
  else:
    (if val.tipo == tmsVideo: t("Vídeo adicionado, ", "Video added, ", "Video añadido, ") & nome & ", " & formatarDuracaoFalada(val.duracaoSeg) & "."
     else: t("Foto adicionada, ", "Photo added, ", "Foto añadida, ") & nome & ".")

proc validarEAplicarMidia(d: NewStatusDialog, caminho: string, deClipboard: bool, focoErro: HWND) =
  if caminho.len == 0: return
  let val = validarArquivoStatus(caminho)
  if not val.ok:
    falar(val.erro)
    if focoErro != 0 and IsWindowEnabled(focoErro) != 0: discard SetFocus(focoErro)
    return

  if d.telaAtual == stTexto:
    if not d.confirmTextToMedia(): return
  elif d.midiaCaminho.len > 0 and d.telaAtual == stMidiaPronta:
    if not d.confirmReplaceMedia(focoErro): return
  elif d.telaAtual == stVoz and not d.confirmarDescarte(): return

  if d.telaAtual == stVoz: d.limparAudioVozTemp()
  elif d.telaAtual == stPrivacidade: discard KillTimer(d.dlg, TIMER_BUSCA_PRIV)
  d.midiaCaminho = caminho
  d.midiaVal = val
  setWinText(d.ui.btnMidiaDet, d.detalhesMidiaTexto())
  let msgFala = mediaAddedText(val, caminho, deClipboard)
  d.telaAtual = stMidiaPronta
  d.atualizarControlesTela(d.ui.btnMidiaDet, msgFala)

proc tratarColarNoDialogo(d: NewStatusDialog, focoAtual: HWND): bool =
  let emCampoTexto = (focoAtual == d.ui.edTexto) or (focoAtual == d.ui.edLegenda) or (focoAtual == d.ui.edPrivBusca)
  var arqs = arquivosDaAreaDeTransferencia()
  if arqs.len == 0 and pastasIgnoradas > 0:
    falar(t("Pastas não são compatíveis com o status do WhatsApp. Use fotos em JPG, PNG ou WebP, ou vídeos em MP4 ou 3GP.",
      "Folders are not supported in WhatsApp status. Use JPG, PNG, or WebP photos, or MP4 or 3GP videos.",
      "Las carpetas no sirven para el estado de WhatsApp. Usa fotos JPG, PNG o WebP, o videos MP4 o 3GP."))
    return true
  var arqEscolhido = if arqs.len > 0: arqs[0] else: ""
  if arqEscolhido.len == 0:
    let temTxt = textoDaAreaDeTransferencia().len > 0
    if not temTxt: arqEscolhido = imagemClipboardParaTemp()
    if arqEscolhido.len == 0:
      if not emCampoTexto:
        falar(t("Nenhuma foto ou vídeo encontrado na área de transferência. Copie um arquivo, arraste ou pressione Enter para procurar no computador.",
          "No photo or video found on the clipboard. Copy a file, drag it, or press Enter to browse the computer.",
          "No hay foto ni video en el portapapeles. Copia un archivo, arrástralo o pulsa Enter para buscar en el computador."))
        return true
      return false
  d.validarEAplicarMidia(arqEscolhido, deClipboard = true,
                       focoErro = (if focoAtual == d.ui.edLegenda: d.ui.edLegenda elif d.midiaCaminho.len > 0: d.ui.btnMidiaTrocar else: focoAtual))
  true

proc openMediaScreen(d: NewStatusDialog) =
  d.telaAtual = if d.midiaCaminho.len > 0: stMidiaPronta else: stMidiaEscolher
  let alvo = if d.telaAtual == stMidiaPronta: d.ui.btnMidiaDet else: d.ui.btnMidiaEscolher
  let falaEnt = if d.telaAtual == stMidiaPronta: d.detalhesMidiaTexto()
                else: t("Escolha um arquivo ou arraste para cá. Pressione Enter para procurar ou Ctrl+V para colar.",
                  "Choose a file or drag it here. Press Enter to browse or Ctrl+V to paste.",
                  "Elige un archivo o arrástralo aquí. Pulsa Enter para buscar o Ctrl+V para pegar.")
  d.atualizarControlesTela(alvo, falaEnt)

proc chooseFile(d: NewStatusDialog, id: int) =
  let alvoFoco = if id == ID_NS_BTN_TROCAR: d.ui.btnMidiaTrocar else: d.ui.btnMidiaEscolher
  let esc = escolherArquivoUnico(d.dlg, "StatusMidia")
  if esc.len > 0: d.validarEAplicarMidia(esc, deClipboard = false, focoErro = alvoFoco)
  else: discard SetFocus(alvoFoco)

proc removeMedia(d: NewStatusDialog) =
  d.midiaCaminho = ""
  d.midiaVal = ValidacaoMidiaStatus()
  d.telaAtual = stMidiaEscolher
  d.atualizarControlesTela(d.ui.btnMidiaEscolher,
    t("Mídia removida. Escolha um arquivo ou arraste para cá. Pressione Enter para procurar ou Ctrl+V para colar.",
      "Media removed. Choose a file or drag it here. Press Enter to browse or Ctrl+V to paste.",
      "Archivo quitado. Elige un archivo o arrástralo aquí. Pulsa Enter para buscar o Ctrl+V para pegar."))

# ---------------------------------------------------------------------------------------------
# Posting
# ---------------------------------------------------------------------------------------------

proc addTextContent(d: NewStatusDialog, payload: JsonNode): bool =
  let txt = getWinText(d.ui.edTexto)
  if txt.strip().len == 0:
    falar(t("Digite um texto antes de publicar.", "Type some text before posting.", "Escribe un texto antes de publicar."))
    discard SetFocus(d.ui.edTexto)
    return false
  if not textoCabeNoLimite(txt, MAX_TEXTO_STATUS):
    falar(t("O texto excede 700 caracteres.", "The text is over 700 characters.", "El texto pasa de 700 caracteres."))
    discard SetFocus(d.ui.edTexto)
    return false
  payload["tipo"] = %"text"
  payload["text"] = %txt
  payload["backgroundColor"] = %CORES_FUNDO_STATUS[d.corIdx].hex
  payload["font"] = %FONTES_STATUS[d.fonteIdx].id
  true

proc addMediaContent(d: NewStatusDialog, payload: JsonNode): bool =
  let val = validarArquivoStatus(d.midiaCaminho)
  if not val.ok:
    falar(val.erro)
    discard SetFocus(d.ui.btnMidiaTrocar)
    return false
  let leg = getWinText(d.ui.edLegenda)
  if not textoCabeNoLimite(leg, MAX_LEGENDA_STATUS):
    falar(t("A legenda ultrapassa 1.024 caracteres.", "The caption is over 1,024 characters.", "La leyenda pasa de 1.024 caracteres."))
    discard SetFocus(d.ui.edLegenda)
    return false
  payload["tipo"] = %(if val.tipo == tmsVideo: "video" else: "image")
  payload["path"] = %d.midiaCaminho
  payload["caption"] = %leg
  true

proc addVoiceContent(d: NewStatusDialog, payload: JsonNode) =
  if d.vozPreviaTocando:
    pararReproducao()
    d.vozPreviaTocando = false
  payload["tipo"] = %"voice"
  payload["path"] = %d.vozArq

proc buildPayload(d: NewStatusDialog, payload: JsonNode): bool =
  ## False when something is missing; the problem was already spoken.
  var audOk = true
  var audErr = ""
  d.audience.preencherPrivacidadePayload(payload, audOk, audErr)
  if not audOk:
    falar(audErr)
    return false

  if d.telaAtual == stTexto:
    return d.addTextContent(payload)
  elif d.telaAtual == stMidiaPronta and d.midiaCaminho.len > 0:
    return d.addMediaContent(payload)
  elif d.telaAtual == stVoz and d.vozEstado == evsPronto and d.vozArq.len > 0:
    d.addVoiceContent(payload)
    return true
  falar(t("Escolha ou grave um conteúdo antes de publicar.", "Choose or record something before posting.", "Elige o graba un contenido antes de publicar."))
  false

proc sendAndWait(d: NewStatusDialog, payload: JsonNode) =
  ## Sends the status and waits for the result, with the controls disabled.
  pubPendente = true
  pubFinalizada = false
  pubOk = false
  pubKind = ""
  pubErro = ""
  falar(t("Publicando...", "Posting...", "Publicando..."))
  for h in d.ui.todosControles:
    if IsWindowVisible(h) != 0: discard EnableWindow(h, FALSE)
  enviarComando(CMD_PUBLICAR_STATUS, $payload)

  var mWait: MSG
  while not pubFinalizada and not modalClosedByX() and IsWindow(d.dlg) != 0 and nextModalMessage(mWait):
    discard TranslateMessage(mWait.addr)
    discard DispatchMessage(mWait.addr)

proc enableControlsAgain(d: NewStatusDialog) =
  for h in d.ui.todosControles:
    if IsWindowVisible(h) != 0: discard EnableWindow(h, TRUE)
  if d.telaAtual == stTexto:
    discard EnableWindow(d.ui.btnTxtPub, if getWinText(d.ui.edTexto).strip().len > 0: TRUE else: FALSE)

proc askTryAgain(d: NewStatusDialog): bool =
  let detalhe = if pubErro.len > 0: "\n" & pubErro else: ""
  falar(t("Não foi possível publicar. Seu conteúdo continua aqui.", "Could not post. Your content is still here.", "No se pudo publicar. Tu contenido sigue aquí."))
  confirmarSimNaoAcessivel(d.dlg, d.hFont, t("Erro ao publicar", "Could not post", "Error al publicar"),
    t("Não foi possível publicar.", "Could not post.", "No se pudo publicar.") & detalhe &
    t("\n\nSeu conteúdo continua aqui.", "\n\nYour content is still here.", "\n\nTu contenido sigue aquí."),
    t("Cancelar", "Cancel", "Cancelar"), t("Tentar novamente", "Try again", "Intentar de nuevo"))

proc publicarAgora(d: NewStatusDialog) =
  var payload = newJObject()
  if not d.buildPayload(payload): return

  while true:
    d.sendAndWait(payload)
    if pubFinalizada and pubOk:
      if d.aoPublicar != nil: d.aoPublicar(pubKind)
      d.encerrarDlg = true
      return

    d.enableControlsAgain()
    if modalClosedByX() or IsWindow(d.dlg) == 0:
      d.encerrarDlg = true
      falar(t("A publicação continua em segundo plano.", "Posting continues in the background.", "La publicación sigue en segundo plano."))
      return
    if not d.askTryAgain():
      discard SetFocus(if d.telaAtual == stTexto: d.ui.btnTxtPub elif d.telaAtual == stMidiaPronta: d.ui.btnMidiaPub else: d.ui.btnVozPub)
      return

# ---------------------------------------------------------------------------------------------
# Voice recording
# ---------------------------------------------------------------------------------------------

proc entrarGravandoStatus(d: NewStatusDialog) =
  d.vozEstado = evsGravando
  d.vozPausada = false
  d.vozSegundos = 0
  setWinText(d.ui.btnVozPausar, t("Pausar", "Pause", "Pausar"))
  discard SetTimer(d.dlg, TIMER_VOZ_NS, 1000, nil)
  d.atualizarControlesTela(d.ui.btnVozPausar)

proc iniciarGravacaoVozStatus(d: NewStatusDialog): bool =
  if d.vozEstado != evsOcioso or gravando:
    falar(t("Já existe uma gravação em andamento.", "A recording is already in progress.", "Ya hay una grabación en curso."))
    return false
  if iniciarGravacao():
    d.entrarGravandoStatus()
    return true
  false

proc finalizarGravacaoParaPronto(d: NewStatusDialog): bool =
  discard KillTimer(d.dlg, TIMER_VOZ_NS)
  let arq = pararGravacao(true)
  d.vozPausada = false
  if arq.len > 0:
    d.vozArq = arq
    d.vozEstado = evsPronto
    setWinText(d.ui.btnVozOuvir, t("Ouvir", "Play", "Escuchar"))
    return true
  d.vozEstado = evsOcioso
  d.atualizarControlesTela(d.ui.btnVozGravar, t("Gravação muito curta. Descartada.", "Recording too short. Discarded.", "Grabación demasiado corta. Descartada."))
  false

proc alternarPausaVozStatus(d: NewStatusDialog) =
  if d.vozEstado == evsGravando and alternarPausaGravacao():
    d.vozPausada = gravacaoPausada
    setWinText(d.ui.btnVozPausar, if d.vozPausada: t("Retomar", "Resume", "Reanudar") else: t("Pausar", "Pause", "Pausar"))

proc alternarGravarVoz(d: NewStatusDialog) =
  if d.vozEstado == evsOcioso:
    discard d.iniciarGravacaoVozStatus()
  elif d.vozEstado == evsGravando and d.finalizarGravacaoParaPronto():
    d.atualizarControlesTela(d.ui.btnVozOuvir, t("Gravação pronta, ", "Recording ready, ", "Grabación lista, ") & formatarDuracaoFalada(d.vozSegundos) & ".")

proc atalhoGravacaoVoz(d: NewStatusDialog) =
  ## Ctrl+R igual à conversa: inicia gravação; se gravando, termina e envia já; se pronta, envia.
  case d.vozEstado
  of evsOcioso:
    if d.telaAtual notin [stMenu, stVoz] and d.temConteudoNaoPublicado():
      if not d.confirmarDescarte(): return
    let previousScreen = d.telaAtual
    d.telaAtual = stVoz
    if not d.iniciarGravacaoVozStatus():   # nothing is lost: stays where it was
      d.telaAtual = previousScreen
      return
    d.midiaCaminho = ""
    d.midiaVal = ValidacaoMidiaStatus()
    if previousScreen == stTexto: setWinText(d.ui.edTexto, "")
    elif previousScreen == stMidiaPronta: setWinText(d.ui.edLegenda, "")
  of evsGravando:
    if d.finalizarGravacaoParaPronto():
      d.atualizarControlesTela(d.ui.btnVozPub)
      d.publicarAgora()
  of evsPronto:
    if d.telaAtual == stVoz:
      d.publicarAgora()

proc togglePreview(d: NewStatusDialog) =
  if d.vozEstado == evsPronto and d.vozArq.len > 0:
    if d.vozPreviaTocando:
      pararReproducao()
      d.vozPreviaTocando = false
      discard KillTimer(d.dlg, TIMER_PREVIA_NS)
      setWinText(d.ui.btnVozOuvir, t("Ouvir", "Play", "Escuchar"))
      falar(t("Parado.", "Stopped.", "Detenido."))
    else:
      var err = ""
      if tocarArquivoLocal(d.vozArq, "status_voz_previa", err):
        d.vozPreviaTocando = true
        setWinText(d.ui.btnVozOuvir, t("Parar prévia", "Stop preview", "Detener vista previa"))
        discard SetTimer(d.dlg, TIMER_PREVIA_NS, 200, nil)
      else:
        falar(t("Não foi possível reproduzir o áudio: ", "Could not play the audio: ", "No se pudo reproducir el audio: ") & err)

# ---------------------------------------------------------------------------------------------
# Computer audio recording
# ---------------------------------------------------------------------------------------------

proc nomeBotaoAudioStatus(d: NewStatusDialog, expandido: bool) =
  definirNomeAcessivel(d.ui.btnVozAudioPc, rotuloAudioSistema(expandido))

proc gravacaoStatusLivre(d: NewStatusDialog): bool =
  if d.vozEstado != evsOcioso or gravando:
    falar(t("Já existe uma gravação em andamento.", "A recording is already in progress.", "Ya hay una grabación en curso."))
    discard SetFocus(d.ui.btnVozAudioPc)
    return false
  true

proc comecarGravacaoComputadorStatus(d: NewStatusDialog) =
  if not d.gravacaoStatusLivre(): return
  if iniciarGravacaoComputador(nsIncluirMinhaVozAudio):
    d.entrarGravandoStatus()
  else:
    discard SetFocus(d.ui.btnVozAudioPc)

proc recordChosenApps(d: NewStatusDialog) =
  let (outcome, pids) = escolherAplicativosAudioStatus(d.dlg, d.hFont)
  if outcome == apoNoApps:
    falar(t("Nenhum aplicativo aberto para gravar.", "No open app to record.", "Ninguna aplicación abierta para grabar."))
    discard SetFocus(d.ui.btnVozAudioPc)
    return
  if outcome == apoNotOpened: return
  d.nomeBotaoAudioStatus(false)
  if outcome == apoCancelled:
    discard SetFocus(d.ui.btnVozAudioPc)
    falar(t("Recolhido.", "Collapsed.", "Contraído."))
    return
  if pids.len == 0:
    discard SetFocus(d.ui.btnVozAudioPc)
    falar(t("Nenhum aplicativo marcado. Recolhido.", "No app checked. Collapsed.", "Ninguna aplicación marcada. Contraído."))
    return
  if not d.gravacaoStatusLivre(): return
  if iniciarGravacaoAplicativos(pids, nsIncluirMinhaVozAudio):
    d.entrarGravandoStatus()
  else:
    discard SetFocus(d.ui.btnVozAudioPc)

proc abrirMenuAudioStatus(d: NewStatusDialog) =
  ## Enter, Espaço ou Ctrl+Shift+R: abre o menu. Não inicia a gravação.
  if not d.gravacaoStatusLivre(): return
  d.nomeBotaoAudioStatus(true)
  falar(t("Expandido.", "Expanded.", "Expandido."))
  let hMenu = CreatePopupMenu()
  discard AppendMenuW(hMenu, MF_STRING, ID_NS_MENU_AUDIO_SISTEMA.UINT_PTR, t("Gravar todo o áudio do sistema", "Record all system audio", "Grabar todo el audio del sistema"))
  discard AppendMenuW(hMenu, MF_STRING, ID_NS_MENU_AUDIO_APPS.UINT_PTR, t("Selecionar aplicativos para gravar", "Select apps to record", "Seleccionar aplicaciones para grabar"))
  discard AppendMenuW(hMenu, MF_SEPARATOR, 0, "")
  let marcaVoz = UINT(MF_STRING) or UINT(if nsIncluirMinhaVozAudio: MF_CHECKED else: MF_UNCHECKED)
  discard AppendMenuW(hMenu, marcaVoz, ID_NS_MENU_AUDIO_VOZ.UINT_PTR, t("Incluir minha voz", "Include my voice", "Incluir mi voz"))
  let cmd = mostrarPopup(d.dlg, hMenu, d.ui.btnVozAudioPc, semVolta = true)
  d.nomeBotaoAudioStatus(false)
  case cmd
  of ID_NS_MENU_AUDIO_VOZ:
    nsIncluirMinhaVozAudio = not nsIncluirMinhaVozAudio
    falar(if nsIncluirMinhaVozAudio: t("Minha voz incluída.", "My voice is included.", "Mi voz está incluida.")
          else: t("Só o áudio do computador, sem a sua voz.", "Only the computer audio, without your voice.", "Solo el audio del computador, sin tu voz."))
    discard SetFocus(d.ui.btnVozAudioPc)
  of ID_NS_MENU_AUDIO_SISTEMA:
    d.comecarGravacaoComputadorStatus()
  of ID_NS_MENU_AUDIO_APPS:
    d.recordChosenApps()
  else:
    falar(t("Recolhido.", "Collapsed.", "Contraído."))
    discard SetFocus(d.ui.btnVozAudioPc)

# ---------------------------------------------------------------------------------------------
# Who can view
# ---------------------------------------------------------------------------------------------

proc preencherListaPrivacidade(d: NewStatusDialog, jidFocar: string = "") =
  let q = getWinText(d.ui.edPrivBusca)
  let selAntes = SendMessageW(d.ui.lstPrivCont, LB_GETCURSEL, 0, 0).int
  let jidAlvo = if jidFocar.len > 0: jidFocar
                elif selAntes >= 0 and selAntes < d.contatosPrivVisiveis.len: d.contatosPrivVisiveis[selAntes].jid
                else: ""
  let chAlvo = chaveCanonicaContato(jidAlvo)
  d.contatosPrivVisiveis = filtrarContatosSalvos(d.audience.contatosPrivTodos, q)
  discard SendMessageW(d.ui.lstPrivCont, WM_SETREDRAW, 0, 0)
  discard SendMessageW(d.ui.lstPrivCont, LB_RESETCONTENT, 0, 0)
  var selNova = 0
  for i, c in d.contatosPrivVisiveis:
    if chAlvo.len > 0 and chaveCanonicaContato(c.jid) == chAlvo: selNova = i
    listaAdicionar(d.ui.lstPrivCont, (if d.audience.contatoMarcado(c): t("Marcado, ", "Checked, ", "Marcado, ") else: "") & c.nomeCompleto)
  if d.contatosPrivVisiveis.len > 0:
    discard SendMessageW(d.ui.lstPrivCont, LB_SETCURSEL, selNova.WPARAM, 0)
  setWinText(d.ui.lblPrivContag, textoContagemContatos(d.contatosPrivVisiveis.len))
  discard SendMessageW(d.ui.lstPrivCont, WM_SETREDRAW, 1, 0)
  discard InvalidateRect(d.ui.lstPrivCont, nil, TRUE)

proc selecionarModoPriv(d: NewStatusDialog, alvo: HWND, manterMarcado: bool = true) =
  let mudouFoco = GetFocus() != alvo
  if manterMarcado:
    for c in d.ui.checksPriv: setChecked(c, c == alvo)
  elif isChecked(alvo):
    for c in d.ui.checksPriv:
      if c != alvo: setChecked(c, false)
  d.audience.modoPriv =
    if isChecked(d.ui.chkPrivExc): mpsExceto
    elif isChecked(d.ui.chkPrivApenas): mpsApenas
    else: mpsContatos
  d.preencherListaPrivacidade()
  d.atualizarControlesTela(alvo)
  anunciarCheckboxPriv(alvo, sempre = not mudouFoco)

proc focarListaPrivContatos(d: NewStatusDialog) =
  if d.contatosPrivVisiveis.len > 0 and IsWindowEnabled(d.ui.lstPrivCont) != 0:
    discard SetFocus(d.ui.lstPrivCont)
    discard SendMessageW(d.ui.lstPrivCont, LB_SETCURSEL, 0, 0)
    if not leitorDeTelaAtivo(): falar(listaTexto(d.ui.lstPrivCont, 0))
  else:
    falar(t("Nenhum contato encontrado.", "No contact found.", "Ningún contacto encontrado."))

proc alternarContatoPrivSelecionado(d: NewStatusDialog) =
  let sel = SendMessageW(d.ui.lstPrivCont, LB_GETCURSEL, 0, 0).int
  if sel < 0 or sel >= d.contatosPrivVisiveis.len: return
  let c = d.contatosPrivVisiveis[sel]
  let marcado = not d.audience.contatoMarcado(c)
  d.audience.definirContatoMarcado(c, marcado)
  discard SendMessageW(d.ui.lstPrivCont, WM_SETREDRAW, 0, 0)
  listaSubstituir(d.ui.lstPrivCont, sel, (if marcado: t("Marcado, ", "Checked, ", "Marcado, ") else: "") & c.nomeCompleto)
  discard SendMessageW(d.ui.lstPrivCont, LB_SETCURSEL, sel.WPARAM, 0)
  discard SendMessageW(d.ui.lstPrivCont, WM_SETREDRAW, 1, 0)
  discard InvalidateRect(d.ui.lstPrivCont, nil, TRUE)
  falar((if marcado: t("Marcado, ", "Checked, ", "Marcado, ") else: t("Desmarcado, ", "Unchecked, ", "Desmarcado, ")) & c.nomeCompleto)

proc openPrivacyScreen(d: NewStatusDialog, id: int) =
  d.telaOrigemPriv = d.telaAtual
  d.btnOrigemPriv = if id == ID_NS_BTN_PRIV_T: d.ui.btnTxtPriv elif id == ID_NS_BTN_PRIV_M: d.ui.btnMidiaPriv else: d.ui.btnVozPriv
  d.telaAtual = stPrivacidade
  setChecked(d.ui.chkPrivCont, d.audience.modoPriv == mpsContatos)
  setChecked(d.ui.chkPrivExc, d.audience.modoPriv == mpsExceto)
  setChecked(d.ui.chkPrivApenas, d.audience.modoPriv == mpsApenas)
  setWinText(d.ui.edPrivBusca, "")
  d.preencherListaPrivacidade()
  let fIni = if d.audience.modoPriv == mpsExceto: d.ui.chkPrivExc elif d.audience.modoPriv == mpsApenas: d.ui.chkPrivApenas else: d.ui.chkPrivCont
  d.atualizarControlesTela(fIni, t("Quem pode ver. ", "Who can view. ", "Quién puede ver. ") & getWinText(fIni) & t(", marcado.", ", checked.", ", marcado."))

proc leavePrivacyScreen(d: NewStatusDialog) =
  discard KillTimer(d.dlg, TIMER_BUSCA_PRIV)
  d.telaAtual = d.telaOrigemPriv
  d.atualizarControlesTela(d.btnOrigemPriv, t("Quem pode ver, ", "Who can view, ", "Quién puede ver, ") & d.audience.rotuloPrivacidade() & ".")

proc confirmarPrivacidade(d: NewStatusDialog) =
  if not d.ui.algumModoPrivMarcado():
    falar(t("Marque uma opção com a barra de espaço ou Enter.", "Check an option with Space or Enter.", "Marca una opción con la barra espaciadora o Enter."))
    discard SetFocus(d.ui.chkPrivCont)
    return
  var audOk = true
  var audErr = ""
  d.audience.preencherPrivacidadePayload(nil, audOk, audErr)
  if not audOk:
    falar(audErr & t(" Use a barra de espaço na lista para marcar.", " Use Space in the list to check.", " Usa la barra espaciadora en la lista para marcar."))
    if IsWindowEnabled(d.ui.lstPrivCont) != 0: discard SetFocus(d.ui.lstPrivCont)
    elif IsWindowEnabled(d.ui.edPrivBusca) != 0: discard SetFocus(d.ui.edPrivBusca)
  else:
    d.leavePrivacyScreen()

proc handlePrivacySearch(d: NewStatusDialog) =
  ## The search text changed.
  d.preencherListaPrivacidade()
  mostrarCtrl(d.ui.lstPrivCont, d.audience.modoPriv != mpsContatos and d.contatosPrivVisiveis.len > 0)
  discard SetTimer(d.dlg, TIMER_BUSCA_PRIV, 450, nil)

proc handlePrivacyList(d: NewStatusDialog, code: int) =
  if code == LBN_SELCHANGE_NS and not leitorDeTelaAtivo():
    let sel = SendMessageW(d.ui.lstPrivCont, LB_GETCURSEL, 0, 0).int
    if sel >= 0: falar(listaTexto(d.ui.lstPrivCont, sel))
  elif code == 2: # LBN_DBLCLK
    d.alternarContatoPrivSelecionado()

# ---------------------------------------------------------------------------------------------
# Commands of the controls
# ---------------------------------------------------------------------------------------------

proc handleCommand(d: NewStatusDialog, id, code: int) =
  case id
  of ID_NS_ED_TEXTO:
    if code == EN_CHANGE_NS: d.sincronizarEstadoTexto()
  of ID_NS_PRIV_BUSCA:
    if code == EN_CHANGE_NS and d.telaAtual == stPrivacidade: d.handlePrivacySearch()
  of ID_NS_PRIV_LISTA: d.handlePrivacyList(code)
  of ID_NS_MENU_TEXTO:
    d.telaAtual = stTexto
    d.atualizarControlesTela(d.ui.edTexto, t("Texto do status, limite de 700 caracteres.", "Status text, 700 character limit.", "Texto del estado, límite de 700 caracteres."))
  of ID_NS_MENU_MIDIA: d.openMediaScreen()
  of ID_NS_MENU_VOZ:
    d.telaAtual = stVoz
    d.atualizarControlesTela(d.ui.btnVozGravar, t("Status de voz. Mensagem de voz.", "Voice status. Voice message.", "Estado de voz. Mensaje de voz."))
  of ID_NS_MENU_FECHAR, ID_NS_BTN_CANC_T, ID_NS_BTN_CANC_M0, ID_NS_BTN_CANC_M1, ID_NS_BTN_CANC_V:
    if d.confirmarDescarte(): d.encerrarDlg = true
  of ID_NS_BTN_EMOJIS_T: d.abrirEmojisPara(d.ui.edTexto)
  of ID_NS_BTN_EMOJIS_L: d.abrirEmojisPara(d.ui.edLegenda)
  of ID_NS_BTN_COR:   d.ciclarCorOuFonte(true, 1)
  of ID_NS_BTN_FONTE: d.ciclarCorOuFonte(false, 1)
  of ID_NS_BTN_PRIV_T, ID_NS_BTN_PRIV_M, ID_NS_BTN_PRIV_V: d.openPrivacyScreen(id)
  of ID_NS_PRIV_CONT: d.selecionarModoPriv(d.ui.chkPrivCont, manterMarcado = false)
  of ID_NS_PRIV_EXC:  d.selecionarModoPriv(d.ui.chkPrivExc, manterMarcado = false)
  of ID_NS_PRIV_APENAS: d.selecionarModoPriv(d.ui.chkPrivApenas, manterMarcado = false)
  of ID_NS_PRIV_OK:   d.confirmarPrivacidade()
  of ID_NS_BTN_ESCOLHER, ID_NS_BTN_TROCAR: d.chooseFile(id)
  of ID_NS_BTN_REMOVER: d.removeMedia()
  of ID_NS_BTN_DETALHES:
    falar(d.detalhesMidiaTexto())
  of ID_NS_BTN_VOZ_REC, ID_NS_BTN_VOZ_PAR:
    d.alternarGravarVoz()
  of ID_NS_BTN_VOZ_PC:
    d.abrirMenuAudioStatus()
  of ID_NS_BTN_VOZ_PAU:
    d.alternarPausaVozStatus()
  of ID_NS_BTN_VOZ_OUV: d.togglePreview()
  of ID_NS_BTN_VOZ_REG:
    d.limparAudioVozTemp()
    d.alternarGravarVoz()
  of ID_NS_BTN_VOZ_DESC:
    d.limparAudioVozTemp()
    d.atualizarControlesTela(d.ui.btnVozGravar, t("Gravação descartada.", "Recording discarded.", "Grabación descartada."))
  of ID_NS_BTN_PUB_T, ID_NS_BTN_PUB_M, ID_NS_BTN_PUB_V:
    d.publicarAgora()
  else: discard

# ---------------------------------------------------------------------------------------------
# Keyboard. The handlers return true when the message is already handled.
# ---------------------------------------------------------------------------------------------

proc handleExitKey(d: NewStatusDialog, msg: MSG, k: KeyPress): bool =
  ## Alt+F4 and Esc.
  if msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4:
    if d.confirmarDescarte(): d.encerrarDlg = true
    return true

  if msg.wParam == VK_ESCAPE and not k.rep:
    if d.telaAtual == stPrivacidade:
      d.leavePrivacyScreen()
      return true
    if d.telaAtual == stVoz and d.vozEstado != evsOcioso:
      let estavaGravando = d.vozEstado == evsGravando
      d.limparAudioVozTemp()
      d.atualizarControlesTela(d.ui.btnVozGravar)
      falar(if estavaGravando: t("Cancelado.", "Cancelled.", "Cancelado.")
            else: t("Gravação descartada.", "Recording discarded.", "Grabación descartada."))
      return true
    if d.confirmarDescarte(): d.encerrarDlg = true
    return true

proc handleShortcut(d: NewStatusDialog, msg: MSG, k: KeyPress): bool =
  ## Shortcuts with Ctrl, and Shift+Insert.
  if k.ctrlOn and k.shiftOn and not k.altOn and msg.wParam == ord('R').WPARAM:
    if not k.rep and k.foco == d.ui.btnVozAudioPc and d.telaAtual == stVoz and d.vozEstado == evsOcioso:
      d.abrirMenuAudioStatus()
    return true

  if k.ctrlOn and not k.altOn and not k.shiftOn and msg.wParam == ord('R').WPARAM:
    if not k.rep and d.telaAtual != stPrivacidade:
      d.atalhoGravacaoVoz()
    return true

  if k.ctrlOn and k.shiftOn and not k.altOn and msg.wParam == ord('E').WPARAM and not k.rep:
    if d.telaAtual == stTexto:
      d.abrirEmojisPara(d.ui.edTexto)
      return true
    elif d.telaAtual == stMidiaPronta:
      d.abrirEmojisPara(d.ui.edLegenda)
      return true

  if not k.altOn and ((k.ctrlOn and msg.wParam == ord('V').WPARAM) or (k.shiftOn and not k.ctrlOn and msg.wParam == VK_INSERT)):
    if not k.rep and d.tratarColarNoDialogo(k.foco): return true

  if k.ctrlOn and not k.altOn and not k.shiftOn and msg.wParam == ord('A').WPARAM and
     k.foco in [d.ui.edTexto, d.ui.edLegenda, d.ui.edPrivBusca]:
    discard SendMessageW(k.foco, EM_SETSEL, 0, -1)
    return true

  if k.ctrlOn and not k.altOn and msg.wParam == VK_RETURN and not k.rep:
    if d.telaAtual in [stTexto, stMidiaPronta] or (d.telaAtual == stVoz and d.vozEstado == evsPronto):
      d.publicarAgora()
    return true

proc moveTab(d: NewStatusDialog, k: KeyPress) =
  let ord = d.ordemTabAtual()
  if ord.len > 0 and not k.rep:
    let ix = ord.find(k.foco)
    let prox = if ix < 0: 0 else: ciclarIndice(ix, (if k.shiftOn: -1 else: 1), ord.len)
    discard SetFocus(ord[prox])
    if not leitorDeTelaAtivo(): falar(d.ui.textoFocoAtual(ord[prox]))

proc handlePrivacyArrow(d: NewStatusDialog, msg: MSG, foco: HWND, dirSeta: int): bool =
  if foco in d.ui.checksPriv:
    let prox = d.ui.checksPriv[ciclarIndice(d.ui.checksPriv.find(foco), dirSeta, d.ui.checksPriv.len)]
    discard SetFocus(prox)
    if not leitorDeTelaAtivo(): falar(d.ui.textoFocoAtual(prox))
    return true
  if foco == d.ui.edPrivBusca and msg.wParam == VK_DOWN:
    d.focarListaPrivContatos()
    return true
  if foco == d.ui.lstPrivCont and msg.wParam == VK_UP and SendMessageW(d.ui.lstPrivCont, LB_GETCURSEL, 0, 0).int <= 0:
    discard SetFocus(d.ui.edPrivBusca)
    if not leitorDeTelaAtivo(): falar(t("Pesquisar contatos", "Search contacts", "Buscar contactos"))
    return true

proc handleArrow(d: NewStatusDialog, msg: MSG, foco: HWND): bool =
  let dirSeta = if msg.wParam in [VK_UP.WPARAM, VK_LEFT.WPARAM]: -1 else: 1
  if d.telaAtual == stMenu:
    let ord = d.ordemTabAtual()
    let prox = if ord.find(foco) < 0: 0 else: ciclarIndice(ord.find(foco), dirSeta, ord.len)
    discard SetFocus(ord[prox])
    if not leitorDeTelaAtivo(): falar(getWinText(ord[prox]))
    return true
  if d.telaAtual == stTexto and (foco == d.ui.btnTxtCor or foco == d.ui.btnTxtFonte):
    d.ciclarCorOuFonte(foco == d.ui.btnTxtCor, dirSeta)
    return true
  if d.telaAtual == stPrivacidade:
    return d.handlePrivacyArrow(msg, foco, dirSeta)

proc handleEnter(d: NewStatusDialog, foco: HWND, shiftOn: bool): bool =
  if foco == d.ui.edTexto or foco == d.ui.edLegenda:
    if not shiftOn:
      if foco == d.ui.edTexto and getWinText(d.ui.edTexto).strip().len == 0:
        falar(t("Digite um texto antes de publicar.", "Type some text before posting.", "Escribe un texto antes de publicar."))
      else:
        d.publicarAgora()
      return true
  elif foco == d.ui.edPrivBusca and d.telaAtual == stPrivacidade:
    d.focarListaPrivContatos()
    return true
  elif foco == d.ui.lstPrivCont and d.telaAtual == stPrivacidade:
    d.confirmarPrivacidade()
    return true
  elif foco != 0:
    discard SendMessageW(foco, BM_CLICK, 0, 0)
    return true

proc handleKeyDown(d: NewStatusDialog, msg: MSG, foco: HWND): bool =
  let k = KeyPress(foco: foco,
                   rep: (msg.lParam and (1 shl 30)) != 0,
                   shiftOn: (GetKeyState(VK_SHIFT) and 0x8000) != 0,
                   ctrlOn: (GetKeyState(VK_CONTROL) and 0x8000) != 0,
                   altOn: (GetKeyState(VK_MENU) and 0x8000) != 0)

  if d.handleExitKey(msg, k): return true
  if d.handleShortcut(msg, k): return true

  if msg.wParam == VK_TAB and not k.ctrlOn and not k.altOn:
    d.moveTab(k)
    return true

  let ehSeta = msg.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM, VK_LEFT.WPARAM, VK_RIGHT.WPARAM]
  if ehSeta and not k.ctrlOn and not k.altOn and d.handleArrow(msg, foco): return true

  if d.telaAtual == stPrivacidade and foco == d.ui.lstPrivCont and msg.wParam == VK_SPACE and not k.rep:
    d.alternarContatoPrivSelecionado()
    return true

  if msg.wParam == VK_RETURN and not k.rep and d.handleEnter(foco, k.shiftOn): return true

  if d.telaAtual == stVoz and d.vozEstado == evsGravando and not k.ctrlOn and not k.altOn and msg.wParam == VK_SPACE:
    if not k.rep: d.alternarPausaVozStatus()
    return true

  if msg.wParam == VK_SPACE and not k.rep and foco notin [d.ui.edTexto, d.ui.edLegenda, d.ui.edPrivBusca, d.ui.lstPrivCont] and foco != 0:
    discard SendMessageW(foco, BM_CLICK, 0, 0)
    return true

# ---------------------------------------------------------------------------------------------
# Window loop, opening and closing
# ---------------------------------------------------------------------------------------------

proc reloadContactsIfRequested(d: NewStatusDialog) =
  ## The address book changed while the window was open.
  if precisaRecarregarContatosNs:
    precisaRecarregarContatosNs = false
    d.audience.contatosPrivTodos = filtrarContatosSalvos(contatosNsAtualizados)
    if d.telaAtual == stPrivacidade:
      d.preencherListaPrivacidade()
      if d.audience.modoPriv != mpsContatos:
        d.atualizarControlesTela(GetFocus())

proc handleDroppedFile(d: NewStatusDialog) =
  let arqDrop = takeDroppedFile()
  if arqDrop.len > 0:
    d.validarEAplicarMidia(arqDrop, deClipboard = false,
                           focoErro = (if d.midiaCaminho.len > 0: d.ui.btnMidiaTrocar else: d.ui.btnMidiaEscolher))

proc handleTimer(d: NewStatusDialog, timer: WPARAM) =
  if timer == TIMER_VOZ_NS and d.vozEstado == evsGravando and not d.vozPausada:
    inc d.vozSegundos
    if d.vozSegundos mod 10 == 0: falar($d.vozSegundos & t(" segundos.", " seconds.", " segundos."), false)
    if d.vozSegundos >= MAX_DURACAO_VIDEO_STATUS_SEG: d.alternarGravarVoz()
  elif timer == TIMER_PREVIA_NS and d.vozPreviaTocando and not tocando:
    d.vozPreviaTocando = false
    discard KillTimer(d.dlg, TIMER_PREVIA_NS)
    setWinText(d.ui.btnVozOuvir, t("Ouvir", "Play", "Escuchar"))
  elif timer == TIMER_BUSCA_PRIV:
    discard KillTimer(d.dlg, TIMER_BUSCA_PRIV)
    if d.telaAtual == stPrivacidade and IsWindowVisible(d.ui.lstPrivCont) != 0:
      falar(textoContagemContatos(d.contatosPrivVisiveis.len))

proc runLoop(d: NewStatusDialog) =
  var msg: MSG
  darTeclas(d.dlg)
  while not d.encerrarDlg and IsWindow(d.dlg) != 0 and nextModalMessage(msg):
    traduzirTeclaAcesso(d.dlg, msg)
    d.reloadContactsIfRequested()
    d.handleDroppedFile()

    if msg.message == WM_TIMER and msg.hwnd == d.dlg:
      d.handleTimer(msg.wParam)
      continue

    let foco = GetFocus()
    if msg.message in [WM_KEYDOWN.UINT, WM_SYSKEYDOWN.UINT] and d.handleKeyDown(msg, foco): continue

    if msg.message == WM_CHAR and msg.wParam == VK_RETURN.WPARAM and (foco == d.ui.edTexto or foco == d.ui.edLegenda):
      if (GetKeyState(VK_SHIFT) and 0x8000) == 0: continue

    if IsDialogMessage(d.dlg, msg.addr) == 0:
      discard TranslateMessage(msg.addr)
      discard DispatchMessage(msg.addr)
    d.sincronizarEstadoTexto()
    # The X asks before discarding, like Esc. The question clears the X request when it closes.
    if modalClosedByX() and not d.encerrarDlg and d.confirmarDescarte(): d.encerrarDlg = true

proc resetSharedState(contatosSalvos: seq[ItemContatoUi]) =
  pubPendente = false
  pubFinalizada = false
  pubOk = false
  pubKind = ""
  pubErro = ""
  discard takeDroppedFile()
  precisaRecarregarContatosNs = false
  contatosNsAtualizados = contatosSalvos

proc showFirstScreen(d: NewStatusDialog, pai: HWND) =
  d.atualizarControlesTela(d.ui.btnMenuTexto)
  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(d.dlg)
  discard SetFocus(d.ui.btnMenuTexto)
  if not leitorDeTelaAtivo():   # a screen reader already says the title and "dialog"
    falar(t("Novo status, diálogo.", "New status, dialog.", "Nuevo estado, diálogo."))

proc abrirNovoStatusDialogo*(pai: HWND, hFont: HFONT,
                             contatosSalvos: seq[ItemContatoUi],
                             aoPublicar: CbStatusPublicado) =
  ## Abre o diálogo modal acessível "Novo status" (Texto, Foto ou vídeo, Voz, Privacidade).
  if pai == 0: return
  if dlgNovoStatus != 0 and IsWindow(dlgNovoStatus) != 0:
    discard SetForegroundWindow(dlgNovoStatus)
    return

  resetSharedState(contatosSalvos)
  let d = NewStatusDialog(hFont: hFont, aoPublicar: aoPublicar, telaAtual: stMenu, telaOrigemPriv: stTexto)
  let m = iniciarModalNs(pai, t("Novo status", "New status", "Nuevo estado"), 560, 490,
    proc(id, code: int) =
      if d.ready: d.handleCommand(id, code),
    comDrag = true)
  if m.dlg == 0: return
  d.dlg = m.dlg
  dlgNovoStatus = d.dlg
  d.ui = createNewStatusControls(d.dlg, hFont)
  d.btnOrigemPriv = d.ui.btnTxtPriv
  d.audience.contatosPrivTodos = filtrarContatosSalvos(contatosNsAtualizados)
  d.ready = true

  d.showFirstScreen(pai)
  d.runLoop()

  discard KillTimer(d.dlg, TIMER_BUSCA_PRIV)
  if not pubPendente: d.limparAudioVozTemp()   # still posting: the file is being read
  dlgNovoStatus = 0
  finalizarModalNs(d.dlg, pai, (if pubOk: 0.HWND else: m.focoAntes), m.prevProc, m.prevCb, comDrag = true)
  if pubOk:
    falar(t("Status publicado.", "Status posted.", "Estado publicado."))
