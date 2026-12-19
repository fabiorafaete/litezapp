## Parte de chatview.nim (incluída com `include`: mesmo módulo, mesmas variáveis e mesma ordem).
## Cabeçalho da conversa (nome, ligações), abrir conversa, lista de conversas, abas e pesquisa.

proc ligarDaConversa(video: bool) =
  ## Control L (voz) e Control Shift L (vídeo), ou o menu do botão Ligar.
  if chatAbertoId.len == 0:
    falar(t("Abra uma conversa primeiro.", "Open a chat first.", "Abre un chat primero."))
    return
  if comAvisos:
    falar(t("Comunidades não têm ligação.", "Communities don't have calls.", "Las comunidades no tienen llamadas."))
    return
  if ehRoboWhatsApp(chatAbertoId):
    falar(t("A Meta IA não recebe ligações.", "Meta AI doesn't take calls.", "La IA de Meta no recibe llamadas."))
    return
  if ehConversaPropria(chatAbertoId):
    chatAbertoProprio = true
    falar(TEXTO_PROPRIO_NUMERO)
    return
  solicitarLigacao(chatAbertoId, chatAbertoNome, video)

proc abrirMenuLigar() =
  ## Botão "Ligar" do cabeçalho: menu com chamada de voz e de vídeo (os atalhos Ctrl+L e Ctrl+Shift+L continuam).
  if chatAbertoId.len == 0 or chatAbertoId.endsWith("@newsletter"): return
  let hMenu = CreatePopupMenu()
  discard AppendMenuW(hMenu, MF_STRING, 1, t("Chamada de voz", "Voice call", "Llamada de voz") & "\tCtrl+L")
  discard AppendMenuW(hMenu, MF_STRING, 2, t("Chamada de vídeo", "Video call", "Videollamada") & "\tCtrl+Shift+L")
  falar(t("Ligar.", "Call.", "Llamar."))
  let cmd = mostrarPopup(hwndPai, hMenu, hwndBtnLigar, semVolta = true)
  discard DestroyMenu(hMenu)
  if cmd == 1 or cmd == 2: ligarDaConversa(cmd == 2)
  elif IsWindowVisible(hwndBtnLigar) != 0: discard SetFocus(hwndBtnLigar)

proc focarNomeDoContato() =
  ## Leva o foco ao botão com o nome, no alto da conversa.
  discard SetFocus(hwndBtnDados)

proc atualizarEstadoProprioAberto() =
  if chatAbertoId.len == 0: return
  chatAbertoProprio = ehConversaPropria(chatAbertoId)

proc definirMeusContatos*(payload: string) =
  meusContatos.clear()
  for parte in payload.split(SEP_CAMPO):
    let n = normalizarIdContato(parte)
    if n.len > 0: meusContatos.incl n
  atualizarEstadoProprioAberto()
  if msgsAtuais.len > 0: redesenharMarcas(-1)
  if chatIds.len > 0: atualizarConversasComMeusContatos()

proc participanteUI(p: ParticipanteGrupo): ParticipanteGrupoUI =
  ## Participante (como chega do servidor) -> linha da tela: nome salvo, nome público e número formatado.
  let dig = digitosDoParticipante(p)
  ParticipanteGrupoUI(jid: p.jid, numero: p.numero, nomeSalvo: p.nome.strip(), nomePush: p.pushname.strip(),
                      numeroFormatado: (if dig.len >= 8: formatarFoneLimpo(dig) else: ""),
                      ehAdmin: p.ehAdmin, ehVoce: ehConversaPropria(p.jid))

proc dicaCabecalho(): string =
  ## Dica do botão do nome: o que ele abre e, em grupo, os primeiros participantes (nome salvo ou número
  ## formatado; "Você" no fim).
  result = if chatAbertoId.endsWith("@g.us"): t("Dados do grupo", "Group info", "Datos del grupo")
           elif chatAbertoId.endsWith("@newsletter"): t("Dados do canal", "Channel info", "Datos del canal")
           else: t("Dados do contato", "Contact info", "Datos del contacto")
  if not ehGrupoId(chatAbertoId) or comAvisos or grupoParticipantesAberto.len == 0: return
  var ps: seq[ParticipanteGrupoUI]
  for p in grupoParticipantesAberto: ps.add participanteUI(p)
  ordenarParticipantes(ps, adminsPrimeiro = false)
  var nomes: seq[string]
  var euNoGrupo = false
  for p in ps:
    if p.ehVoce: euNoGrupo = true
    else:
      # Salvo ou "~perfil"; o número só de quem não tem perfil; nunca os dígitos de um @lid.
      let push = if ehNumeroOculto(p.nomePush): "" else: p.nomePush
      let n = nomeParaMostrar(identidade(p.nomeSalvo, push, p.numeroFormatado))
      if n.len > 0: nomes.add n
      elif not p.jid.endsWith("@lid") and p.numero.len > 0: nomes.add p.numero
  if euNoGrupo: nomes.add t("Você", "You", "Tú")
  let sub = subtituloCabecalhoGrupo(nomes)
  if sub.len > 0: result.add ". " & sub

proc textoCabecalho(): string =
  ## Texto do botão do nome: nome da conversa, quantidade de membros (em grupo) e status (digitando, visto...).
  var titulo = if comAvisos: chatAbertoNome & t(" — comunidade", " — community", " — comunidad")
               elif comNomeAberta.len > 0: chatAbertoNome & t(" — grupo da comunidade ", " — community group ", " — grupo de la comunidad ") & comNomeAberta
               else: chatAbertoNome
  let grupo = ehGrupoId(chatAbertoId)
  textoBotaoDados(titulo, (if grupo and not comAvisos: grupoParticipantesAberto.len else: 0),
                  (if digitandoAberto.len > 0: digitandoAberto else: statusContatoAberto))

proc atualizarTextoCabecalho() =
  ## Só mexe no botão quando algo mudou: com o foco nele, cada troca é lida pelo leitor de tela.
  let texto = textoCabecalho()
  if getWinText(hwndBtnDados) != texto: setWinText(hwndBtnDados, escaparTecla(texto))   # "&" do nome é texto
  let dica = dicaCabecalho()
  if dica != dicaCabecalhoAtual:
    dicaCabecalhoAtual = dica
    definirDica(hwndBtnDados, dica)

var versaoGrupoUi: Table[string, int]   ## sobe a cada EV_PARTICIPANTES_GRUPO: a tela Dados do grupo aberta se refaz
var aoGrupoCarregado: proc (gid: string) = nil   ## definido em chatview_acoes.inc (abrirDadosGrupoPendente)

proc aoParticipantesGrupo*(payload: string) =
  ## EV_PARTICIPANTES_GRUPO: groupId SEP_GRUPO souAdmin(1/0) SEP_GRUPO regs SEP_GRUPO meta (parsearMetaGrupo)
  let p = payload.split(SEP_GRUPO, 3)
  if p.len < 3 or p[0].len == 0: return
  let gid = p[0]
  let admin = p[1] == "1"
  var lista: seq[ParticipanteGrupo]
  for reg in p[2].split(SEP_REG):
    if reg.len == 0: continue
    let f = reg.split(SEP_CAMPO)
    if f.len < 6 or f[0].len == 0: continue
    lista.add ParticipanteGrupo(
      jid: f[0], numero: f[1], nome: f[2], pushname: f[3],
      nomeExibicao: f[4], ehAdmin: f[5] == "1"
    )
  grupoParticipantesCache[gid] = lista
  grupoAdminCache[gid] = admin
  versaoGrupoUi[gid] = versaoGrupoUi.getOrDefault(gid, 0) + 1
  let meta = if p.len > 3: parsearMetaGrupo(p[3]) else: MetaGrupoUI()
  if meta.conhecida: grupoMetaCache[gid] = meta
  if gid == chatAbertoId:
    grupoParticipantesAberto = lista
    grupoSouAdminAberto = admin
    if meta.conhecida: grupoMetaAberto = meta
    if meta.conhecida and not comAvisos:
      # O servidor diz se só admins enviam neste grupo (vale também para mudanças com a conversa aberta).
      chatSoAdmin = meta.soAdminsEnviam
      comAdmin = if not meta.soAdminsEnviam: "" elif admin: "1" else: "0"
      atualizarVisibilidadeComposicao()
      if somenteLeituraCom(): avisarSomenteLeitura()
      else: comAvisouLeitura = false
    reconstruirMapaNomesChatAberto()
    if msgsAtuais.len > 0: redesenharMarcas(-1)
    if mencoesAberto: aoDigitarMsg()
    atualizarTextoCabecalho()
  if aoGrupoCarregado != nil: aoGrupoCarregado(gid)   # "Dados do grupo" pedido pela lista

proc aoFonesDosLids*(payload: string) =
  ## EV_LID_FONES: telefone dos @lid mencionados na conversa aberta (mensagens antigas sem o nome guardado).
  var mudou = false
  for reg in payload.split(SEP_REG):
    let f = reg.split(SEP_CAMPO, 1)
    if f.len < 2: continue
    let lid = normalizarJidContato(f[0])
    let dig = extrairNumeroJid(f[1])
    if lid.len == 0 or dig.len < 8 or mapaLidFoneUi.getOrDefault(lid) == dig: continue
    mapaLidFoneUi[lid] = dig
    mudou = true
  if mudou and chatAbertoId.len > 0:
    reconstruirMapaNomesChatAberto()
    if msgsAtuais.len > 0: redesenharMarcas(-1)

proc atualizarStatusContato*(payload: string) =
  let f = payload.split(SEP_CAMPO, 1)
  if f.len < 2 or chatAbertoId.len == 0 or f[0] != chatAbertoId: return
  statusContatoAberto = f[1].strip()
  atualizarTextoCabecalho()

proc carregarComunidade(payload, avisos: string) =
  ## payload = COM SEP_GRUPO idAvisos SEP_GRUPO admin SEP_GRUPO regs (reg = id SEP_CAMPO nome SEP_CAMPO p|d)
  let c = lerComunidade(payload)
  if not c.carregada or c.avisos != avisos: return
  comAdmin = c.admin
  comIds.setLen(0)
  comNomes.setLen(0)
  comPart.setLen(0)
  comPedido.setLen(0)
  for g in c.grupos:
    comIds.add g.id
    comNomes.add g.nome
    comPart.add(g.estado == egcParticipa)
    comPedido.add(g.estado == egcPedido)

