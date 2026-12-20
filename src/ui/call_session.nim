## Life of a call on this computer: ringing, announcements, the entry in the call history and the end.

import winim/lean
import std/[atomics, strutils, times]
import acessibilidade, call_screen, call_shortcuts, call_state, chamadas, i18n, registroligacoes, somdopc, sons,
  videochamada, wppapi

const
  ANNOUNCEMENT_DELAY_MS = 150   ## a fala sai depois de a janela mudar (título, lista e foco): antes, o leitor a cortava

var
  peopleInCall: seq[string]             ## quem participou da ligação em curso (vai para o registro)
  pendingAnnouncements: seq[string]          ## entradas e saídas a falar no próximo ID_TIMER_ANNOUNCEMENTS

proc startRinging*() =
  somChamadaIniciar(if call.grupo: scRecebendoGrupo else: scRecebendo)
  ringingSince = epochTime()

proc stopRinging*() =
  ## Para o loop da ligação (toque recebido ou tom de chamada) na hora.
  somChamadaParar()

proc rememberPerson*(id: string) =
  let c = canonicoLigacao(id)
  if c.len > 0 and c notin peopleInCall and not souEu(c, ""): peopleInCall.add c

proc recordCall(motivo: string) =
  ## Guarda a ligação que está terminando. Sem id, ela nem chegou a sair; entrar de novo sem conseguir não conta.
  if not call.ativa or call.id.len == 0 or (call.reentrada and call.conectouEm <= 0): return
  if not call.grupo: rememberPerson(call.peer)
  let agora = epochTime()
  let conectou = call.conectouEm > 0
  enviarComando(CMD_LIGACOES_GRAVAR, codificar(RegistroLigacao(
    id: call.id, peer: (if call.grupo: "" else: call.peer), grupoId: call.grupoId,
    criador: (if call.direcao == dirEntrada: call.peer else: ""), pessoas: peopleInCall,
    t: int64(if call.inicio > 0: call.inicio else: agora),
    duracaoSeg: (if conectou: int(agora - call.conectouEm) else: 0),
    feita: call.direcao == dirSaida and not call.reentrada, video: call.video, grupo: call.grupo or peopleInCall.len > 1,
    resultado: resultadoLocal(call.direcao, conectou, ending, motivo), daqui: true)))

proc dropAnnouncements() =
  pendingAnnouncements.setLen(0)
  discard KillTimer(callWindow, ID_TIMER_ANNOUNCEMENTS)

proc speakAnnouncements*() =
  let texto = pendingAnnouncements.join(" ")
  dropAnnouncements()
  if call.ativa and texto.len > 0: falar(texto, false)

proc announceLater*(frases: openArray[string]) =
  ## Entradas e saídas da ligação. Falar na hora não serve: a janela ainda vai trocar o título, refazer a lista
  ## e talvez o foco, e o leitor de tela lê isso no lugar do anúncio. Mudanças juntas saem numa fala só.
  if frases.len == 0: return
  pendingAnnouncements.add frases
  if SetTimer(callWindow, ID_TIMER_ANNOUNCEMENTS, ANNOUNCEMENT_DELAY_MS, nil) == 0: speakAnnouncements()

proc finishCall*(texto: string, motivo = "") =
  ## Encerra a ligação na tela: para os loops e toca o som de fim (uma vez), solta os atalhos e a vaga da
  ## ligação, guarda o registro, esconde a janela e fala o texto.
  recordCall(motivo)
  peopleInCall.setLen(0)
  midiaReconectando.store(false)
  cancelarSeletorSomPc()
  pararSomPc()
  participants.setLen(0)
  waiting.setLen(0)
  isCallAdmin = false
  rowOrder.setLen(0)
  presence = PresencaChamada()
  announcementsAfterJoining.setLen(0)
  peopleChangedAt = 0.0
  dropAnnouncements()
  # Ligação feita que ninguém atendeu: som de "não atendeu" do WhatsApp no lugar do de fim.
  somChamadaFim(semResposta = call.direcao == dirSaida and call.conectouEm <= 0 and motivo in ["missed", "unavailable"])
  liberarChamada()
  for a in AcaoAtalho: releaseShortcut(a)
  pararVideo()
  call = Chamada()
  videoParticipantId = ""
  wantsCamera = false
  videoStarted = false
  cameraStartedByApp = false
  updateStage()
  requesting = false
  requestName = ""
  answering = false
  ending = false
  hideCallWindow()
  if texto.len > 0: falar(texto)

proc endText*(): string =
  if call.direcao == dirEntrada and call.fase == faseRecebendo: t("Ligação recusada.", "Call declined.", "Llamada rechazada.")
  elif call.fase in {faseChamando, faseTocando}: t("Ligação cancelada.", "Call cancelled.", "Llamada cancelada.")
  else: t("Ligação encerrada.", "Call ended.", "Llamada finalizada.")
