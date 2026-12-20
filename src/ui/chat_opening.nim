## Opens a chat.

import winim/lean
import std/[strutils, tables]
import wppapi, audio, message_tools, mentions, contact_rules, group_rules, group_actions, meta_ai_rules, chat_list,
  saved_contacts, i18n
import chat_access, chat_header, chat_layout, chat_list_state, chat_windows, community_groups_list,
  group_state, media_state, mention_picker, mention_state, message_history, message_rows, open_chat_state,
  typing_state, voice_playback, voice_recording

proc abrirChat*(id, nome: string) =
  ## Abre uma conversa (da lista ou a partir de uma mensagem de grupo). Conversa particular com quem não está
  ## salvo: o título é o número e o perfil ("~Nome") fica como dado secundário do cabeçalho.
  if id != retornoNovaConversa.chat: retornoNovaConversa = ("", "", "", "", HWND(0))   # foi para outra conversa
  sairModoEnvio(false)
  fecharSeletorMencoes(false)
  guardarRascunho()
  mencoesAtivas.setLen(0)
  msgIdAguardandoDownload = ""
  pararReproducao()
  pararMidiaChat()
  descartarVoz(false, false)
  resetarHistorico()
  chatAbertoId = id
  chatAbertoNome = nome
  block naoLidas:
    let ix = chats.find(id)
    naoLidasAoEntrar = if ix >= 0: chats[ix].unread else: 0
  historicoVisitado = false
  if not ehGrupoId(id):
    # Nome que veio de um grupo ("+55 11 99999-9999 ~Ana"): mostra só "~Ana" e guarda o número para os Dados.
    let ident = lerNome(nome)
    chatAbertoNome = nomeParaMostrar(nome)
    let jLid = if id.endsWith("@lid"): normalizarJidContato(id) else: ""
    if jLid.len > 0 and ident.fone.len > 0 and jLid notin lidPhones:
      lidPhones[jLid] = digitosTelefone(ident.fone)
    let ix = chats.find(id)
    if soNumero(chatAbertoNome) and ix >= 0 and chats[ix].name.len > 0:
      chatAbertoNome = chats[ix].name      # a lista já pode saber o nome
  block comunidade:
    let ix = chats.find(id)
    let chat = if ix >= 0: chats[ix] else: Chat(id: id)
    let paiCom = chat.communityId
    comNomeAberta = chat.communityName
    comAvisos = chat.communityKind == COMMUNITY_ANNOUNCEMENTS and paiCom.len > 0
    chatSoAdmin = comAvisos or (chat.communityKind == COMMUNITY_GROUP and chat.adminsOnly) or
                  (chat.isGroup and grupoMetaCache.getOrDefault(id).soAdminsEnviam)   # "only admins send" group
    comMapa.setLen(0)
    comPaiAberta = if comAvisos: paiCom else: ""
    comAdmin = ""
    comAvisouLeitura = false
    comIds.setLen(0)
    comNomes.setLen(0)
    comPart.setLen(0)
    comPedido.setLen(0)
    if chatSoAdmin and comCache.hasKey(id): carregarComunidade(comCache[id], id)
    elif chatSoAdmin and not comAvisos and grupoParticipantesCache.getOrDefault(id, @[]).len > 0:
      comAdmin = if grupoAdminCache.getOrDefault(id, false): "1" else: "0"   # já se sabe se sou admin
  fixadasChat.setLen(0)
  fixadasEventos = 0
  atualizarFixadasUI()
  msgsAtuais.setLen(0)
  linhaMsg.setLen(0)
  ultimoPayloadMsgs = ""
  msgPrimeiraCarga = true
  aguardaPrimeiroPayload = true

  let rascunho = rascunhos.getOrDefault(chatAbertoId, "")
  mencoesAtivas = rascunhosMencoes.getOrDefault(chatAbertoId, @[])
  sincronizarMencoesNoTexto(mencoesAtivas, rascunho)
  definirTextoEditSilencioso(rascunho)
  buscaConvTermo = ""
  buscaConvUltimoId = ""
  if ehGrupoId(chatAbertoId):
    grupoParticipantesAberto = grupoParticipantesCache.getOrDefault(chatAbertoId, @[])
    grupoSouAdminAberto = grupoAdminCache.getOrDefault(chatAbertoId, false)
    grupoMetaAberto = grupoMetaCache.getOrDefault(chatAbertoId)
  else:
    grupoParticipantesAberto.setLen(0)
    grupoSouAdminAberto = false
    grupoMetaAberto = MetaGrupoUI()
  reconstruirMapaNomesChatAberto()

  # O histórico local não é montado aqui. Num grupo, dezenas de linhas na lista visível fazem o NVDA
  # tratar cada item na hora e a interface só volta a falar depois de vários segundos. O foco vai
  # para o campo primeiro; a carga entra na fila (WM_CARGA_HISTORICO) e a lista fica oculta enquanto enche.
  listaAviso(t("Carregando...", "Loading...", "Cargando..."))

  mostrarPainelMsg(true)
  atualizarBotaoReproduzir()
  chatAbertoProprio = ehConversaPropria(chatAbertoId)
  statusContatoAberto = ""
  digitandoAberto = ""
  atualizarTextoCabecalho()
  atualizarComunidadeUI()
  if chatSoAdmin: enviarComando(CMD_COMUNIDADE, chatAbertoId & SEP_CAMPO & (if comAvisos: comPaiAberta else: chatAbertoId))

  enviarComando(CMD_ABRIR, chatAbertoId & SEP_CAMPO &
    (if ehGrupoId(chatAbertoId): "1" else: "0") & SEP_CAMPO & chatAbertoNome)
  enviarComando(CMD_PRESENCA, chatAbertoId)
  if not ehGrupoId(chatAbertoId) and not chatAbertoProprio and not ehRoboWhatsApp(chatAbertoId) and
     not infoContato(chatAbertoId).recadoCarregado:
    pedirInfoContato(chatAbertoId)   # recado e grupos em comum, em segundo plano (depois da presença)
  enviarComando(CMD_LISTAR_FIXADAS, chatAbertoId & SEP_CAMPO & (if ehGrupoId(chatAbertoId): "1" else: "0"))

  # Campo primeiro, para digitar na hora. Shift+Tab cai no histórico, na mais antiga não lida.
  if somenteLeituraCom():
    irParaUltimaMensagem()
    avisarSomenteLeitura()
  else:
    focarComposicao()
  if hwndPai != 0: discard PostMessageW(hwndPai, UINT(WM_CARGA_HISTORICO), 0, 0)

proc carregarHistoricoLocal*() =
  ## Chamado depois que a abertura já devolveu o foco. Se o thread já mandou as mensagens, não substitui.
  if chatAbertoId.len == 0 or ultimoPayloadMsgs.len > 0: return
  let id = chatAbertoId
  let local = payloadMsgsLocal(id, MSGS_POR_PAGINA)
  if chatAbertoId != id or ultimoPayloadMsgs.len > 0: return
  if local.len > 0: preencherMsgs(local)
  elif linhaMsg.len == 0:
    listaAviso(t("Carregando...", "Loading...", "Cargando..."))