var retornoNovaConversa: tuple[chat, chatAntes, nomeAntes, selAntes: string, focoAntes: HWND]
  ## Conversa aberta pelo Ctrl+N e onde o usuário estava antes: ao fechá-la (Esc), o foco volta para lá.

proc abrirChat(id, nome: string) =
  ## Abre uma conversa (da lista ou a partir de uma mensagem de grupo). Conversa particular com quem não está
  ## salvo: o título é o número e o perfil ("~Nome") fica como dado secundário do cabeçalho.
  if id != retornoNovaConversa.chat: retornoNovaConversa = ("", "", "", "", HWND(0))   # foi para outra conversa
  sairModoEnvio(false)
  fecharSeletorMencoes(false)
  if chatAbertoId.len > 0:
    rascunhos[chatAbertoId] = getWinText(hwndEditMsg)
    if mencoesAtivas.len > 0: rascunhosMencoes[chatAbertoId] = mencoesAtivas
    else: rascunhosMencoes.del(chatAbertoId)
  mencoesAtivas.setLen(0)
  msgIdAguardandoDownload = ""
  pararReproducao()
  pararMidiaChat()
  descartarVoz(false, false)
  resetarHistorico()
  chatAbertoId = id
  chatAbertoNome = nome
  block naoLidas:
    let ix = chatIds.find(id)
    naoLidasAoEntrar = if ix >= 0 and ix < chatNaoLidas.len: chatNaoLidas[ix] else: 0
  historicoVisitado = false
  if not ehGrupoId(id):
    # Nome que veio de um grupo ("+55 11 99999-9999 ~Ana"): mostra só "~Ana" e guarda o número para os Dados.
    let ident = lerNome(nome)
    chatAbertoNome = nomeParaMostrar(nome)
    let jLid = if id.endsWith("@lid"): normalizarJidContato(id) else: ""
    if jLid.len > 0 and ident.fone.len > 0 and jLid notin mapaLidFoneUi:
      mapaLidFoneUi[jLid] = digitosTelefone(ident.fone)
    let ix = chatIds.find(id)
    if soNumero(chatAbertoNome) and ix >= 0 and ix < chatNomes.len and chatNomes[ix].len > 0:
      chatAbertoNome = chatNomes[ix]      # a lista já pode saber o nome
  block comunidade:
    var tipoCom = ""
    var paiCom = ""
    var annCom = ""
    comNomeAberta = ""
    let ix = chatIds.find(id)
    if ix >= 0 and ix < chatComTipo.len:
      tipoCom = chatComTipo[ix]
      paiCom = chatComPai[ix]
      if ix < chatComNome.len: comNomeAberta = chatComNome[ix]
      if ix < chatComAnn.len: annCom = chatComAnn[ix]
    comAvisos = tipoCom == "C" and paiCom.len > 0
    chatSoAdmin = comAvisos or (tipoCom == "S" and annCom == "1") or
                  (ehGrupoId(id) and grupoMetaCache.getOrDefault(id).soAdminsEnviam)   # grupo com "só admins enviam"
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

proc indiceGuia*(): int =
  if hwndTabs == 0: return ABA_CONVERSAS
  let i = SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int
  if i >= 0 and i < N_GUIAS: i else: ABA_CONVERSAS

proc indiceFiltro*(): int =
  if hwndRadNaoLidas != 0 and SendMessageW(hwndRadNaoLidas, BM_GETCHECK, 0, 0).int == BST_CHECKED.int:
    FILTRO_NAO_LIDAS
  elif hwndRadGrupos != 0 and SendMessageW(hwndRadGrupos, BM_GETCHECK, 0, 0).int == BST_CHECKED.int:
    FILTRO_GRUPOS
  else:
    FILTRO_TODAS

proc naGuiaConversas*(): bool =
  indiceGuia() == ABA_CONVERSAS

proc abaStatusAtiva*(): bool =
  indiceGuia() == ABA_STATUS

proc abaLigacoesAtiva*(): bool =
  indiceGuia() == ABA_LIGACOES

proc rotuloBuscaAtual*(): string =
  case indiceGuia()
  of ABA_STATUS: t("Pesquisar nos status", "Search status", "Buscar en estados")
  of ABA_LIGACOES: t("Pesquisar ligações", "Search calls", "Buscar llamadas")
  of ABA_COMUNIDADES: t("Pesquisar comunidades", "Search communities", "Buscar comunidades")
  of ABA_ARQUIVADAS: t("Pesquisar conversas arquivadas", "Search archived chats", "Buscar chats archivados")
  of ABA_CANAIS: t("Pesquisar canais", "Search channels", "Buscar canales")
  else: t("Pesquisar conversas", "Search chats", "Buscar chats")

proc textoContagemStatus(): string =
  if statusGruposVisiveis.len == 0:
    if carregandoStatus: t("Carregando status...", "Loading status...", "Cargando estados...")
    elif ultimoErroStatusLista.len > 0: ultimoErroStatusLista
    else: t("Nenhum status disponível.", "No status available.", "Ningún estado disponible.")
  elif statusGruposVisiveis.len == 1: t("1 contato com status.", "1 contact with status.", "1 contacto con estado.")
  else: $statusGruposVisiveis.len & t(" contatos com status.", " contacts with status.", " contactos con estado.")

proc renderizarStatusNaListaConv(erroVazio: string = "") =
  ## Exibe os Status diretamente na lista principal (no lugar das conversas) quando a aba Status está ativa.
  discard podarStatusExpiradosMemoria()
  if hwndLblConv != 0: setWinText(hwndLblConv, nomesGuias()[ABA_STATUS])
  definirRotuloBusca(rotuloBuscaAtual())
  if hwndListConv == 0: return
  let q = normalizarBusca(getWinText(hwndEditBusca).strip())
  proc chaveGrupo(g: GrupoStatusUi): string =
    ## Pelo contato (chatId), não pelo nome: o nome muda quando a agenda chega e a seleção não pode pular.
    if g.fromMe: "__meu_status__"
    elif g.indices.len > 0 and g.indices[0] < itensStatus.len: itensStatus[g.indices[0]].chatId
    else: g.contato.toLowerAscii()
  let selAntes = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  let nomeSelAntes =
    if selAntes >= 0 and selAntes < statusGruposVisiveis.len and statusGruposVisiveis[selAntes] < gruposStatus.len:
      chaveGrupo(gruposStatus[statusGruposVisiveis[selAntes]])
    else: ""

  chatVisiveis.setLen(0)
  statusGruposVisiveis.setLen(0)
  listaConvIds.setLen(0)
  listaConvLinhas.setLen(0)

  var linhas: seq[string]
  var pos = 0
  for ix, g in gruposStatus:
    if q.len > 0 and q notin normalizarBusca(g.contato): continue
    statusGruposVisiveis.add ix
    linhas.add textoLinhaGrupoStatus(g, itensStatus)
    if nomeSelAntes.len > 0 and chaveGrupo(g) == nomeSelAntes:
      pos = linhas.len - 1

  let novas =
    if linhas.len == 0:
      @[if erroVazio.len > 0: erroVazio
        elif carregandoStatus: t("Carregando status...", "Loading status...", "Cargando estados...")
        else: t("Nenhum status disponível.", "No status available.", "Ningún estado disponible.")]
    else:
      linhas

  let totalAtual = SendMessageW(hwndListConv, LB_GETCOUNT, 0, 0).int
  if totalAtual == novas.len:
    var igual = true
    for i in 0 ..< totalAtual:
      if listaTexto(hwndListConv, i) != novas[i]:
        igual = false
        break
    if igual: return

  discard SendMessageW(hwndListConv, WM_SETREDRAW, 0, 0)
  try:
    for l in novas: listaAdicionar(hwndListConv, l)
    discard SendMessageW(hwndListConv, LB_SETCURSEL, (totalAtual + pos).WPARAM, 0)
    for _ in 0 ..< totalAtual:
      discard SendMessageW(hwndListConv, LB_DELETESTRING, 0, 0)
    discard SendMessageW(hwndListConv, LB_SETCURSEL, pos.WPARAM, 0)
    discard SendMessageW(hwndListConv, LB_SETCARETINDEX, pos.WPARAM, 0)
    if nomeSelAntes.len == 0:
      discard SendMessageW(hwndListConv, LB_SETTOPINDEX, 0, 0)
  finally:
    discard SendMessageW(hwndListConv, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hwndListConv, nil, TRUE)
  if GetFocus() == hwndListConv and pos >= 0:
    notifyWinEvent(EVENT_OBJECT_NAMECHANGE, hwndListConv, OBJID_CLIENT, int32(pos + 1))

proc abrirTelaComunidade(idx: int)   # chatview_acoes.inc

proc acionarLigacao(idLinha: string)   # mais abaixo, com a aba Ligações

proc aplicarFiltroConversas(manterId: string = "", irParaTopo = false)

proc aoCodigoTrancadas*(payload: string) =
  ## EV_CODIGO_TRANCADAS: o código secreto que a pessoa criou no WhatsApp (ou vazio, sem código).
  codigoTrancadas = ""
  if payload.len > 0:
    try: codigoTrancadas = parseHexStr(payload)
    except ValueError: discard

proc codigoTrancadasConfere(): bool =
  ## Sem código no WhatsApp: entra direto. Com código: pede, como o WhatsApp nos aparelhos conectados.
  if codigoTrancadas.len == 0: return true
  let sp = decodificarSenhaUsuario(codigoTrancadas)
  var digitado = ""
  if not pedirTextoCurto(hwndPai, t("Conversas trancadas", "Locked chats", "Chats bloqueados"),
                         t("Código secreto", "Secret code", "Código secreto"), "", 64, digitado,
                         rotuloOk = t("Abrir", "Open", "Abrir"), senha = true):
    discard SetFocus(hwndListConv)
    return false
  discard SetFocus(hwndListConv)
  if conferirSenhaUsuario(sp.transformador, sp.sal, sp.iteracoes, sp.dado, digitado): return true
  falar(t("Código secreto incorreto.", "Incorrect secret code.", "Código secreto incorrecto."))
  false

proc entrarTrancadas() =
  if not codigoTrancadasConfere(): return
  modoTrancadas = true
  aplicarFiltroConversas(irParaTopo = true)
  let n = max(0, chatVisiveis.len - 1)
  falar(t("Conversas trancadas, ", "Locked chats, ", "Chats bloqueados, ") & $n &
        (if n == 1: t(" conversa. Esc volta.", " chat. Escape goes back.", " chat. Esc vuelve.")
         else: t(" conversas. Esc volta.", " chats. Escape goes back.", " chats. Esc vuelve.")) &
        (if codigoTrancadas.len == 0:
           t(" Sem código secreto: para proteger, crie um no celular, em Conversas trancadas, Configurações, " &
             "com o LiteZapp aberto.",
             " No secret code: to protect them, create one on your phone, in Locked chats, Settings, " &
             "with LiteZapp open.",
             " Sin código secreto: para protegerlos, crea uno en el teléfono, en Chats bloqueados, Ajustes, " &
             "con LiteZapp abierto.")
         else: ""), false)

