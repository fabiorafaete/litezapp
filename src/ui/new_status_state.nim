## What the "New status" window has in hand, which controls each screen shows and what is lost on closing.

import winim/lean
import std/[os, strutils]
import accessibility, audio, contact_rules, i18n, new_status_controls, question_dialog, status_audience, status_rules, winutil

const
  TIMER_VOICE*          = 11.UINT_PTR
  TIMER_PREVIEW*        = 12.UINT_PTR
  TIMER_PRIVACY_SEARCH* = 13.UINT_PTR

type
  NewStatusScreen* = enum
    stMenu, stTexto, stMidiaEscolher, stMidiaPronta, stVoz, stPrivacidade

  VoiceState* = enum
    evsOcioso, evsGravando, evsPronto

  CbStatusPublicado* = proc(tipo: string) {.closure.}

  ## Everything one open "New status" window needs. Created per call, so nothing leaks to the next one.
  NewStatusDialog* = ref object
    dlg*: HWND
    hFont*: HFONT
    aoPublicar*: CbStatusPublicado
    ready*: bool                     ## the controls exist: commands are handled from now on
    encerrarDlg*: bool               ## ends the loop
    ui*: NewStatusControls
    telaAtual*, telaOrigemPriv*: NewStatusScreen
    btnOrigemPriv*: HWND             ## gets the focus back when the privacy screen closes
    corIdx*, fonteIdx*: int
    textoAnterior*: string
    avisou650*, avisou700*: bool
    midiaCaminho*: string
    midiaVal*: ValidacaoMidiaStatus
    vozArq*: string
    vozEstado*: VoiceState
    vozPausada*, vozPreviaTocando*: bool
    vozSegundos*: int
    audience*: StatusAudience
    contatosPrivVisiveis*: seq[ItemContatoUi]   ## same order as the rows of lstPrivCont

var
  openDialog*: HWND = 0
  postPending*, postFinished*, postOk* = false
  postKind*, postError* = ""

proc nextIndex*(atual, delta, total: int): int {.inline.} =
  if total <= 0: 0 else: (atual + delta + total) mod total

proc visibleControls(d: NewStatusDialog): seq[HWND] =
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

proc tabOrder*(d: NewStatusDialog): seq[HWND] =
  for h in d.visibleControls():
    if h notin [d.ui.lblTexto, d.ui.lblMidiaDica, d.ui.lblLegenda, d.ui.lblPrivTit, d.ui.lblPrivBusca, d.ui.lblPrivContag] and
       IsWindowEnabled(h) != 0:
      result.add h

proc updateScreen*(d: NewStatusDialog, focar: HWND = 0, anuncio: string = "") =
  let vis = d.visibleControls()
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

proc discardRecording*(d: NewStatusDialog) =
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
  discard KillTimer(d.dlg, TIMER_VOICE)
  discard KillTimer(d.dlg, TIMER_PREVIEW)

proc hasUnpostedContent*(d: NewStatusDialog): bool =
  (d.telaAtual == stTexto and getWinText(d.ui.edTexto).strip().len > 0) or
    d.midiaCaminho.len > 0 or getWinText(d.ui.edLegenda).strip().len > 0 or
    d.vozEstado != evsOcioso or d.vozArq.len > 0

proc confirmDiscard*(d: NewStatusDialog): bool =
  if not d.hasUnpostedContent(): return true
  askQuestion(d.dlg, t("Novo status", "New status", "Nuevo estado"),
    t("Descartar o conteúdo deste status?", "Discard this status?", "¿Descartar el contenido de este estado?"),
    "", t("Descartar", "Discard", "Descartar"), t("Continuar editando", "Keep editing", "Seguir editando"))
