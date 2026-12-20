## "New status": builds the request, sends it and waits for the answer of the server.

import winim/lean
import std/[json, strutils]
import accessibility, audio, i18n, new_status_state, new_status_controls, status_audience, status_modal, status_rules,
  winutil
from wppapi import enviarComando, CMD_PUBLICAR_STATUS

proc notificarPublicacaoStatus*(ok: bool, kind, erroMsg: string) =
  ## Chamado pelo laço de eventos da janela principal ao chegar EV_STATUS_PUBLICADO.
  if not postPending: return
  postPending = false
  if openDialog == 0:   # closed while posting: the result is only spoken
    falar(if ok: t("Status publicado.", "Status posted.", "Estado publicado.")
          else: t("Não foi possível publicar o status. ", "Could not post the status. ", "No se pudo publicar el estado. ") & erroMsg)
    return
  postFinished = true
  postOk = ok
  postKind = kind
  postError = erroMsg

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
  postPending = true
  postFinished = false
  postOk = false
  postKind = ""
  postError = ""
  falar(t("Publicando...", "Posting...", "Publicando..."))
  for h in d.ui.todosControles:
    if IsWindowVisible(h) != 0: discard EnableWindow(h, FALSE)
  enviarComando(CMD_PUBLICAR_STATUS, $payload)

  var mWait: MSG
  while not postFinished and not modalClosedByX() and IsWindow(d.dlg) != 0 and nextModalMessage(mWait):
    discard TranslateMessage(mWait.addr)
    discard DispatchMessage(mWait.addr)

proc enableControlsAgain(d: NewStatusDialog) =
  for h in d.ui.todosControles:
    if IsWindowVisible(h) != 0: discard EnableWindow(h, TRUE)
  if d.telaAtual == stTexto:
    discard EnableWindow(d.ui.btnTxtPub, if getWinText(d.ui.edTexto).strip().len > 0: TRUE else: FALSE)

proc askTryAgain(d: NewStatusDialog): bool =
  let detalhe = if postError.len > 0: "\n" & postError else: ""
  falar(t("Não foi possível publicar. Seu conteúdo continua aqui.", "Could not post. Your content is still here.", "No se pudo publicar. Tu contenido sigue aquí."))
  confirmarSimNaoAcessivel(d.dlg, d.hFont, t("Erro ao publicar", "Could not post", "Error al publicar"),
    t("Não foi possível publicar.", "Could not post.", "No se pudo publicar.") & detalhe &
    t("\n\nSeu conteúdo continua aqui.", "\n\nYour content is still here.", "\n\nTu contenido sigue aquí."),
    t("Cancelar", "Cancel", "Cancelar"), t("Tentar novamente", "Try again", "Intentar de nuevo"))

proc postNow*(d: NewStatusDialog) =
  var payload = newJObject()
  if not d.buildPayload(payload): return

  while true:
    d.sendAndWait(payload)
    if postFinished and postOk:
      if d.aoPublicar != nil: d.aoPublicar(postKind)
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