proc sairTrancadas() =
  modoTrancadas = false
  aplicarFiltroConversas(irParaTopo = true)
  falar(t("Conversas.", "Chats.", "Chats."), false)

proc abrirConversaSelecionada*() =
  let linha = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  if hwndTabs != 0 and SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == ABA_STATUS:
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
  if idx == LINHA_TRANCADAS:
    entrarTrancadas()
    return
  if idx == LINHA_SAIR_TRANCADAS:
    sairTrancadas()
    return
  if idx == LINHA_SEM_CONVERSA:
    if linha < listaConvIds.len: acionarLigacao(listaConvIds[linha])
    return
  if idx < chatIds.len and SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == ABA_COMUNIDADES:
    abrirTelaComunidade(idx)
    return
  if idx >= chatIds.len:
    let k = idx - chatIds.len
    if k < buscaContatos.len:
      let c = buscaContatos[k]
      let nomeC = if c.nomeCompleto.len > 0: c.nomeCompleto else: c.digitos
      abrirChat(c.jid, nomeC)
      falar(t("Conversa com ", "Chat with ", "Chat con ") & nomeC & ".")
    return
  abrirChat(chatIds[idx], chatNomes[idx])

proc abrirConversaDoAutor(m: MsgUi): bool =
  ## Grupo: abre a conversa particular com quem enviou a mensagem (salvo ou não nos contatos).
  let jid = autorDaMsg(m)
  if jid.len == 0:
    falar(t("Não foi possível identificar o autor desta mensagem.", "Could not identify who sent this message.", "No se pudo identificar quién envió este mensaje."))
    return false
  let num = jid.split('@')[0]
  var id = jid
  var nome = if m.remetente.len > 0: m.remetente else: num
  for i in 0 ..< chatIds.len:
    if chatIds[i] == jid or chatIds[i].split('@')[0] == num:
      id = chatIds[i]
      if i < chatNomes.len: nome = chatNomes[i]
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

proc enviarTexto*() =
  if chatAbertoId.len == 0: return
  if bloqueadoSomenteLeitura(): return
  fecharSeletorMencoes(false)
  let texto = getWinText(hwndEditMsg).strip()
  if estadoVoz == 1:
    let arq = pararGravacao(true)
    if arq.len == 0:
      estadoVoz = 0
      atualizarBarraVoz()
      falar(t("Gravação muito curta. Descartada.", "Recording too short. Discarded.", "Grabación demasiado corta. Descartada."))
      return
    arqVoz = arq
    estadoVoz = 2
  if texto.len == 0 and fila.len == 0 and estadoVoz != 2:
    return
  if modoEnvio == meEditar:
    if texto.len > 0: enviarEdicao(chatAbertoId, alvoEnvioId, texto)
    sairModoEnvio(false)
    discard SetFocus(hwndEditMsg)
    return
  if estadoVoz == 2: enviarVozRevisada()
  let ehGrp = ehGrupoId(chatAbertoId)
  let grp = if ehGrp: "1" else: "0"

  var temAnexoLegenda = false
  for a in fila:
    if a.categoria != "Áudio":
      temAnexoLegenda = true
      break

  var textoEnvio = texto
  var mencoesCsv = ""
  var mencoesEnvioJids: seq[string]
  if ehGrp and texto.len > 0 and mencoesAtivas.len > 0 and not temAnexoLegenda:
    let prep = prepararEnvioComMencoes(
      texto, mencoesAtivas, grupoParticipantesAberto, meusContatos, grupoSouAdminAberto
    )
    textoEnvio = prep.textoEnvio
    mencoesEnvioJids = prep.jids
    if prep.jids.len > 0:
      mencoesCsv = prep.jids.join(",")
  for sep in [SEP_CAMPO, SEP_REG, SEP_GRUPO, '\x1c']:
    textoEnvio = textoEnvio.replace(sep, ' ')

  var legendaUsada = false
  if fila.len > 0:
    for a in fila:
      var leg = ""
      if not legendaUsada and textoEnvio.len > 0 and a.categoria != "Áudio":
        leg = textoEnvio
        legendaUsada = true
      enviarComando(CMD_ANEXO, chatAbertoId & SEP_CAMPO & grp & SEP_CAMPO & a.caminho &
        SEP_CAMPO & a.categoria & SEP_CAMPO & leg)
    limparFila()
    if ultimoLayoutW > 0: layoutChat(ultimoLayoutW, ultimoLayoutH)

  let rotuloSaida = textoEnvio.replace('\r', ' ').replace('\n', ' ')
  if textoEnvio.len > 0 and not legendaUsada:
    if proxSaidasMeta.len > 32: proxSaidasMeta.delete(0)
    if modoEnvio == meResponder:
      proxSaidasMeta.add SaidaMeta(
        rotuloMatch: rotuloSaida,
        mencionados: mencoesEnvioJids,
        citAutor: alvoCitMeta.autor,
        citTexto: alvoCitMeta.texto,
        citTipo: alvoCitMeta.tipo,
        citEu: alvoCitMeta.eu
      )
      enviarResposta(chatAbertoId, alvoEnvioId, textoEnvio, mencoesCsv, alvoOrigemChat)
      sairModoEnvio(false)
    else:
      proxSaidasMeta.add SaidaMeta(rotuloMatch: rotuloSaida, mencionados: mencoesEnvioJids)
      var cmdPayload = chatAbertoId & SEP_CAMPO & grp & SEP_CAMPO & textoEnvio
      if mencoesCsv.len > 0: cmdPayload &= SEP_CAMPO & mencoesCsv
      enviarComando(CMD_ENVIAR, cmdPayload)

  # Só voz ou arquivo: vão sem a citação, então o "Respondendo a..." não pode sobrar para a próxima mensagem.
  if modoEnvio == meResponder:
    sairModoEnvio(false)
    falar(t("Enviado sem citar a mensagem: só respostas de texto levam a citação.",
            "Sent without quoting the message: only text replies carry the quote.",
            "Enviado sin citar el mensaje: solo las respuestas de texto llevan la cita."), false)
  mencoesAtivas.setLen(0)
  rascunhos.del(chatAbertoId)
  rascunhosMencoes.del(chatAbertoId)
  definirTextoEditSilencioso("")
  discard SetFocus(hwndEditMsg)

proc processarAreaDeTransferenciaNoCampo*(): bool =
  let arqs = arquivosDaAreaDeTransferencia()
  if arqs.len == 0:
    if pastasIgnoradas > 0:
      falar(t("Pastas não podem ser enviadas. Compacte em um arquivo zip.", "Folders can't be sent. Zip them into one file.", "No se pueden enviar carpetas. Comprímelas en un archivo zip."))
      return true
    return false
  if chatAbertoId.len == 0: return true
  var adicionados = 0
  var motivos: seq[string]
  for arq in arqs:
    let res = adicionarAnexo(arq)
    if res.len == 0: inc adicionados
    elif res notin motivos: motivos.add res
  if adicionados > 0:
    reconstruirControles(hwndPai, hFonteChat, painelMsgAberto)
    sincronizarBotaoEnviar()
  var fala = ""
  if adicionados == 1: fala = fila[^1].nome & t(" adicionado.", " added.", " añadido.")
  elif adicionados > 1: fala = $adicionados & t(" arquivos adicionados.", " files added.", " archivos añadidos.")
  if adicionados > 0: fala &= " " & $fila.len & t(" na fila.", " in the queue.", " en la cola.")
  for m in motivos: fala &= " " & m
  falar(fala.strip())
  true

proc abrirSeletorEmojisConversa*() =
  if chatAbertoId.len == 0:
    falar(t("Abra uma conversa primeiro.", "Open a chat first.", "Abre un chat primero."))
    return
  if bloqueadoSomenteLeitura(): return
  abrirSeletorEmojisParaEdit(hwndPai, hFonteChat, hwndEditMsg)

proc enviarContatos() =
  ## Anexar > Contato: marca um ou mais contatos salvos (o mesmo seletor do Novo grupo) e envia à conversa aberta.
  if contatosSalvosLista.len == 0: enviarComando(CMD_LISTAR_CONTATOS)
  let destino = chatAbertoId
  var itens: seq[ItemMarcavel]
  var nomes = initTable[string, string]()
  for c in prepararContatosSalvos(contatosSalvosLista):
    var dig = c.item.digitos
    if dig.len < 8: dig = mapaLidFoneUi.getOrDefault(normalizarJidContato(c.item.jid))
    if dig.len < 8 or nomes.hasKey(dig): continue      # sem telefone não há vCard
    nomes[dig] = c.item.nomeCompleto
    itens.add itemMarcavel(dig, c.item.nomeCompleto, dig)
  if itens.len == 0:
    falar(t("Nenhum contato salvo carregado ainda. Tente de novo em instantes.",
            "No saved contacts loaded yet. Try again in a moment.",
            "Todavía no hay contactos guardados. Inténtalo de nuevo en un momento."))
    return
  let marcados = escolherVarios(hwndPai, t("Enviar contatos", "Send contacts", "Enviar contactos"),
    t("Contatos", "Contacts", "Contactos"), t("Enviar", "Send", "Enviar"), itens,
    proc (n: int): string =
      if n <= 0: t("Selecione pelo menos 1 contato.", "Select at least 1 contact.", "Selecciona al menos 1 contacto.")
      else: "")
  if marcados.len == 0: return
  var regs: seq[string]
  for dig in marcados:
    regs.add dig & "=" & nomes[dig].multiReplace(($SEP_REG, " "), ($SEP_CAMPO, " "))
  enviarComando(CMD_CONTATOS_ENVIAR, destino & SEP_CAMPO & regs.join($SEP_REG))
  falar(if marcados.len == 1: t("Enviando contato.", "Sending contact.", "Enviando contacto.")
        else: t("Enviando ", "Sending ", "Enviando ") & $marcados.len & t(" contatos.", " contacts.", " contactos."), false)

