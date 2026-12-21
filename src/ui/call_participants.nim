## Participants of a group call: the list, adding people, the menu of each one, raised hands and the
## announcements of who joins and leaves. Adding someone to a call of two makes it a group call.

import winim/lean
import std/[strutils, times]
import accessibility, call_screen, call_session, call_state, calls, contact_rules, chat_menu_actions, forward_dialog, i18n,
  app_log, pc_sound, sounds, call_video, wppapi
from winutil import escaparTecla
from neonize_ffi import neonizeAdicionarParticipanteDisponivel, neonizeMaoLevantadaDisponivel
from message_popup import mostrarPopup

var
  contatosLigacao*: proc(): seq[ItemContatoUi] {.nimcall.} = nil
    ## Quem conhece os contatos (chatview.nim): a lista já carregada, para "Adicionar participante".
  abrirConversaLigacao*: proc(id, nome: string) {.nimcall.} = nil
    ## Quem mostra as conversas (chatview.nim): "Abrir conversa com..." no menu do participante.

proc dropListWhenAlone() =
  ## Ligação 1:1 em que ninguém mais entrou (convite que não saiu, recusado ou não atendido): sobra só a pessoa
  ## da ligação e a lista some; a janela volta a ser a da ligação com ela (padrão do WhatsApp).
  if call.grupo: return
  for p in participants:
    if p.estado != epConectado: return
  if participants.len <= 1: participants.setLen(0)

proc focusParticipant(i: int) =
  let linha = rowOrder.find(i)
  if linha < 0 or not isShown(participantsList): return
  discard SendMessageW(participantsList, LB_SETCURSEL, WPARAM(linha), 0)
  discard SetFocus(participantsList)

proc addParticipants*() =
  ## Botão "Adicionar participante": escolhe um contato e o convida. Na 1:1, a ligação vira chamada em grupo.
  if not podeAdicionarParticipante(call):
    if call.ativa: falar(t("Atenda a ligação para adicionar participantes.", "Answer the call to add participants.", "Contesta la llamada para añadir participantes."))
    return
  if not neonizeAdicionarParticipanteDisponivel():
    falar(t("Esta versão do Neonize não adiciona participantes. Atualize a DLL da pasta bin.", "This version of Neonize doesn't add participants. Update the DLL in the bin folder.", "Esta versión de Neonize no añade participantes. Actualiza la DLL de la carpeta bin."))
    return
  let lista = if contatosLigacao != nil: contatosLigacao() else: @[]
  if lista.len == 0:
    enviarComando(CMD_LISTAR_CONTATOS)
    falar(t("Carregando os contatos. Tente de novo em instantes.", "Loading contacts. Try again in a moment.", "Cargando los contactos. Inténtalo de nuevo en unos instantes."))
    return
  var ids, nomes: seq[string]
  for c in lista:
    if c.jid.len == 0 or c.jid == call.peer or acharParticipante(participants, c.jid) >= 0 or souEu(c.jid, ""):
      continue
    ids.add c.jid
    nomes.add(if c.nomeCompleto.len > 0: c.nomeCompleto else: nameOf(c.jid))
  if ids.len == 0:
    falar(t("Não há outros contatos para adicionar.", "There are no other contacts to add.", "No hay otros contactos para añadir."))
    return
  let vagas = vagasNaChamada(participants.len,
                             (if participants.len == 0 and not call.grupo and call.peer.len > 0: 1 else: 0),
                             limiteDaChamada(call))
  if vagas == 0:
    falar(t("A ligação já está no limite de ", "The call is already at the limit of ", "La llamada ya está en el límite de ") & $limiteDaChamada(call) & t(" pessoas.", " people.", " personas."))
    return
  # Padrão do WhatsApp: Espaço marca vários ("Selecionado, Nome"); Enter adiciona os marcados (ou o da lista).
  let escolha = escolherDestinos(callWindow, callFont, ids, nomes, "", titulo = ROTULO_ADICIONAR_PARTICIPANTE,
                                 rotuloOk = ROTULO_ADICIONAR_A_LIGACAO, participantes = true, limite = vagas)
  if escolha.len == 0 or not podeAdicionarParticipante(call):   # cancelou, ou a ligação acabou com o diálogo aberto
    if call.ativa: discard SetFocus(addButton)
    return
  if participants.len == 0 and not call.grupo and call.peer.len > 0:   # 1:1: a pessoa da ligação entra na lista
    participants.add ParticipanteChamada(id: call.peer, estado: epConectado, mudo: call.outroMudo, local: true)
  let primeiro = participants.len
  for alvo in escolha:
    if acharParticipante(participants, alvo) >= 0: continue
    participants.add ParticipanteChamada(id: alvo, estado: epLigando, local: true, desde: epochTime())
    enviarComando(CMD_CHAMADA_ADICIONAR, call.id & SEP_CH & alvo)
  updateScreen()
  if participants.len > primeiro:
    focusParticipant(primeiro)   # o leitor de tela lê "Nome — Ligando..."

