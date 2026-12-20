## The call in progress and what every part of its window reads: the call itself, who is in it, the
## controls of the window and the names of people. Rules and texts are in core/chamadas.nim.

import winim/lean
import std/strutils
import chamadas, i18n, somdopc, videochamada
from winutil import setWinText
from neonize_ffi import neonizeMaoLevantadaDisponivel
from mencoes import pareceTelefone

const
  ID_TIMER* = 7
  ID_TIMER_RECORDS* = 8
  ID_TIMER_ANNOUNCEMENTS* = 9
  ID_SHORTCUT_BASE* = 9100
  WIDTH_2_BUTTONS* = 480
  HEIGHT_COMPACT* = 270

var
  resolverNome*: proc(id: string): string {.nimcall.} = nil
    ## Quem conhece os contatos (chatview.nim): id do WhatsApp -> nome. Vazio = não sei.
  ehProprio*: proc(id: string): bool {.nimcall.} = nil
    ## Quem conhece os contatos (chatview.nim): true quando o id é o do próprio usuário.
  callWindow*, titleLabel*, statusLabel*, hintLabel*, mainButton*, endButton*, cameraButton*, pcSoundButton*, addButton*, handButton*: HWND
  approveButton*, declineButton*: HWND   ## aprovar / recusar quem está selecionado em "Aguardando aprovação"
  participantsLabel*, participantsList*: HWND        ## "Participantes da ligação"
  waitingLabel*, waitingList*: HWND      ## "Aguardando aprovação" (chamada por link; só com alguém esperando)
  waiting*: seq[PessoaEspera]               ## quem pediu para entrar (só o host recebe a lista)
  isCallAdmin*: bool                   ## o servidor disse que você administra esta chamada (sala de espera)
  rowOrder*: seq[int]                    ## linha da lista -> índice em `participantes` (mãos levantadas no topo)
  callFont*: HFONT
  participants*: seq[ParticipanteChamada] ## os outros da chamada em grupo (vazio = ligação 1:1)
  presence*: PresencaChamada               ## quem já estava conectado, para anunciar só quem entra
  announcementsAfterJoining*: seq[string]         ## entradas e saídas enquanto a sua entrada ainda conecta
  peopleChangedAt* = 0.0                  ## última entrada ou saída: os microfones não são falados logo depois
  videoPanel*, ownVideoPanel*: HWND                ## palco: vídeo do outro lado e miniatura da sua câmera
  mainWindow*: HWND                           ## janela principal do LiteZapp
  previousWindow*: HWND = 0               ## janela ativa antes da tela da ligação (restauração de foco Win32)
  previousControl*: HWND = 0              ## controle com foco antes da tela da ligação (leitura imediata no NVDA)
  call*: Chamada                           ## ligação em curso (call.ativa)
  requesting* = false                         ## pedido de ligar enviado, servidor ainda não respondeu
  requestName*, requestTarget*: string
  requestedAt* = 0.0
  answering* = false                       ## o usuário pediu para atender (aguardando o servidor)
  ending* = false                      ## o usuário pediu para recusar/cancelar/encerrar
  endingSince* = 0.0
  ringingSince* = 0.0                        ## início do toque (recebida) ou do pedido (feita): vigia do tempo máximo
  shownSecond* = -1
  generation* = 0                             ## geração da reserva desta ligação (vai com LIGAR/ENCERRAR)
  windowCreated* = false
  videoMode* = false                       ## janela grande, com o palco
  wantsCamera* = false                     ## ligar a câmera assim que a ligação tiver id
  videoStarted* = false                   ## chamada de vídeo conectada: câmera de cada lado já decidida
  cameraStartedByApp* = false                ## câmera ligada sozinha ao atender (a falha fala outro texto)
  videoParticipantId* = ""                ## G3: id do participante cujo vídeo está selecionado no palco em grupo

proc keyDown*(vk: int): bool = (GetKeyState(vk.int32) and 0x8000) != 0

proc unknownContact*(): string = t("Contato desconhecido", "Unknown contact", "Contacto desconocido")

proc nameOf*(id: string): string =
  if id.len == 0: return ""
  if resolverNome != nil:
    try: result = resolverNome(id)
    except Exception: result = ""
  if result.len == 0:
    let u = id.split('@')[0]
    var soDigitos = u.len > 0
    for c in u:
      if c notin Digits: soDigitos = false
    result = if soDigitos and not id.endsWith("@lid") and not id.endsWith("@g.us"): "+" & u
             else: unknownContact()

proc isUnknown(n: string): bool = n.len == 0 or n == unknownContact() or pareceTelefone(n)

proc nomeParticipante*(p: ParticipanteChamada): string =
  ## Padrão do WhatsApp: o nome salvo (pelo lid ou pelo telefone); senão o nome que a pessoa definiu,
  ## "~Ana +55 ..." (quem entra pelo navegador, sem conta, só "~Ana"); senão o número.
  result = nameOf(p.id)
  if isUnknown(result) and p.pn.len > 0:
    let n = nameOf(p.pn)
    if not isUnknown(n) or result == unknownContact(): result = n
  if isUnknown(result):
    let perfil = if p.perfil.len > 0: p.perfil else: perfilConhecido(p.id, p.pn)
    if perfil.len > 0: result = nomePeloPerfil(perfil, p.pn)

proc souEu*(id, pn: string): bool =
  ehProprio != nil and (ehProprio(id) or (pn.len > 0 and ehProprio(pn)))

proc hasParticipants*(): bool = call.ativa and participants.len > 0

proc hasWaiting*(): bool = call.ativa and waiting.len > 0

proc focusInWaiting*(): bool =
  ## Foco na lista "Aguardando aprovação" ou nos botões Aprovar / Recusar logo depois dela.
  GetFocus() in [waitingList, approveButton, declineButton]

proc participantAtRow*(linha: int): int =
  ## Linha da lista "Participantes da ligação" -> índice em `participantes` (-1 = nenhum).
  if linha >= 0 and linha < rowOrder.len and rowOrder[linha] < participants.len: rowOrder[linha] else: -1

proc selectedParticipant*(): int = participantAtRow(int(SendMessageW(participantsList, LB_GETCURSEL, 0, 0)))

proc waitingName*(p: PessoaEspera): string = nomeParticipante(ParticipanteChamada(id: p.id, pn: p.pn, perfil: p.perfil))

proc setText*(w: HWND, t: string) =
  if w != 0: setWinText(w, t)   # mantém a tecla de acesso dos botões

proc isShown*(w: HWND): bool = w != 0 and IsWindowVisible(w) != 0

proc hasVideo*(): bool =
  ## Chamada de vídeo, ou alguém com a câmera ligada: só então há vídeo para ver.
  call.ativa and (call.video or temVideo(call))

proc canRaiseHand*(): bool =
  ## Levantar a mão: só em chamada em grupo conectada (na de duas pessoas não há a quem pedir a vez).
  call.ativa and call.fase == faseEmLigacao and call.id.len > 0 and (call.grupo or participants.len > 0) and
    neonizeMaoLevantadaDisponivel()

proc chamadaAtiva*(): bool = call.ativa or requesting