proc escolherAnexoComMenu*() =
  if chatAbertoId.len == 0:
    falar(t("Abra uma conversa primeiro.", "Open a chat first.", "Abre un chat primero."))
    return
  if bloqueadoSomenteLeitura(): return

  let hMenu = CreatePopupMenu()
  AppendMenuW(hMenu, MF_STRING, 2001, t("&Foto ou vídeo", "&Photo or video", "&Foto o video"))
  AppendMenuW(hMenu, MF_STRING, 2002, t("&Documento", "&Document", "&Documento"))
  AppendMenuW(hMenu, MF_STRING, 2003, t("&Áudio", "&Audio", "&Audio"))
  AppendMenuW(hMenu, MF_STRING, 2004, t("&Qualquer arquivo", "&Any file", "&Cualquier archivo"))
  AppendMenuW(hMenu, MF_STRING, 2008, t("&Contato", "&Contact", "Co&ntacto"))
  AppendMenuW(hMenu, MF_STRING, 2005, t("&Enquete", "P&oll", "&Encuesta"))
  AppendMenuW(hMenu, MF_STRING, 2006, t("A&gendar mensagem", "&Schedule message", "Pro&gramar mensaje"))
  let comAgendadas = temAgendadas()
  if comAgendadas:                         # só existe enquanto houver alguma pendente
    AppendMenuW(hMenu, MF_STRING, 2007, t("&Mensagens agendadas", "Scheduled &messages", "&Mensajes programados"))

  var rc: RECT
  GetWindowRect(hwndBtnAnexar, rc.addr)
  falar(t("Anexar. Foto ou vídeo, documento, áudio, qualquer arquivo, contato, enquete ou agendar mensagem.", "Attach. Photo or video, document, audio, any file, contact, poll, or schedule message.", "Adjuntar. Foto o video, documento, audio, cualquier archivo, contacto, encuesta o programar mensaje.") &
        (if comAgendadas: t(" Há mensagens agendadas.", " There are scheduled messages.", " Hay mensajes programados.") else: ""))
  let cmd = TrackPopupMenu(hMenu, 0x0020 or 0x0100 or 0x0080, rc.left, rc.top, 0, hwndPai, nil)
  DestroyMenu(hMenu)

  var tipo = ""
  case cmd
  of 2001: tipo = "Midia"
  of 2002: tipo = "Documento"
  of 2003: tipo = "Áudio"
  of 2004: tipo = "Todos"
  of 2005:
    criarEnquete(hwndPai, chatAbertoId, chatAbertoId.endsWith("@g.us"), chatAbertoNome)
    discard SetFocus(hwndEditMsg)
    return
  of 2008:
    enviarContatos()
    discard SetFocus(hwndEditMsg)
    return
  of 2006:
    # O que já estava escrito vira o texto da agendada; se agendou, o campo fica limpo.
    if agendarMensagem(hwndPai, chatAbertoId, chatAbertoId.endsWith("@g.us"), chatAbertoNome, getWinText(hwndEditMsg)):
      rascunhos.del(chatAbertoId)
      definirTextoEditSilencioso("")
    discard SetFocus(hwndEditMsg)
    return
  of 2007:
    listarAgendadas(hwndPai)
    discard SetFocus(hwndEditMsg)
    return
  else:
    discard SetFocus(hwndBtnAnexar)
    return

  let escolhidos = escolherArquivos(hwndPai, tipo)
  if escolhidos.len == 0:
    discard SetFocus(hwndBtnAnexar)
    return
  let forcada = if tipo == "Documento": "Documento" else: ""
  var adicionados = 0
  var motivos: seq[string]
  for arq in escolhidos:
    let res = adicionarAnexo(arq, forcada)
    if res.len == 0: inc adicionados
    elif res notin motivos: motivos.add res
  if adicionados > 0:
    reconstruirControles(hwndPai, hFonteChat, painelMsgAberto)
    sincronizarBotaoEnviar()
  var fala = ""
  if adicionados == 1: fala = fila[^1].nome & t(" adicionado.", " added.", " añadido.")
  elif adicionados > 1: fala = $adicionados & t(" arquivos adicionados.", " files added.", " archivos añadidos.")
  for m in motivos: fala &= " " & m
  falar(fala.strip())
  discard SetFocus(hwndEditMsg)

proc nomeAbaAtual*(): string =
  let i = indiceGuia()
  if i >= 0 and i < N_GUIAS: nomesGuias()[i] else: nomesGuias()[0]

proc nomeFiltroAtual*(): string =
  let i = indiceFiltro()
  if i >= 0 and i < N_FILTROS: nomesFiltros()[i] else: nomesFiltros()[0]

proc listaInserirEm(lista: HWND, i: int, texto: string) =
  var w = utf8ToWchar(texto)
  discard SendMessageW(lista, LB_INSERTSTRING, i.WPARAM, cast[LPARAM](w[0].addr))

var
  ligacoesGuardadas: seq[RegistroLigacao]   ## aba Ligações, da mais recente para a mais antiga
  ligacoesLidas = false
  ultimaAbaFiltro = -1
  ultimaAbaConversas = 0
  ultimaChaveLista = -1

proc pessoaLigacao(id: string, pn = ""): tuple[nome: string, salvo: bool] =
  (nomeParticipante(ParticipanteChamada(id: id, pn: pn)),
   buscarEmMapaPorId(mapaNomesSalvos, id).len > 0 or (pn.len > 0 and buscarEmMapaPorId(mapaNomesSalvos, pn).len > 0))

proc semVoce(a: ChamadaAtiva): seq[tuple[id, pn: string]] =
  for p in pessoasDaChamadaAtiva(a.lista):
    if not souEu(p.id, p.pn): result.add p

proc nomesDaLigacaoAtiva(a: ChamadaAtiva): seq[string] =
  var pessoas: seq[tuple[nome: string, salvo: bool]]
  for p in semVoce(a): pessoas.add pessoaLigacao(p.id, p.pn)
  nomesCurtos(pessoas)

proc nomeDaLigacao(r: RegistroLigacao): string =
  ## O grupo (ou quem participou, se você não está mais nele), as pessoas da ligação em grupo feita só com
  ## contatos, ou a outra pessoa.
  if r.grupoId.len > 0:
    let nome = nomeDaConversaPorId(r.grupoId)
    if nome.len > 0: return nome
  if not r.grupo: return pessoaLigacao(r.peer).nome
  if r.pessoas.len == 0: return t("Grupo", "Group", "Grupo")
  var pessoas: seq[tuple[nome: string, salvo: bool]]
  for p in r.pessoas: pessoas.add pessoaLigacao(p)
  resumirNomes(nomesCurtos(pessoas))

proc linhaDaLigacao(r: RegistroLigacao, agora: DateTime): string =
  if ehLink(r): return textoLinhaLink(r, agora)
  semNumeroOculto(textoRegistro(r, nomeDaLigacao(r), agora))

proc acharLigacao(idLinha: string, r: var RegistroLigacao): bool =
  if not idLinha.startsWith(PREFIXO_ID_LIGACAO): return false
  for x in ligacoesGuardadas:
    if x.id == idLinha[PREFIXO_ID_LIGACAO.len .. ^1]:
      r = x
      return true

proc linhasDeLigacao(q: string): tuple[ids, linhas: seq[string]] =
  ## Aba Ligações: as em grupo em andamento no topo, como no WhatsApp, depois os links de chamada criados aqui
  ## (sempre no topo, o mais novo primeiro) e então o registro. `q` = pesquisa.
  ## O id da linha é o da ligação nos dois casos: quando ela termina, a seleção continua nela.
  template por(id, texto: string) =
    if q.len == 0 or q in normalizarBusca(texto):
      result.ids.add id
      result.linhas.add texto
  var ativas: seq[string]
  for a in listaChamadasAtivas():
    ativas.add a.id
    por(PREFIXO_ID_LIGACAO & a.id, textoLinhaAtiva(nomesDaLigacaoAtiva(a), a.video))
  let agora = now()
  for r in ligacoesGuardadas:
    if ehLink(r): por(PREFIXO_ID_LIGACAO & r.id, linhaDaLigacao(r, agora))
  for r in ligacoesGuardadas:
    if r.id notin ativas and not ehLink(r): por(PREFIXO_ID_LIGACAO & r.id, linhaDaLigacao(r, agora))