proc announceAfterJoining*() =
  ## Entradas e saídas do instante em que você entrava: ditas antes, "Você entrou na ligação." as cortaria.
  if announcementsAfterJoining.len == 0: return
  announceLater(announcementsAfterJoining)
  announcementsAfterJoining.setLen(0)

proc onParticipants*(texto: string) =
  ## Lista nova da DLL: atualiza os estados e fala quem entrou, recusou, não atendeu ou saiu.
  var frases: seq[string]
  let entrando = call.fase == faseConectando and (call.reentrada or call.direcao == dirEntrada)
  if not call.grupo and call.peer.len > 0: comecarPresenca(presence, call.peer)
  for m in aplicarListaParticipantes(participants, texto, souEu, epochTime()):
    if m.tipo in {mpEntrou, mpAtendeu, mpVoltou, mpSaiu}: peopleChangedAt = epochTime()
    if not deveAnunciar(presence, m, call.fase): continue
    let t = textoMudancaParticipante(nomeParticipante(m.p), m.tipo)
    if call.grupo and not entrando:
      if m.tipo in {mpEntrou, mpAtendeu}: tocarSom(sEntrouChamada)
      elif m.tipo == mpSaiu: tocarSom(sSaiuChamada)
    if t.len > 0:
      if anuncioEspera(call, m.tipo): announcementsAfterJoining.add t
      else: frases.add t
  atualizarPresenca(presence, participants)
  for p in participants:              # inclusive quem foi chamado e não atendeu; convite local pode nem ter saído
    if not p.local: rememberPerson(if p.pn.len > 0: p.pn else: p.id)
  # Quem recusar ou não atender sai só da lista: a ligação continua com quem já está nela.
  dropListWhenAlone()
  updateScreen()
  announceLater(frases)
  if videoParticipantId.len > 0 and acharParticipante(participants, videoParticipantId) < 0:
    videoParticipantId = ""
    updateScreen()

proc watchParticipant(idx: int) =
  ## G3: seleciona o participante `idx` da lista para exibir o vídeo dele no palco, anunciando com falar().
  if not call.ativa or call.id.len == 0 or idx < 0 or idx >= participants.len: return
  let p = participants[idx]
  let nome = nomeParticipante(p)
  if p.estado != epConectado:
    falar(nome & t(" ainda não está conectado na ligação.", " isn't connected to the call yet.", " todavía no está en la llamada."))
    return
  if not selecionarVideoParticipanteDisponivel():
    falar(t("Esta versão da DLL não seleciona vídeo por participante.", "This version of the DLL can't select video by participant.", "Esta versión de la DLL no selecciona el video por participante."))
    return
  let alvo = if p.id.len > 0 and p.pn.len > 0: p.id & "," & p.pn
             elif p.id.len > 0: p.id
             else: p.pn
  let erro = mostrarVideoDe(call.id, alvo)
  if erro.len > 0:
    escreverLog("LIGACAO video participante: " & erro)
    falar(t("Não foi possível trocar o vídeo para ", "Couldn't switch the video to ", "No se pudo cambiar el video a ") & nome & ".")
    return
  videoParticipantId = if p.id.len > 0: p.id else: p.pn
  if call.video:
    call.cameraOutro = true
  fillParticipants()
  updateScreen()
  falar(textoVerVideoDe(nome))

