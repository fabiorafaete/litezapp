## "Waiting for approval" of a call link (you are the host). Control A approves the selected person,
## Control R or Delete declines and Control Shift A approves everyone who fits.

import winim/lean
import std/times
import accessibility, call_screen, call_session, call_state, calls, i18n, pc_sound, shortcut_names,
  shortcut_rules, sounds, call_video, wppapi
from message_popup import mostrarPopup

proc focusAfterWaiting() =
  ## A fila esvaziou: o foco vai para os participantes (ou para o primeiro botão, sem lista).
  if GetActiveWindow() != callWindow: return
  if isShown(participantsList):
    if SendMessageW(participantsList, LB_GETCURSEL, 0, 0) < 0: discard SendMessageW(participantsList, LB_SETCURSEL, 0, 0)
    discard SetFocus(participantsList)
  else: discard SetFocus(if isShown(mainButton): mainButton else: endButton)

proc seatsLeft(): int =
  ## Quantos ainda cabem na chamada (o limite do servidor menos você e quem já está nela).
  vagasNaChamada(participants.len, 0, limiteDaChamada(call))

proc resolveWaiting(i: int, aprovar: bool) =
  ## Aprova ou recusa espera[i] e já a tira da fila; a próxima lista do servidor confirma.
  let p = waiting[i]
  enviarComando(CMD_CHAMADA_APROVAR, call.id & SEP_CH & p.id & SEP_CH & (if aprovar: "1" else: "0"))
  waiting.delete(i)

proc afterApproval(focoNaEspera: bool) =
  ## O foco volta à lista (a próxima pessoa fica selecionada); sem ninguém, vai para os participantes.
  updateScreen()
  if waiting.len == 0:
    if focoNaEspera: focusAfterWaiting()
  elif focoNaEspera: discard SetFocus(waitingList)

proc approveSelected*(aprovar: bool) =
  ## Control A (aprovar), Control R ou Delete (recusar) ou o menu sobre a pessoa selecionada na lista de espera.
  let i = int(SendMessageW(waitingList, LB_GETCURSEL, 0, 0))
  if not call.ativa or call.id.len == 0 or i < 0 or i >= waiting.len: return
  if aprovar and seatsLeft() == 0:
    falar(TEXTO_CHAMADA_CHEIA)
    return
  let nome = waitingName(waiting[i])
  let focoNaEspera = focusInWaiting()
  resolveWaiting(i, aprovar)
  afterApproval(focoNaEspera)
  falar(textoAprovacao(nome, aprovar))

proc approveAll*() =
  ## Control Shift A: aprova, na ordem de chegada, quantos couberem na chamada.
  if not call.ativa or call.id.len == 0 or waiting.len == 0: return
  let vagas = seatsLeft()
  if vagas == 0:
    falar(TEXTO_CHAMADA_CHEIA)
    return
  let focoNaEspera = focusInWaiting()
  let aprovados = min(vagas, waiting.len)
  for _ in 0 ..< aprovados: resolveWaiting(0, true)
  afterApproval(focoNaEspera)
  falar(textoAprovouTodos(aprovados, waiting.len))

proc showWaitingMenu*(hwnd: HWND) =
  let i = int(SendMessageW(hwnd, LB_GETCURSEL, 0, 0))
  if i < 0 or i >= waiting.len: return
  let menu = CreatePopupMenu()
  if menu == 0: return
  discard AppendMenuW(menu, MF_STRING, 1, t("Aprovar", "Approve", "Aprobar") & menuKeys(saApprove))
  discard AppendMenuW(menu, MF_STRING, 2, t("Recusar", "Decline", "Rechazar") & menuKeys(saDeclineWaiting))
  if waiting.len > 1:
    discard AppendMenuW(menu, MF_STRING, 3, t("Aprovar todos", "Approve all", "Aprobar a todos") & menuKeys(saApproveAll))
  case mostrarPopup(callWindow, menu)
  of 1: approveSelected(true)
  of 2: approveSelected(false)
  of 3: approveAll()
  else: discard

proc onWaitingRoom*(texto: string) =
  ## Lista nova da sala de espera (evento "waiting"): mostra ou esconde a lista, toca e fala quem pediu.
  var admin, euNaEspera = false
  let nova = lerSalaEspera(texto, admin, euNaEspera)
  if admin: isCallAdmin = true
  let focoNaEspera = focusInWaiting()
  if call.porLink and euNaEspera != call.naEspera:
    # Você entrou pelo link de outra pessoa: aguarda o criador aprovar; ao sair da espera, a entrada foi aprovada.
    call.naEspera = euNaEspera
    ringingSince = epochTime()          # o prazo para conectar conta de novo depois da aprovação
    updateScreen()
    falar(if euNaEspera: TEXTO_AGUARDANDO_HOST else: TEXTO_ENTRADA_APROVADA)
  let novos = if admin: novasNaEspera(waiting, nova) else: @[]
  waiting = if admin: nova else: @[]
  updateScreen()
  if novos.len > 0:
    tocarSom(sNovaNaConversa)
    var nomes: seq[string]
    for p in novos: nomes.add waitingName(p)
    announceLater([textoPedidosEntrada(nomes, waiting.len)])
  if waiting.len == 0 and focoNaEspera: focusAfterWaiting()