proc aplicarFiltroConversas(manterId: string = "", irParaTopo = false) =
  ## Monta a lista visível: aba escolhida + texto da pesquisa (nome ou conteúdo das mensagens).
  ## manterId: conversa que continua selecionada. irParaTopo: seleção na primeira conversa (a mais recente),
  ## sem consultar a seleção atual da caixa (que, depois de trocar as conversas, aponta para outra posição).
  let q = normalizarBusca(getWinText(hwndEditBusca).strip())
  let aba = indiceGuia()
  let filtro = if aba == ABA_CONVERSAS: indiceFiltro() else: FILTRO_TODAS
  if aba == ABA_STATUS:
    ultimaAbaFiltro = aba
    renderizarStatusNaListaConv(ultimoErroStatusLista)
    return
  if aba == ABA_CANAIS:
    ultimaAbaFiltro = aba
    renderizarCanaisNaListaConv()
    return
  if hwndLblConv != 0: setWinText(hwndLblConv, nomesGuias()[aba])
  definirRotuloBusca(rotuloBuscaAtual())
  if aba >= 0 and aba < N_GUIAS:
    ultimaAbaConversas = aba
  statusGruposVisiveis.setLen(0)
  var idLinhaSel = ""            # aba Ligações: a linha é a ligação, não a conversa
  if aba == ABA_LIGACOES and ultimaAbaFiltro == ABA_LIGACOES and not irParaTopo:
    let sel = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
    if sel >= 0 and sel < listaConvIds.len: idLinhaSel = listaConvIds[sel]
  var idSel = manterId
  if idSel.len == 0 and not irParaTopo:
    let sel = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
    if sel >= 0 and sel < chatVisiveis.len and chatVisiveis[sel] >= 0 and chatVisiveis[sel] < chatIds.len:
      idSel = chatIds[chatVisiveis[sel]]

  if aba == ABA_LIGACOES and not ligacoesLidas:
    ligacoesGuardadas = ligacoesLocal()
    carregarPerfis(lerPerfisLigacao())   # quem não está salvo nem tem conversa: o nome que a pessoa definiu
    ligacoesLidas = true
  ultimaAbaFiltro = aba
  if aba != ABA_CONVERSAS or filtro != FILTRO_TODAS: modoTrancadas = false
  var nTrancadas = 0
  for i in 0 ..< min(chatIds.len, chatTrancada.len):
    if chatTrancada[i]: inc nTrancadas
  if nTrancadas == 0: modoTrancadas = false     # destrancou a última: volta sozinho à lista
  chatVisiveis.setLen(0)
  var novosIds, novasLinhas: seq[string]
  # Linha de entrada (ou saída) das trancadas, sempre no topo da guia Conversas, como no WhatsApp.
  if modoTrancadas: chatVisiveis.add LINHA_SAIR_TRANCADAS
  elif aba == ABA_CONVERSAS and filtro == FILTRO_TODAS and q.len == 0 and nTrancadas > 0:
    chatVisiveis.add LINHA_TRANCADAS
  for i in 0 ..< chatIds.len:
    if aba == ABA_LIGACOES: break
    let tranc = i < chatTrancada.len and chatTrancada[i]
    if modoTrancadas:                          # só as trancadas (arquivadas ou não); a pesquisa filtra entre elas
      if not tranc: continue
      if q.len > 0 and q notin chatNomesNorm[i] and chatIds[i] notin buscaIds: continue
      chatVisiveis.add i
      continue
    if tranc: continue                         # trancada não aparece em nenhuma guia, filtro ou pesquisa
    let arq = i < chatArq.len and chatArq[i]
    if aba == ABA_ARQUIVADAS:
      if not arq: continue
    elif arq and q.len == 0: continue        # arquivadas só aparecem na guia própria (ou na pesquisa)
    if aba == ABA_CONVERSAS and filtro == FILTRO_NAO_LIDAS and chatNaoLidas[i] == 0: continue
    if aba == ABA_CONVERSAS and filtro == FILTRO_GRUPOS and not ehGrupoId(chatIds[i]): continue
    # Comunidades: uma linha por comunidade (a conversa de avisos dela); Enter abre a tela da comunidade.
    if aba == ABA_COMUNIDADES and (i >= chatComTipo.len or chatComTipo[i] != "C"): continue
    if q.len > 0 and q notin chatNomesNorm[i] and chatIds[i] notin buscaIds: continue
    chatVisiveis.add i
  buscaContatos.setLen(0)
  if q.len > 0 and aba == ABA_CONVERSAS and filtro == FILTRO_TODAS and not modoTrancadas:
    # Contatos sem conversa não ficam na lista principal; só aparecem aqui, na pesquisa.
    var numerosComConversa = initHashSet[string]()
    for id in chatIds: numerosComConversa.incl id.split('@')[0]
    var qDig = ""
    for ch in q:
      if ch in {'0'..'9'}: qDig.add ch
    for c in contatosSalvosLista:
      let num = c.jid.split('@')[0]
      if c.jid.len == 0 or num in numerosComConversa: continue
      let casaNome = q in normalizarBusca(c.nomeCompleto)
      let casaNum = qDig.len >= 3 and qDig in c.digitos
      if not (casaNome or casaNum): continue
      chatVisiveis.add chatIds.len + buscaContatos.len
      buscaContatos.add c
  if aba == ABA_LIGACOES:
    (novosIds, novasLinhas) = linhasDeLigacao(q)
    for _ in novosIds: chatVisiveis.add LINHA_SEM_CONVERSA
  for i in chatVisiveis:
    if i == LINHA_SEM_CONVERSA: break
    if i == LINHA_TRANCADAS:
      novosIds.add ID_LINHA_TRANCADAS
      novasLinhas.add t("Conversas trancadas, ", "Locked chats, ", "Chats bloqueados, ") & $nTrancadas
      continue
    if i == LINHA_SAIR_TRANCADAS:
      novosIds.add ID_LINHA_SAIR_TRANCADAS
      novasLinhas.add t("Voltar para as conversas", "Back to chats", "Volver a los chats")
      continue
    if i >= chatIds.len:
      let c = buscaContatos[i - chatIds.len]
      let nomeC = if c.nomeCompleto.len > 0: c.nomeCompleto else: c.digitos
      novosIds.add c.jid
      novasLinhas.add nomeC & t(" — contato, sem conversa", " — contact, no chat", " — contacto, sin chat")
      continue
    novosIds.add chatIds[i]
    novasLinhas.add chatLinhas[i]

  # Sem seleção anterior: cai na primeira conversa, não na linha das trancadas.
  var pos = if chatVisiveis.len > 1 and chatVisiveis[0] in [LINHA_TRANCADAS, LINHA_SAIR_TRANCADAS]: 1 else: 0
  if aba == ABA_LIGACOES:
    pos = novosIds.find(idLinhaSel)
    if pos < 0:                    # a linha saiu: fica a que ocupou o lugar dela
      pos = if idLinhaSel.len > 0: max(0, min(listaConvIds.find(idLinhaSel), novosIds.high)) else: 0
  elif idSel.len > 0:
    for r, i in chatVisiveis:
      if i >= 0 and i < chatIds.len and chatIds[i] == idSel:
        pos = r
        break
    # A conversa trancada agora (ou destrancada) saiu daqui: fica a que ocupou o lugar dela.
    if chatIds.find(idSel) >= 0 and idSel notin novosIds and chatVisiveis.len > 0:
      let linhaAntes = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
      pos = max(0, min(linhaAntes, chatVisiveis.len - 1))
    # A conversa selecionada foi apagada: fica na mesma linha (a seguinte sobe para ela), não volta ao topo.
    if chatIds.find(idSel) < 0 and chatVisiveis.len > 0:
      let linhaAntes = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
      pos = max(0, min(linhaAntes, chatVisiveis.len - 1))

  # Nada mudou (mesmas linhas, mesma seleção): sair sem tocar em LB_SETCURSEL/SETCARETINDEX. Refazê-los
  # sem necessidade (ex.: evento de outra conversa chegando em segundo plano) faz o leitor de tela reler
  # a linha em foco repetidamente, mesmo parado nela.
  if novosIds == listaConvIds and novasLinhas == listaConvLinhas and
     SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int == pos:
    return

  # A ListBox NUNCA fica vazia no meio da atualização: com a lista vazia e em foco, o leitor de tela
  # fala "desconhecido". Mesma ordem de conversas: troca só as linhas que mudaram. Ordem diferente:
  # insere as novas no fim e só então remove as antigas.
  discard SendMessageW(hwndListConv, WM_SETREDRAW, 0, 0)
  try:
    let totalAtual = SendMessageW(hwndListConv, LB_GETCOUNT, 0, 0).int
    if novosIds.len > 0 and totalAtual > 0:
      if totalAtual == listaConvIds.len and novosIds == listaConvIds:
        for i in 0 ..< novosIds.len:
          if novasLinhas[i] != listaConvLinhas[i]:
            discard SendMessageW(hwndListConv, LB_DELETESTRING, i.WPARAM, 0)
            listaInserirEm(hwndListConv, i, novasLinhas[i])
      else:
        for l in novasLinhas: listaAdicionar(hwndListConv, l)
        discard SendMessageW(hwndListConv, LB_SETCURSEL, (totalAtual + pos).WPARAM, 0)
        for _ in 0 ..< totalAtual:
          discard SendMessageW(hwndListConv, LB_DELETESTRING, 0, 0)
    else:
      discard SendMessageW(hwndListConv, LB_RESETCONTENT, 0, 0)
      for l in novasLinhas: listaAdicionar(hwndListConv, l)
      if novasLinhas.len == 0:
        # Nunca vazia (o leitor diria "desconhecido"): linha informativa que não é conversa.
        listaAdicionar(hwndListConv, if aba == ABA_LIGACOES and q.len > 0: t("Nenhuma ligação encontrada.", "No calls found.", "Ninguna llamada encontrada.")
                                     elif aba == ABA_LIGACOES: t("Nenhuma ligação registrada.", "No calls recorded.", "Ninguna llamada registrada.")
                                     elif chatIds.len == 0: t("Carregando...", "Loading...", "Cargando...")
                                     elif q.len > 0: t("Nenhuma conversa encontrada.", "No chats found.", "Ningún chat encontrado.")
                                     else: t("Nenhuma conversa nesta aba.", "No chats on this tab.", "Ningún chat en esta pestaña."))
        discard SendMessageW(hwndListConv, LB_SETCURSEL, 0, 0)
    listaConvIds = novosIds
    listaConvLinhas = novasLinhas
    if chatVisiveis.len > 0:
      # Sempre reafirma seleção, cursor de foco e rolagem. O Windows ajusta esses índices por conta própria
      # a cada LB_DELETESTRING/INSERTSTRING; comparar só o LB_GETCURSEL deixava o cursor de foco (que o
      # leitor de tela anuncia) e o topo da rolagem onde as exclusões os largaram, no fim da lista.
      discard SendMessageW(hwndListConv, LB_SETCURSEL, pos.WPARAM, 0)
      discard SendMessageW(hwndListConv, LB_SETCARETINDEX, pos.WPARAM, 0)
      if idSel.len == 0 and pos == 0:   # sem linha anterior a preservar: começa no topo da lista
        discard SendMessageW(hwndListConv, LB_SETTOPINDEX, 0, 0)
  finally:
    discard SendMessageW(hwndListConv, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hwndListConv, nil, TRUE)

proc detalheDaLigacao(id: string, d: var DetalheLigacao): bool =
  ## A ligação `id` como está agora: em andamento, se ainda der para entrar, ou a do registro.
  var a: ChamadaAtiva
  if acharChamadaAtiva(id, a):
    var nomes: seq[string]
    for p in semVoce(a): nomes.add semNumeroOculto(pessoaLigacao(p.id, p.pn).nome)
    d = detalheAtiva(nomes)
    return true
  var r: RegistroLigacao
  if not acharLigacao(PREFIXO_ID_LIGACAO & id, r): return false
  let nome = semNumeroOculto(nomeDaLigacao(r))
  if r.grupo:
    var nomes: seq[string]
    for p in r.pessoas: nomes.add semNumeroOculto(pessoaLigacao(p).nome)
    d = detalheEncerrada(r, (if r.grupoId.len > 0: t("Ligação em grupo: ", "Group call: ", "Llamada en grupo: ") & nome
                             else: t("Ligação em grupo", "Group call", "Llamada en grupo")), nomes, now())
  else:
    let num = if r.peer.endsWith("@lid"): "" else: extrairNumeroJid(r.peer)
    d = detalheIndividual(r, nome, (if num.len > 0: formatarFoneLimpo(num) else: ""), now())
  true