proc contactOf(p: ParticipanteChamada): string =
  ## O número (conversa e bloqueio usam o telefone); sem ele, o lid.
  if p.pn.len > 0: p.pn else: p.id

proc openParticipantChat(i: int) =
  if i < 0 or i >= participants.len: return
  if abrirConversaLigacao == nil: return
  let p = participants[i]
  abrirConversaLigacao(canonicoLigacao(contactOf(p)), nomeParticipante(p))

proc blockParticipant(i: int) =
  ## Pede confirmação (chat_menu_actions): bloqueado, o contato não liga nem manda mensagens para você.
  if i < 0 or i >= participants.len: return
  let p = participants[i]
  alternarBloqueioContato(callWindow, canonicoLigacao(contactOf(p)), nomeParticipante(p))

proc canModerate(): bool =
  ## Silenciar e Remover: só para quem administra a chamada em grupo (quem a começou ou criou o link). O servidor
  ## tem a palavra final: se recusar, a resposta é falada (onModeration).
  call.ativa and (call.grupo or call.porLink) and not call.naEspera and
    (isCallAdmin or call.direcao == dirSaida)

proc moderateParticipant(i: int, acao: string) =
  ## "mute": pede ao aparelho da pessoa que desligue o microfone (ela ouve o aviso e pode religar, como no
  ## WhatsApp). "remove": pergunta antes e tira a pessoa da chamada.
  if i < 0 or i >= participants.len or call.id.len == 0: return
  let p = participants[i]
  let nome = nomeParticipante(p)
  if acao == "remove" and MessageBoxW(callWindow, perguntaRemover(nome), t("Remover", "Remove", "Quitar"),
                                      MB_YESNO or MB_ICONQUESTION or MB_DEFBUTTON2) != IDYES:
    return
  enviarComando(CMD_CHAMADA_MODERAR, call.id & SEP_CH & p.id & SEP_CH & acao)
  falar(textoModeracaoEnviada(acao, nome))

proc onModeration*(id, acao: string, aceito: bool) =
  ## Resposta do servidor a Silenciar/Remover. Silenciar aceito não fala aqui: o aviso "Fulano silenciado"
  ## vem quando o aparelho da pessoa desliga o microfone.
  let i = acharParticipante(participants, id)
  let nome = if i >= 0: nomeParticipante(participants[i]) else: ""
  if not aceito: falar(textoModeracaoFalhou(acao, nome))
  elif acao == "remove" and nome.len > 0: falar(textoRemovidoDaChamada(nome))

proc showParticipantMenu*() =
  ## Aplicações na lista de participantes, como no WhatsApp: Ver vídeo (só com vídeo na chamada), Silenciar e
  ## Remover (administrador da chamada, também para o convidado do navegador), Abrir conversa com... e Bloquear
  ## (só de quem tem conta: o convidado do navegador não tem conversa nem dá para bloquear).
  let i = selectedParticipant()
  if i < 0: return
  let p = participants[i]
  let nome = nomeParticipante(p)
  let moderar = canModerate() and p.estado == epConectado
  if p.convidado and not hasVideo() and not moderar:
    falar(nome & t(" entrou pelo navegador, sem conta do WhatsApp.", " joined from a browser, without a WhatsApp account.", " entró desde el navegador, sin cuenta de WhatsApp."))
    return
  let menu = CreatePopupMenu()
  if menu == 0: return
  if hasVideo():
    let flags = if p.estado == epConectado and selecionarVideoParticipanteDisponivel(): UINT(MF_STRING)
                else: UINT(MF_STRING or MF_GRAYED)
    discard AppendMenuW(menu, flags, 1, rotuloVerVideoDe(escaparTecla(nome)))
  if moderar:
    discard AppendMenuW(menu, if p.mudo: UINT(MF_STRING or MF_GRAYED) else: UINT(MF_STRING), 4, rotuloSilenciar(escaparTecla(nome)))
    discard AppendMenuW(menu, MF_STRING, 5, rotuloRemover(escaparTecla(nome)))
  if not p.convidado:
    if abrirConversaLigacao != nil:
      discard AppendMenuW(menu, MF_STRING, 2, t("Abrir conversa com ", "Open chat with ", "Abrir chat con ") & escaparTecla(nome))
    let contato = canonicoLigacao(contactOf(p))
    discard AppendMenuW(menu, MF_STRING, 3, (if contatoBloqueado(contato): t("Desbloquear ", "Unblock ", "Desbloquear ")
                                             else: t("Bloquear ", "Block ", "Bloquear ")) & escaparTecla(nome))
  case mostrarPopup(callWindow, menu)
  of 1: watchParticipant(i)
  of 2: openParticipantChat(i)
  of 3: blockParticipant(i)
  of 4: moderateParticipant(i, "mute")
  of 5: moderateParticipant(i, "remove")
  else: discard

