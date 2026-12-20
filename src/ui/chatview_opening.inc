## Part of chatview.nim (`include`: same module, same variables and same order).
## Opening a chat: from the list, from a message, or a new one (Ctrl+N), and the way back.

proc abrirTelaComunidade(idx: int)   # chatview_acoes.inc

var retornoNovaConversa: tuple[chat, chatAntes, nomeAntes, selAntes: string, focoAntes: HWND]
  ## Conversa aberta pelo Ctrl+N e onde o usuário estava antes: ao fechá-la (Esc), o foco volta para lá.

proc guardarRascunho() =
  ## Text and mentions not sent yet stay for the next time this chat opens. Channels have no message field.
  if chatAbertoId.len == 0 or chatAbertoId.endsWith("@newsletter"): return
  rascunhos[chatAbertoId] = getWinText(hwndEditMsg)
  if mencoesAtivas.len > 0: rascunhosMencoes[chatAbertoId] = mencoesAtivas
  else: rascunhosMencoes.del(chatAbertoId)

proc abrirChat(id, nome: string) =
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
    if jLid.len > 0 and ident.fone.len > 0 and jLid notin mapaLidFoneUi:
      mapaLidFoneUi[jLid] = digitosTelefone(ident.fone)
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

proc abrirConversaSelecionada*() =
  let linha = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  if hwndTabs != 0 and SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == TAB_STATUS:
    if linha < 0 or linha >= statusGruposVisiveis.len:
      falar(textoContagemStatus())
      return
    abrirJanelaStatusComGrupo(hwndPai, statusGruposVisiveis[linha])
    return
  if abaCanaisAtiva():
    abrirCanalSelecionado()
    return
  if linha < 0 or linha >= chatVisiveis.len:
    return
  let idx = chatVisiveis[linha]
  if idx == ROW_LOCKED_ENTRY:
    entrarTrancadas()
    return
  if idx == ROW_LOCKED_EXIT:
    sairTrancadas()
    return
  if idx == ROW_NO_CHAT:
    if linha < listaConvIds.len: openCall(hwndPai, hwndListConv, listaConvIds[linha])
    return
  if idx < chats.len and SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == TAB_COMMUNITIES:
    abrirTelaComunidade(idx)
    return
  if idx >= chats.len:
    let k = idx - chats.len
    if k < buscaContatos.len:
      let c = buscaContatos[k]
      let nomeC = contactName(c)
      abrirChat(c.jid, nomeC)
      falar(t("Conversa com ", "Chat with ", "Chat con ") & nomeC & ".")
    return
  abrirChat(chats[idx].id, chats[idx].name)

proc abrirConversaDoAutor(m: MsgUi): bool =
  ## Grupo: abre a conversa particular com quem enviou a mensagem (salvo ou não nos contatos).
  let jid = autorDaMsg(m)
  if jid.len == 0:
    falar(t("Não foi possível identificar o autor desta mensagem.", "Could not identify who sent this message.", "No se pudo identificar quién envió este mensaje."))
    return false
  let num = jid.split('@')[0]
  var id = jid
  var nome = if m.remetente.len > 0: m.remetente else: num
  for c in chats:
    if c.id == jid or c.id.split('@')[0] == num:
      id = c.id
      nome = c.name
      break
  abrirChat(id, nome)
  falar(t("Conversa com ", "Chat with ", "Chat con ") & nome & ".")
  true

proc abrirNovaConversa*() =
  ## Abre a janela acessível "Nova conversa" (Ctrl+N ou Menu > Nova conversa).
  if hwndPai == 0: return
  let focoAntes = GetFocus()
  let chatAntes = chatAbertoId
  let nomeAntes = chatAbertoNome
  let linhaSel = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  let selAntes = if linhaSel >= 0 and linhaSel < listaConvIds.len: listaConvIds[linhaSel] else: ""
  enviarComando(CMD_LISTAR_CONTATOS)
  var abriu = false
  abrirNovaConversaDialogo(
    hwndPai, hFonteChat, contatosSalvosLista,
    proc (jid, nome: string) =
      abriu = true
      abrirChat(jid, nome)
      if chatAbertoId.len > 0 and chatAbertoId != chatAntes:
        retornoNovaConversa = (chatAbertoId, chatAntes, nomeAntes, selAntes, focoAntes)
      falar(t("Conversa com ", "Chat with ", "Chat con ") & nome & "."),
    proc (idAnt, jid, nomeCompleto: string) =
      salvarContatoLocalUi(idAnt, jid, nomeCompleto),
    proc (jid: string) =
      removerContatoLocalUi(jid),
    ddiPadrao = ddiPadraoDeIds(meusContatos)
  )
  if not abriu:
    let destino = if focoAntes != 0 and focoAntes != hwndPai and
                     IsChild(hwndPai, focoAntes) != 0 and
                     IsWindowVisible(focoAntes) != 0 and
                     IsWindowEnabled(focoAntes) != 0:
                    focoAntes
                  elif chatAbertoId.len > 0: hwndEditMsg
                  else: hwndListConv
    discard SetFocus(destino)

proc voltarDaNovaConversa(fechada: string): bool =
  ## Esc na conversa aberta pelo Ctrl+N: volta para onde estava antes (a conversa anterior ou a mesma linha da
  ## lista / o mesmo controle). false = não veio do Ctrl+N (segue o Esc normal).
  let r = retornoNovaConversa
  if r.chat.len == 0 or r.chat != fechada: return false
  retornoNovaConversa = ("", "", "", "", HWND(0))
  if r.chatAntes.len > 0:
    abrirChat(r.chatAntes, r.nomeAntes)
    return true
  let linha = listaConvIds.find(r.selAntes)
  if linha >= 0: discard SendMessageW(hwndListConv, LB_SETCURSEL, linha.WPARAM, 0)
  let destino = if r.focoAntes != 0 and IsChild(hwndPai, r.focoAntes) != 0 and IsWindowVisible(r.focoAntes) != 0 and
                   IsWindowEnabled(r.focoAntes) != 0: r.focoAntes
                else: hwndListConv
  discard SetFocus(destino)
  true