proc acionarLigacao(idLinha: string) =
  ## Enter na aba Ligações: abre os detalhes; o botão escolhido entra na ligação ou liga de novo.
  ## No link de chamada, entra direto na chamada dele como host.
  let id = idLinha[PREFIXO_ID_LIGACAO.len .. ^1]
  var link: RegistroLigacao
  if acharLigacao(idLinha, link) and ehLink(link):
    entrarNoLinkChamada(link.link, link.video, ord(link.aprovacao))
    return
  var d: DetalheLigacao
  if not detalheDaLigacao(id, d):
    falar(TEXTO_LIGACAO_TERMINOU)
    return
  let acao = mostrarDetalhesLigacao(hwndPai, proc (): DetalheLigacao =
    discard detalheDaLigacao(id, d)
    d)
  discard SetFocus(hwndListConv)
  var a: ChamadaAtiva
  var r: RegistroLigacao
  case acao
  of alNenhuma: discard
  of alEntrar:
    if acharChamadaAtiva(id, a): entrarEmChamadaAtiva(id, listarNomes(nomesDaLigacaoAtiva(a)))
    else: falar(TEXTO_LIGACAO_TERMINOU)
  of alLigarNovamente, alVoz, alVideo:
    let alvo = if acharLigacao(idLinha, r): alvoParaLigarDeNovo(r) else: ""
    if alvo.len == 0: falar(t("Não foi possível identificar com quem foi esta ligação.", "Could not tell who this call was with.",
                                    "No fue posible identificar con quién fue esta llamada."))
    else: solicitarLigacao(alvo, nomeDaLigacao(r), (if acao == alLigarNovamente: r.video else: acao == alVideo))

proc abrirCriarLink*() =
  ## Botão "Criar link de chamada" (guia Ligações).
  if hwndPai == 0: return
  let escolha = mostrarCriarLinkChamada(hwndPai)
  if escolha.entrar and escolha.link.len > 0:
    entrarNoLinkChamada(escolha.link, escolha.video, ord(escolha.aprovacao))
  elif hwndBtnCriarLink != 0 and IsWindowVisible(hwndBtnCriarLink) != 0:
    discard SetFocus(hwndBtnCriarLink)

proc menuDoLink(idLinha: string): bool =
  ## Aplicações numa linha de link de chamada: Entrar na chamada, Copiar link, Remover do registro.
  ## false = a linha não é de link (segue o menu normal).
  var r: RegistroLigacao
  if not acharLigacao(idLinha, r) or not ehLink(r): return false
  result = true
  let menu = CreatePopupMenu()
  if menu == 0: return
  discard AppendMenuW(menu, MF_STRING, 1, t("Entrar na chamada", "Join call", "Entrar en la llamada"))
  discard AppendMenuW(menu, MF_STRING, 2, t("Copiar link\tCtrl+C", "Copy link\tCtrl+C", "Copiar enlace\tCtrl+C"))
  discard AppendMenuW(menu, MF_STRING, 3, t("Remover do registro", "Remove from history", "Quitar del registro"))
  case mostrarPopup(hwndPai, menu)
  of 1: entrarNoLinkChamada(r.link, r.video, ord(r.aprovacao))
  of 2: copiarLink(hwndPai, r.link)
  of 3:
    enviarComando(CMD_LIGACAO_REMOVER, r.id)
    falar(t("Link removido do registro.", "Link removed from history.", "Enlace quitado del registro."))
  else: discard

proc abrirConversaDaLigacao(id, nome: string) {.nimcall.} =
  ## "Abrir conversa com..." no menu de um participante da ligação: a conversa particular, salva ou não.
  if id.len == 0 or hwndPai == 0: return
  let num = id.split('@')[0]
  var alvo = id
  var titulo = nome
  for i in 0 ..< chatIds.len:
    if chatIds[i] == id or chatIds[i].split('@')[0] == num:
      alvo = chatIds[i]
      if i < chatNomes.len: titulo = chatNomes[i]
      break
  discard SetForegroundWindow(hwndPai)
  abrirChat(alvo, titulo)
  falar(t("Conversa com ", "Chat with ", "Chat con ") & titulo & ".")

proc redesenharAbaLigacoes() {.nimcall.} =
  ## Uma ligação em grupo ficou ativa, mudou de participantes ou acabou: a aba Ligações (se aberta) se refaz.
  if hwndTabs != 0 and SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == ABA_LIGACOES: aplicarFiltroConversas()

proc aoMudarRegistroLigacoes*() =
  ## EV_LIGACOES: uma ligação terminou aqui ou chegou do celular.
  ligacoesLidas = false
  redesenharAbaLigacoes()

aoMudarChamadasAtivas = redesenharAbaLigacoes

proc sufixoDaConversa(i: int): string =
  if i < 0 or i >= chatComTipo.len or i >= chatComNome.len: return ""
  if chatComTipo[i] == "C": return t(" — comunidade", " — community", " — comunidad")
  if chatComTipo[i] == "S" and chatComNome[i].len > 0: return t(" — grupo da comunidade ", " — community group ", " — grupo de la comunidad ") & chatComNome[i]
  ""

proc rodapeUltimaMsg(status: string, hora: string, duracao: int): string =
  ## "0:04 16:21 Entregue": duração (se houver), horário e status, como aparece na lista de conversas.
  var partes: seq[string]
  let dur = duracaoCurta(duracao)
  if dur.len > 0: partes.add dur
  if hora.len > 0: partes.add hora
  if status.len > 0: partes.add status[0].toUpperAscii & status[1 .. ^1]
  partes.join(" ")

proc linhaDaConversa(nome: string, n: int, silAte: int64, fixada: bool, com: string = "",
                      ultimaMsg: string = "", ultimaDeMim: bool = false, ultimoAck: int = ACK_DESCONHECIDO,
                      ultimoAutor: string = "", grupo: bool = false, ultimoT: int64 = 0,
                      ultimaDuracao: int = 0): string =
  result = nome
  if fixada: result &= t(" — fixada", " — pinned", " — fijada")
  if n == 1: result &= t(" — 1 mensagem não lida", " — 1 unread message", " — 1 mensaje no leído")
  elif n > 1: result &= " — " & $n & t(" mensagens não lidas", " unread messages", " mensajes no leídos")
  result &= com
  if ultimaMsg.len > 0:
    if ultimaDeMim:
      let status = textoStatus(false, ultimoAck, "", grupo)
      let hora = if ultimoT > 0: horaLocalCurta(ultimoT) else: ""
      let rodape = rodapeUltimaMsg(status, hora, ultimaDuracao)
      let pref = if ultimaMsg.startsWith(t("Você mencionou ", "You mentioned ", "Tú mencionaste ")) or
                    ultimaMsg.startsWith(t("Você respondeu ", "You replied ", "Tú respondiste ")) or
                    ultimaMsg.startsWith(t("Você reagiu ", "You reacted ", "Tú reaccionaste ")): ": "
                 else: t(": Você: ", ": You: ", ": Tú: ")
      result &= pref & ultimaMsg & (if rodape.len > 0: " — " & rodape else: "")
    else:
      let hora = if ultimoT > 0: horaLocalCurta(ultimoT) else: ""
      let rodape = rodapeUltimaMsg("", hora, ultimaDuracao)
      if ultimoAutor.len > 0:
        # Prévia do grupo: "~Perfil: mensagem" de quem não está salvo (o número só sem perfil). nomecontato.nim
        result &= ": " & nomeParaMostrar(ultimoAutor) & ": " & ultimaMsg
      else:
        result &= ": " & ultimaMsg
      if rodape.len > 0: result &= " — " & rodape
  if silAte == -1 or silAte > int64(epochTime()): result &= t(" — silenciada", " — muted", " — silenciada")
  result = semNumeroOculto(result)   # nome ou autor que é número mascarado ("+55∙∙∙92") vira texto legível

proc prepararLeituraNaoLidas*() =
  ## Atalho que traz a janela. Com uma conversa aberta que tem não lidas, fala quantas são e entra nela na mais
  ## antiga; sem não lidas, o foco continua onde estava. Sem conversa aberta, vai à primeira com não lidas.
  if chatAbertoId.len > 0:
    if naoLidasAoEntrar > 0:
      falar(textoNaoLidas(naoLidasAoEntrar), false)
      historicoVisitado = false
      focarMensagens()
    return
  if hwndListConv == 0: return
  var sel = -1
  for i in 0 ..< chatVisiveis.len:
    let ix = chatVisiveis[i]
    if ix >= 0 and ix < chatNaoLidas.len and chatNaoLidas[ix] > 0:
      sel = i
      break
  let total = SendMessageW(hwndListConv, LB_GETCOUNT, 0, 0).int
  if total <= 0: return
  if sel < 0 or sel >= total: sel = 0
  discard SendMessageW(hwndListConv, LB_SETCURSEL, sel.WPARAM, 0)
  discard SetFocus(hwndListConv)

proc atualizarConversasComMeusContatos() =
  if chatIds.len == 0: return
  let selAntes = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  let idSel = if selAntes >= 0 and selAntes < chatVisiveis.len and chatVisiveis[selAntes] >= 0 and
                   chatVisiveis[selAntes] < chatIds.len:
                chatIds[chatVisiveis[selAntes]]
              else: ""
  for i in 0 ..< chatIds.len:
    if i >= chatNomes.len or i >= chatNaoLidas.len or i >= chatSilAte.len or i >= chatFix.len or
       i >= chatUltimaMsg.len or i >= chatUltimaDeMim.len or i >= chatUltimoAck.len or i >= chatUltimoAutor.len:
      break
    let previaLimpa = limparMencoesNoTexto(chatUltimaMsg[i], mapaNomesContatosGlobal, meusContatos)
    if i < chatLinhas.len:
      let t = if i < chatUltimoT.len: chatUltimoT[i] else: 0'i64
      let dur = if i < chatUltimaDuracao.len: chatUltimaDuracao[i] else: 0
      chatLinhas[i] = linhaDaConversa(chatNomes[i], chatNaoLidas[i], chatSilAte[i], chatFix[i],
        sufixoDaConversa(i), previaLimpa, chatUltimaDeMim[i], chatUltimoAck[i],
        chatUltimoAutor[i], ehGrupoId(chatIds[i]), t, dur)
  aplicarFiltroConversas(idSel)