proc activateParticipant*() =
  ## Enter (ou clique duplo) num participante: com vídeo na chamada, mostra o dele; na de voz, abre o menu.
  if hasVideo(): watchParticipant(selectedParticipant())
  else: showParticipantMenu()

proc onHand*(peer, detalhe: string) =
  ## Evento "hand": "levantou,eu". A sua confirma o atalho da mão; a dos outros reordena a lista e é falada.
  let f = detalhe.split(',')
  let levantou = f.len > 0 and f[0] == "1"
  if (f.len > 1 and f[1] == "1") or souEu(peer, ""):
    if call.minhaMao != levantou:
      call.minhaMao = levantou
      setText(handButton, handLabel(levantou))
      falar(textoMinhaMao(levantou))
    return
  let i = acharParticipante(participants, peer)
  if i < 0 or not marcarMao(participants, i, levantou): return
  fillParticipants()
  falar(textoMao(nomeParticipante(participants[i]), levantou), false)

proc toggleHand*() =
  ## Atalho da mão (Ctrl+H): levanta ou abaixa a sua mão. A fala sai quando a DLL confirma (onHand).
  if not call.ativa: return
  if not neonizeMaoLevantadaDisponivel():
    falar(t("Esta versão da DLL não levanta a mão. Atualize a DLL da pasta bin.", "This version of the DLL can't raise your hand. Update the DLL in the bin folder.", "Esta versión de la DLL no levanta la mano. Actualiza la DLL de la carpeta bin."))
    return
  if not canRaiseHand():
    falar(t("Levantar a mão só funciona em chamada em grupo já conectada.", "Raising your hand only works in a connected group call.", "Levantar la mano solo funciona en una llamada grupal ya conectada."))
    return
  enviarComando(CMD_CHAMADA_MAO, call.id & SEP_CH & (if call.minhaMao: "0" else: "1"))

proc onParticipantMuted*(id: string, mudo: bool) =
  let i = acharParticipante(participants, id)
  if i < 0 or participants[i].mudo == mudo: return
  participants[i].mudo = mudo
  fillParticipants()
  if deveFalarMudo(participants[i], call.conectouEm, peopleChangedAt, epochTime()):
    falar(textoMudoParticipante(nomeParticipante(participants[i]), mudo), false)

proc onAddFailed*(id, texto: string) =
  let i = acharParticipante(participants, id)
  let nome = if i >= 0: nomeParticipante(participants[i]) else: nameOf(id)
  if i >= 0 and "already connected" in texto:
    # Já está na chamada: fica na lista como conectado, não preso em "Ligando...".
    participants[i].estado = epConectado
    participants[i].local = false
  elif i >= 0 and participants[i].local: participants.delete(i)
  dropListWhenAlone()
  updateScreen()
  falar(textoFalhaAdicionar(nome, texto))   # o erro em si já foi para o log (logarFalhaLigacao)

proc expireInvites*() =
  ## Convite que nunca apareceu na lista do servidor: depois de TEMPO_MAX_CONVITE_SEG, "não atendeu".
  var i = participants.high
  var mudou = false
  while i >= 0:
    let p = participants[i]
    if p.local and p.estado == epLigando and epochTime() - p.desde > TEMPO_MAX_CONVITE_SEG:
      participants.delete(i)
      mudou = true
      announceLater([textoMudancaParticipante(nomeParticipante(p), mpNaoAtendeu)])
    dec i
  if mudou:
    dropListWhenAlone()
    updateScreen()