proc textoContagemConversas(): string =
  let abaAtual = indiceGuia()
  if abaAtual == ABA_STATUS: return textoContagemStatus()
  if abaAtual == ABA_CANAIS: return textoContagemCanais()
  let nContatos = buscaContatos.len
  let n = chatVisiveis.len - nContatos
  let semBusca = getWinText(hwndEditBusca).strip().len == 0
  if nContatos > 0:
    let tConv = if n == 1: t("1 conversa", "1 chat", "1 chat") else: $n & t(" conversas", " chats", " chats")
    let tCont = if nContatos == 1: t("1 contato sem conversa", "1 contact with no chat", "1 contacto sin chat")
                else: $nContatos & t(" contatos sem conversa", " contacts with no chat", " contactos sin chat")
    return tConv & t(" e ", " and ", " y ") & tCont & "."
  if n == 0 and abaAtual == ABA_ARQUIVADAS and semBusca: t("Nenhuma conversa arquivada.", "No archived chats.", "Ningún chat archivado.")
  elif abaAtual == ABA_LIGACOES:
    if n == 0: (if semBusca: t("Nenhuma ligação registrada.", "No calls recorded.", "Ninguna llamada registrada.")
                else: t("Nenhuma ligação encontrada.", "No calls found.", "Ninguna llamada encontrada."))
    elif n == 1: t("1 ligação.", "1 call.", "1 llamada.")
    else: $n & t(" ligações.", " calls.", " llamadas.")
  elif abaAtual == ABA_COMUNIDADES:
    if n == 0: (if semBusca: t("Nenhuma comunidade.", "No communities.", "Ninguna comunidad.")
                else: t("Nenhuma comunidade encontrada.", "No communities found.", "Ninguna comunidad encontrada."))
    elif n == 1: t("1 comunidade.", "1 community.", "1 comunidad.")
    else: $n & t(" comunidades.", " communities.", " comunidades.")
  elif n == 0: t("Nenhuma conversa encontrada.", "No chats found.", "Ningún chat encontrado.")
  elif n == 1: t("1 conversa.", "1 chat.", "1 chat.")
  else: $n & t(" conversas.", " chats.", " chats.")

var limpandoBusca = false   ## true enquanto a troca de aba apaga a pesquisa (o EN_CHANGE não refiltra)

proc aoDigitarBusca() =
  if limpandoBusca: return
  buscaIds.setLen(0)
  discard KillTimer(hwndPai, TIMER_BUSCA_ID)
  aplicarFiltroConversas()                 # nomes: filtra na hora, a cada tecla
  if getWinText(hwndEditBusca).strip().len >= 2:
    discard SetTimer(hwndPai, TIMER_BUSCA_ID, 600, nil)   # conteúdo: só quando parar de digitar

proc dispararBuscaConteudo(anunciar: bool) =
  let q = getWinText(hwndEditBusca).strip()
  discard KillTimer(hwndPai, TIMER_BUSCA_ID)
  if abaStatusAtiva():
    aplicarFiltroConversas()
    if anunciar: falar(textoContagemStatus())
    return
  if q.len < 2 or SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == ABA_LIGACOES:   # ligações: já filtradas
    if anunciar: falar(textoContagemConversas())
    return
  buscaAnunciar = anunciar
  enviarComando(CMD_BUSCAR, q)
  if anunciar: falar(t("Pesquisando.", "Searching.", "Buscando."))

proc aoResultadoBusca*(payload: string) =
  let p = payload.split(SEP_GRUPO, 1)
  if p.len < 2 or p[0] != getWinText(hwndEditBusca).strip(): return   # pesquisa já ficou velha
  buscaIds.setLen(0)
  for id in p[1].split(SEP_REG):
    if id.len > 0: buscaIds.add id
  aplicarFiltroConversas()
  if buscaAnunciar:
    buscaAnunciar = false
    falar(textoContagemConversas())

proc limparDigitando() =
  discard KillTimer(hwndPai, TIMER_DIGITANDO_ID)
  if digitandoAberto.len == 0: return
  digitandoAberto = ""
  atualizarTextoCabecalho()

proc aoDigitando*(payload: string) =
  ## Alguém escrevendo ou gravando áudio na conversa aberta: fala uma vez e mostra no cabeçalho.
  ## No grupo, diz quem. Sem o aviso de "parou", some sozinho em 20 s (como no WhatsApp).
  let f = payload.split(SEP_CAMPO)
  if f.len < 4 or chatAbertoId.len == 0 or f[0] != chatAbertoId: return
  if f[2] != "1":
    limparDigitando()
    return
  let audio = f[3] == "2"
  var texto: string
  if ehGrupoId(chatAbertoId):
    # Nome que o backend já resolveu (salvo; senão "~perfil"; senão o número). O mapa da conversa é a reserva.
    var nome = if f.len > 4: f[4].strip() else: ""
    if nome.len == 0: nome = nomeParaMostrar(buscarEmMapaPorId(mapaNomesChatAberto, f[1]))
    if nome.len == 0: nome = t("Alguém", "Someone", "Alguien")
    texto = nome & (if audio: t(" está gravando áudio", " is recording audio", " está grabando audio")
                    else: t(" está digitando", " is typing", " está escribiendo"))
  else:
    texto = if audio: t("gravando áudio", "recording audio", "grabando audio")
            else: t("digitando", "typing", "escribiendo")
  discard SetTimer(hwndPai, TIMER_DIGITANDO_ID, 20000, nil)
  if texto == digitandoAberto: return
  digitandoAberto = texto
  atualizarTextoCabecalho()
  # Com o LiteZapp em outra janela, só o topo da conversa muda: não fala por cima do que a pessoa está fazendo.
  if GetForegroundWindow() == hwndPai:
    falar(if ehGrupoId(chatAbertoId): texto else: chatAbertoNome & " " & texto, false)

proc tratarTimerChat*(id: int): bool =
  if id == TIMER_BUSCA_ID:
    dispararBuscaConteudo(false)
    return true
  if id == TIMER_DIGITANDO_ID:
    limparDigitando()
    return true
  if id == TIMER_MINHA_PRESENCA_ID:
    atualizarMinhaPresenca()
    return true
  false

proc voltarDaAbaStatus() =
  ## Ao fechar a janela de Status, atualiza a aba Status e devolve o foco.
  gruposStatus = agruparStatus(itensStatus)
  if hwndTabs != 0 and SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == ABA_STATUS:
    renderizarStatusNaListaConv(ultimoErroStatusLista)
    if hwndListConv != 0: discard SetFocus(hwndListConv)
  elif chatIds.len > 0:
    aplicarFiltroConversas()

proc listaConvProvisoria*(texto: string) =
  ## Lista de conversas com uma única linha informativa (ex.: "Carregando conversas."), para o leitor
  ## de tela não ler "desconhecido" numa lista vazia. Zera também o estado interno da lista, para
  ## nenhuma linha dela ser confundida com uma conversa real (Enter nela não abre nada).
  chatVisiveis.setLen(0)
  statusGruposVisiveis.setLen(0)
  listaConvIds.setLen(0)
  listaConvLinhas.setLen(0)
  ultimoPayloadChats = ""
  discard SendMessageW(hwndListConv, LB_RESETCONTENT, 0, 0)
  listaAdicionar(hwndListConv, texto)
  discard SendMessageW(hwndListConv, LB_SETCURSEL, 0, 0)

proc chaveListaAtual(): int =
  ## Guia e, em Conversas, o filtro. Trocar qualquer um deles limpa a pesquisa.
  let g = indiceGuia()
  if g == ABA_CONVERSAS: g * 10 + indiceFiltro() else: g * 10

proc limparBuscaAoTrocarAba(chaveNova: int) =
  ## A pesquisa vale só para a guia e o filtro em que foi digitada: ao trocar, o campo é apagado.
  if ultimaChaveLista < 0 or chaveNova == ultimaChaveLista: return
  if hwndEditBusca == 0 or getWinText(hwndEditBusca).len == 0: return
  buscaIds.setLen(0)
  buscaAnunciar = false
  discard KillTimer(hwndPai, TIMER_BUSCA_ID)
  limpandoBusca = true
  setWinText(hwndEditBusca, "")
  limpandoBusca = false

proc anunciarGuia(nome, contagem: string, anunciarNome: bool) =
  ## Nome e contagem saem pelo leitor que estiver aberto (NVDA ou JAWS).
  let prefixo = if anunciarNome or not leitorDeTelaAtivo(): nome & ". " else: ""
  falar(prefixo & contagem, anunciarNome or not leitorDeTelaAtivo())

var anuncioListaNaFila = false
var anuncioListaComNome = false
var anuncioListaComGuia = false

proc pedirAnuncioLista(comNome: bool, comGuia = false) =
  ## Vários cliques de filtro no mesmo instante viram um anúncio só, o do filtro que ficou marcado.
  if comNome: anuncioListaComNome = true
  if comGuia: anuncioListaComGuia = true
  if anuncioListaNaFila or hwndPai == 0: return
  anuncioListaNaFila = true
  discard PostMessageW(hwndPai, UINT(WM_ANUNCIO_LISTA), 0, 0)

proc concluirAnuncioLista*() =
  anuncioListaNaFila = false
  let comNome = anuncioListaComNome
  let comGuia = anuncioListaComGuia
  anuncioListaComNome = false
  anuncioListaComGuia = false
  if indiceGuia() == ABA_STATUS:
    anunciarGuia(t("Status", "Status", "Estados"), textoContagemStatus(), comNome)
  elif indiceGuia() == ABA_CONVERSAS:
    # Ao chegar à guia, diz também o filtro marcado: "Conversas, Todas. 120 conversas."
    if comGuia and (comNome or not leitorDeTelaAtivo()):
      anunciarGuia(nomeAbaAtual() & ", " & nomeFiltroAtual(), textoContagemConversas(), true)
    elif comGuia:
      anunciarGuia("", nomeFiltroAtual() & ". " & textoContagemConversas(), false)
    else:
      anunciarGuia(nomeFiltroAtual(), textoContagemConversas(), comNome)
  else:
    anunciarGuia(nomeAbaAtual(), textoContagemConversas(), comNome)

proc aplicarSelecaoAba(anunciarSempre: bool) =
  if hwndTabs == 0: return
  if ultimoLayoutW > 0: layoutChat(ultimoLayoutW, ultimoLayoutH)
  limparBuscaAoTrocarAba(chaveListaAtual())
  ultimaChaveLista = chaveListaAtual()
  if indiceGuia() == ABA_STATUS:
    ultimaAbaFiltro = ABA_STATUS
    ultimoErroStatusLista = ""
    if not statusSincronizadoUmaVez and not carregandoStatus:
      carregandoStatus = true
      enviarComando(CMD_LISTAR_STATUS)
    renderizarStatusNaListaConv()
    anunciarGuia(t("Status", "Status", "Estados"), textoContagemStatus(), anunciarSempre)
    return
  if indiceGuia() == ABA_CANAIS: pedirCanais(forcar = true)   # pega o que mudou no celular
  aplicarFiltroConversas()
  if indiceGuia() == ABA_CONVERSAS:
    pedirAnuncioLista(anunciarSempre, comGuia = true)
  else:
    anunciarGuia(nomeAbaAtual(), textoContagemConversas(), anunciarSempre)

proc aplicarSelecaoFiltro(anunciarSempre: bool) =
  ## Filtros só existem na guia Conversas. Anuncia só a contagem do filtro marcado.
  if not naGuiaConversas(): return
  limparBuscaAoTrocarAba(chaveListaAtual())
  ultimaChaveLista = chaveListaAtual()
  aplicarFiltroConversas()
  pedirAnuncioLista(anunciarSempre)

proc selecionarAbaPorIndice*(idx: int, focoAtual: HWND = 0, irParaLista = false) =
  ## Seleciona uma guia (Ctrl+1..Ctrl+6) e anuncia a guia, o filtro marcado (em Conversas) e a contagem.
  ## irParaLista (Ctrl+1..Ctrl+6): o foco sempre cai na lista. Sem ele (Ctrl+Tab), nas guias, na pesquisa ou
  ## no filtro que continua na tela o foco fica onde está.
  if hwndTabs == 0 or idx < 0 or idx >= N_GUIAS: return
  discard SendMessageW(hwndTabs, TABM_DEF_SEL, idx.WPARAM, 0)
  let fica = not irParaLista and (focoAtual in [hwndTabs, hwndListConv, hwndEditBusca] or
             (ehBotaoFiltro(focoAtual) and idx == ABA_CONVERSAS))
  aplicarSelecaoAba(anunciarSempre = true)
  # Só depois de montar a lista da guia: o leitor de tela lê a linha certa, e não a da guia anterior.
  if focoAtual != 0 and not fica and hwndListConv != 0:
    if SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int < 0 and
       SendMessageW(hwndListConv, LB_GETCOUNT, 0, 0).int > 0:
      discard SendMessageW(hwndListConv, LB_SETCURSEL, 0, 0)
    discard SetFocus(hwndListConv)

proc tratarNotifyChat*(lParam: LPARAM): bool =
  ## WM_NOTIFY: troca de guia ou de filtro (Todas / Não lidas / Grupos).
  if lParam == 0: return false
  let nm = cast[ptr NMHDR](lParam)
  if cast[int32](nm.code) != TABN_MUDOU: return false
  if nm.hwndFrom == hwndTabs:
    aplicarSelecaoAba(anunciarSempre = false)
    return true
  false

proc preencherChats*(payload: string, doCache: bool = false) =
  let limpandoProvisoria = payload.len == 0 and ultimoPayloadChats.len == 0 and
                           listaConvIds.len == 0 and SendMessageW(hwndListConv, LB_GETCOUNT, 0, 0).int > 0
  if payload == ultimoPayloadChats and not limpandoProvisoria:
    if not doCache: cacheMostrado = false     # a lista real é igual à salva: nada a refazer
    return
  ultimoPayloadChats = payload

  var novosIds, novosNomes, novasLinhas, novosNorm, novosTelefones: seq[string]
  var novosNL: seq[int]
  var novosArq: seq[bool]
  var novosSil: seq[int64]
  var novosFix: seq[bool]
  var novosProprio: seq[bool]
  var novosFlags, novosComTipo, novosComPai, novosComNome, novosComAnn: seq[string]
  var novosUltimaMsg: seq[string]
  var novosUltimaDeMim: seq[bool]
  var novosUltimoAck: seq[int]
  var novosUltimoAutor: seq[string]
  var novosUltimoT: seq[int64]
  var novosUltimaDuracao: seq[int]
  var novosTrancada: seq[bool]
  for reg in payload.split(SEP_REG):
    if reg.len == 0: continue
    let f = reg.split(SEP_CAMPO)
    if f.len < 3: continue
    var n = 0
    try: n = parseInt(f[2])
    except ValueError: discard
    novosIds.add f[0]
    novosNomes.add f[1]
    novosNL.add n
    var sil = 0'i64
    if f.len >= 5:
      try: sil = parseBiggestInt(f[4])
      except ValueError: discard
    let fix = f.len >= 6 and f[5] == "1"
    novosArq.add(f.len >= 4 and f[3] == "1")
    novosTrancada.add(f.len >= 21 and f[20] == "1")
    novosSil.add sil
    novosFix.add fix
    novosFlags.add(if f.len >= 7: f[6] else: "")
    novosComTipo.add(if f.len >= 8: f[7] else: "")
    novosComPai.add(if f.len >= 9: f[8] else: "")
    novosComNome.add(if f.len >= 10: f[9] else: "")
    novosComAnn.add(if f.len >= 11: f[10] else: "")
    novosProprio.add(f.len >= 12 and f[11] == "1")
    let ultimaMsg = if f.len >= 13: f[12] else: ""
    let ultimaDeMim = f.len >= 14 and f[13] == "1"
    var ultimoAck = ACK_DESCONHECIDO
    if f.len >= 15:
      try: ultimoAck = parseInt(f[14])
      except ValueError: discard
    let ultimoAutor = if f.len >= 16: f[15] else: ""
    let foneChat = if f.len >= 17: f[16] else: ""
    # Quem aparece pelo perfil ("~Ana") continua sendo achado pelo número na pesquisa.
    novosNorm.add normalizarBusca(if f[1].startsWith("~") and foneChat.len >= 8: f[1] & " " & formatarFoneLimpo(foneChat)
                                  else: f[1])
    var ultimoT = 0'i64
    if f.len >= 19:
      try: ultimoT = parseBiggestInt(f[18])
      except ValueError: discard
    var ultimaDuracao = 0
    if f.len >= 20:
      try: ultimaDuracao = parseInt(f[19])
      except ValueError: discard
    if f[0].endsWith("@lid") and foneChat.len >= 8:
      let jLid = normalizarJidContato(f[0])
      if jLid.len > 0: mapaLidFoneUi[jLid] = foneChat
    novosTelefones.add foneChat
    novosUltimaMsg.add ultimaMsg
    novosUltimaDeMim.add ultimaDeMim
    novosUltimoAck.add ultimoAck
    novosUltimoAutor.add ultimoAutor
    novosUltimoT.add ultimoT
    novosUltimaDuracao.add ultimaDuracao
    let sufCom = if f.len >= 8 and f[7] == "C": t(" — comunidade", " — community", " — comunidad")
                 elif f.len >= 10 and f[7] == "S" and f[9].len > 0: t(" — grupo da comunidade ", " — community group ", " — grupo de la comunidad ") & f[9]
                 else: ""
    if not ehGrupoId(f[0]) and f[1].len > 0 and not pareceTelefone(f[1]):
      adicionarMapaNomes(mapaNomesContatosGlobal, f[0], f[1])
    let previaLimpa = limparMencoesNoTexto(ultimaMsg, mapaNomesContatosGlobal, meusContatos)
    novasLinhas.add linhaDaConversa(f[1], n, sil, fix, sufCom, previaLimpa, ultimaDeMim, ultimoAck,
                                     ultimoAutor, ehGrupoId(f[0]), ultimoT, ultimaDuracao)

  # Lista salva (cache) é só uma prévia: quando a lista real chega pela primeira vez, a seleção volta
  # ao topo (conversa mais recente) em vez de ficar presa na que estava no topo do cache antigo.
  let soltarSelecao = (not doCache) and cacheMostrado
  if doCache: cacheMostrado = true
  elif soltarSelecao: cacheMostrado = false
  let selAntes = if soltarSelecao: -1 else: SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  # Sincronização trouxe conversas novas e a seleção estava na última da lista: volta para a primeira (a mais
  # recente), como pedido; em qualquer outra posição, a conversa selecionada continua a mesma.
  let naUltima = selAntes >= 0 and chatVisiveis.len > 1 and selAntes == chatVisiveis.len - 1
  let chegaramConversas = novosIds.len > chatIds.len   # só conversas novas; apagar uma não volta ao topo
  let idSel = if naUltima and chegaramConversas: ""
              elif selAntes >= 0 and selAntes < chatVisiveis.len and chatVisiveis[selAntes] >= 0 and
                   chatVisiveis[selAntes] < chatIds.len:
                chatIds[chatVisiveis[selAntes]]
              else: ""

  chatIds = novosIds
  chatNomes = novosNomes
  chatLinhas = novasLinhas
  chatNomesNorm = novosNorm
  chatTelefones = novosTelefones
  reaplicarNomesStatusPelaLista()   # Status que ficaram só com o número ganham o nome que a conversa agora tem
  block nomeDoAberto:   # nome salvo ou PushName podem chegar depois de abrir a conversa: o cabeçalho acompanha
    let ix = chatIds.find(chatAbertoId)
    if chatAbertoId.len == 0 or ehGrupoId(chatAbertoId) or ix < 0 or ix >= chatNomes.len or
       chatNomes[ix].len == 0: break nomeDoAberto
    # O nome com que abriu (ex.: de um grupo) vale mais que uma lista que ainda só tem o número.
    if chatNomes[ix] != chatAbertoNome and not (soNumero(chatNomes[ix]) and chatAbertoNome.startsWith("~")):
      chatAbertoNome = chatNomes[ix]
      atualizarTextoCabecalho()
  chatNaoLidas = novosNL
  chatArq = novosArq
  chatTrancada = novosTrancada
  chatSilAte = novosSil
  chatFix = novosFix
  chatGrupoFlags = novosFlags
  chatComTipo = novosComTipo
  chatComPai = novosComPai
  chatComNome = novosComNome
  chatComAnn = novosComAnn
  chatProprio = novosProprio
  chatUltimaMsg = novosUltimaMsg
  chatUltimaDeMim = novosUltimaDeMim
  chatUltimoAck = novosUltimoAck
  chatUltimoAutor = novosUltimoAutor
  chatUltimoT = novosUltimoT
  chatUltimaDuracao = novosUltimaDuracao
  atualizarEstadoProprioAberto()
  aplicarFiltroConversas(idSel, irParaTopo = idSel.len == 0)
  atualizarNomeChamada()

  if chatsPrimeiraCarga:
    chatsPrimeiraCarga = false
    if chatVisiveis.len > 0 and IsWindowVisible(hwndListConv) != 0:
      discard SetFocus(hwndListConv)
