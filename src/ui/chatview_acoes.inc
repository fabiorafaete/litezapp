## Parte de chatview.nim (incluída com `include`: mesmo módulo, mesmas variáveis e mesma ordem).
## Menus e telas das conversas: opções da lista e da conversa, Dados do contato/grupo, Mais opções,
## mensagens fixadas e grupos da comunidade.

proc novoGrupo() =
  ## Mais opções > Novo grupo: escolher membros (agenda) e nome; o servidor cria e a conversa nova abre.
  if contatosSalvosLista.len == 0: enviarComando(CMD_LISTAR_CONTATOS)
  let r = fluxoNovoGrupo(hwndPai, contatosSalvosLista)
  if r.ok: criarGrupo(r.nome, r.membros)

proc pedirEntradaNaComunidade(grupo, nome, comunidade, avisos: string) =
  ## Enter num grupo para participar (no painel dos avisos ou na tela Comunidade), como no WhatsApp: grupo
  ## aberto entra na hora; com aprovação, o pedido vai aos admins. O resultado é falado quando o servidor responde.
  falar(t("Pedindo para entrar em ", "Asking to join ", "Pidiendo entrar en ") & nome & ".")
  enviarComando(CMD_ENTRAR_SUBGRUPO, grupo & SEP_CAMPO & comunidade & SEP_CAMPO & avisos)

proc gruposParaComunidade(): seq[tuple[id, nome: string]] =
  ## Grupos que podem entrar numa comunidade: sou admin e ainda não estão em nenhuma.
  for i in 0 ..< chatIds.len:
    if not ehGrupoId(chatIds[i]) or i >= chatNomes.len: continue
    let flags = if i < chatGrupoFlags.len: chatGrupoFlags[i] else: ""
    let tipo = if i < chatComTipo.len: chatComTipo[i] else: ""
    if podeEntrarNaComunidade(flags, tipo): result.add (id: chatIds[i], nome: chatNomes[i])

proc novaComunidade() =
  ## Mais opções > Nova comunidade: nome, descrição e, se houver, grupos de que você é admin para incluir.
  let r = fluxoNovaComunidade(hwndPai, gruposParaComunidade())
  if r.ok: criarComunidade(r.nome, r.descricao, r.grupos)

proc abrirTelaComunidade(idx: int) =
  ## Enter numa comunidade da guia Comunidades: a tela com avisos, grupos (participo / para participar) e
  ## opções. Abre na hora com o que já se sabe e se completa quando o servidor responde.
  if idx < 0 or idx >= chatIds.len or idx >= chatComPai.len or chatComPai[idx].len == 0: return
  let avisos = chatIds[idx]
  let com = chatComPai[idx]
  var c = if comCache.hasKey(avisos): lerComunidade(comCache[avisos]) else: ComunidadeUI()
  c.avisos = avisos
  c.id = com
  if c.nome.len == 0: c.nome = (if idx < chatComNome.len and chatComNome[idx].len > 0: chatComNome[idx] else: chatNomes[idx])
  var versaoVista = versaoComunidade.getOrDefault(avisos, 0)
  enviarComando(CMD_COMUNIDADE, avisos & SEP_CAMPO & com)
  let pedirDeNovo = proc () = enviarComando(CMD_COMUNIDADE, avisos & SEP_CAMPO & com)
  var abrir: tuple[id, nome: string]
  let acoes = AcoesComunidade(
    abrirConversa: proc (id, nome: string): bool =
      abrir = (id, nome)
      true,
    entrar: proc (g: GrupoCom) = pedirEntradaNaComunidade(g.id, g.nome, com, avisos),
    salvarNome: proc (nome: string) =
      salvarNomeGrupo(com, nome)
      pedirDeNovo(),
    salvarDescricao: proc (descricao: string) =
      salvarDescricaoGrupo(com, descricao)
      pedirDeNovo(),
    convidar: proc () = compartilharLinkGrupo(com),
    adicionarGrupos: proc (dlg: HWND) =
      var itens: seq[ItemMarcavel]
      for g in gruposParaComunidade(): itens.add itemMarcavel(g.id, g.nome, "")
      if itens.len == 0:
        falar(t("Nenhum grupo para adicionar. Só entram grupos de que você é admin e que não estão em outra comunidade.", "No group to add. Only groups you admin that are not in another community.", "Ningún grupo para añadir. Solo entran grupos de los que eres admin y que no están en otra comunidad."))
        return
      let marcados = escolherVarios(dlg, t("Adicionar grupos existentes", "Add existing groups", "Añadir grupos existentes"), t("Grupos de que você é admin", "Groups you admin", "Grupos de los que eres admin"), t("Adicionar", "Add", "Añadir"),
                                    itens, proc (n: int): string = (if n == 0: t("Selecione pelo menos 1 grupo.", "Select at least 1 group.", "Selecciona al menos 1 grupo.") else: ""))
      if marcados.len > 0:
        falar(t("Adicionando os grupos.", "Adding the groups.", "Añadiendo los grupos."))
        enviarComando(CMD_VINCULAR_GRUPOS, com & SEP_CAMPO & avisos & SEP_CAMPO & marcados.join(",")),
    sair: proc (dlg: HWND): bool =
      if MessageBoxW(dlg, t("Sair da comunidade ", "Leave the community ", "Salir de la comunidad ") & c.nome & t("? Você também sairá de todos os grupos dela.", "? You will also leave all of its groups.", "? También saldrás de todos sus grupos."),
                     t("Sair da comunidade", "Leave the community", "Salir de la comunidad"), MB_YESNO or MB_ICONQUESTION) != IDYES:
        falar(t("Cancelado.", "Canceled.", "Cancelado."))
        return false
      falar(t("Saindo da comunidade.", "Leaving the community.", "Saliendo de la comunidad."))
      enviarComando(CMD_SAIR_COMUNIDADE, com)
      true)
  mostrarComunidade(hwndPai, c, acoes,
    proc (): tuple[mudou: bool, c: ComunidadeUI] =
      let v = versaoComunidade.getOrDefault(avisos, 0)
      if v == versaoVista or not comCache.hasKey(avisos): return (false, ComunidadeUI())
      versaoVista = v
      var novo = lerComunidade(comCache[avisos])
      if novo.nome.len == 0: novo.nome = c.nome
      if novo.id.len == 0: novo.id = com
      c = novo
      (true, novo))
  if abrir.id.len > 0:
    abrirChat(abrir.id, abrir.nome)
    falar(abrir.nome & ".")
  else:
    discard SetFocus(hwndListConv)

proc aoGrupoCriado*(payload: string) =
  ## EV_GRUPO_CRIADO: id SEP_CAMPO nome SEP_CAMPO comunidade(1/0). Grupo: abre a conversa nova (como no
  ## WhatsApp). Comunidade: só avisa; ela aparece na lista com o grupo de avisos.
  let f = payload.split(SEP_CAMPO)
  if f.len < 3 or f[0].len == 0: return
  if f[2] == "1":
    falar(t("Comunidade ", "Community ", "Comunidad ") & f[1] & t(" criada.", " created.", " creada."))
    return
  abrirChat(f[0], f[1])
  falar(t("Grupo ", "Group ", "Grupo ") & f[1] & t(" criado.", " created.", " creado."))

proc abrirLinkWhatsAppDigitado()   # mais abaixo, com os links do WhatsApp

proc abrirMenuLista() =
  ## Botão "Mais opções": novo grupo, nova comunidade, marcar como lidas, favoritas.
  ## (Arquivadas e Ligações ficam nas abas, junto de Todas, Não lidas e Grupos.)
  let acao = escolherAcaoLista(hwndPai)
  case acao
  of alNovoGrupo: novoGrupo()
  of alNovaComunidade: novaComunidade()
  of alAbrirLinkWhatsApp: abrirLinkWhatsAppDigitado()
  of alNenhuma: discard
  else: executarAcaoLista(hwndPai, acao)
  discard SetFocus(hwndBtnOpcoesLista)

proc aplicarEfeitoConv(info: ConversaInfo, ef: EfeitoConv) =
  ## Atualiza a tela na hora; a lista que o WPP manda logo depois confirma o mesmo estado.
  let i = chatIds.find(info.id)
  if i < 0 or i >= chatArq.len or i >= chatSilAte.len or i >= chatFix.len or i >= chatLinhas.len: return
  let linhaAntes = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  if ef.mudouSil: chatSilAte[i] = ef.silAte
  if ef.mudouFix: chatFix[i] = ef.fix
  if ef.mudouArq: chatArq[i] = ef.arq
  if ef.mudouSil or ef.mudouFix:
    let ultima = if i < chatUltimaMsg.len: chatUltimaMsg[i] else: ""
    let deMim = i < chatUltimaDeMim.len and chatUltimaDeMim[i]
    let ack = if i < chatUltimoAck.len: chatUltimoAck[i] else: ACK_DESCONHECIDO
    let autor = if i < chatUltimoAutor.len: chatUltimoAutor[i] else: ""
    let t = if i < chatUltimoT.len: chatUltimoT[i] else: 0'i64
    let dur = if i < chatUltimaDuracao.len: chatUltimaDuracao[i] else: 0
    chatLinhas[i] = linhaDaConversa(chatNomes[i], chatNaoLidas[i], chatSilAte[i], chatFix[i], sufixoDaConversa(i),
                                     ultima, deMim, ack, autor, ehGrupoId(info.id), t, dur)
  aplicarFiltroConversas(info.id)
  if ef.mudouArq and chatVisiveis.len > 0:       # a conversa saiu desta aba: o foco fica na vizinha
    let nova = min(max(linhaAntes, 0), chatVisiveis.len - 1)
    discard SendMessageW(hwndListConv, LB_SETCURSEL, nova.WPARAM, 0)
    discard SendMessageW(hwndListConv, LB_SETCARETINDEX, nova.WPARAM, 0)

proc salvoNaAgenda(id: string): int8 =
  ## 1 = salvo, 0 = não salvo, -1 = agenda ainda não sincronizada (convregras usa a heurística do nome).
  if mapaNomesSalvos.len == 0: -1'i8
  elif buscarEmMapaPorId(mapaNomesSalvos, id).len > 0: 1'i8
  else: 0'i8

proc infoDaConversa(idx: int): ConversaInfo =
  ## Estado da conversa na posição `idx` de chatIds, lido só da memória da tela (sem rede).
  var totalFix = 0
  for fx in chatFix:
    if fx: inc totalFix
  ConversaInfo(id: chatIds[idx], nome: chatNomes[idx], grupo: ehGrupoId(chatIds[idx]),
               arquivada: idx < chatArq.len and chatArq[idx],
               silenciadaAte: (if idx < chatSilAte.len: chatSilAte[idx] else: 0'i64),
               fixada: idx < chatFix.len and chatFix[idx], totalFixadas: totalFix,
               grupoFlags: (if idx < chatGrupoFlags.len: chatGrupoFlags[idx] else: ""),
               salvoAgenda: salvoNaAgenda(chatIds[idx]))

type ConversaAberta = tuple[ok: bool, info: ConversaInfo, idx: int, propria: bool]

proc conversaAberta(): ConversaAberta =
  ## Estado da conversa aberta para o cabeçalho. `idx` = posição em chatIds, ou -1 (contato sem conversa na
  ## lista). ok = false (e aviso falado) quando não há conversa aberta.
  if chatAbertoId.len == 0:
    falar(t("Abra uma conversa primeiro.", "Open a chat first.", "Abre un chat primero."))
    return
  result.ok = true
  result.idx = chatIds.find(chatAbertoId)
  result.info = if result.idx >= 0 and result.idx < chatNomes.len: infoDaConversa(result.idx)
                else: ConversaInfo(id: chatAbertoId, nome: chatAbertoNome, grupo: ehGrupoId(chatAbertoId),
                                   salvoAgenda: salvoNaAgenda(chatAbertoId))
  if result.idx >= chatNomes.len: result.idx = -1
  result.propria = chatAbertoProprio or ehConversaPropria(chatAbertoId)

proc digitosDaConversa(id, nome: string, idx: int): string =
  ## Telefone (só dígitos, com DDI) de uma conversa 1:1: do id, do cache da lista, do mapa @lid ou do nome.
  result = digitosTelefone(id)
  if result.len < 8 and idx >= 0 and idx < chatTelefones.len and chatTelefones[idx].len >= 8:
    result = chatTelefones[idx]
  if result.len < 8:
    result = mapaLidFoneUi.getOrDefault(normalizarJidContato(id))
  if result.len < 8 and pareceTelefone(nome):
    let nv = normalizarNumeroContato(nome)
    if nv.ok and nv.digitos.len >= 8: result = nv.digitos
  if result.len < 8: result = ""

proc nomePerfilDaConversa(info: ConversaInfo): string =
  ## Nome público (do perfil) de quem não está salvo, sem "~"; vazio se só houver o número.
  let ix = chatIds.find(info.id)
  if ix >= 0 and ix < chatPerfis.len and chatPerfis[ix].len > 0: return chatPerfis[ix]
  if info.id == chatAbertoId and chatAbertoPerfil.len > 0: return chatAbertoPerfil
  # Os mapas guardam "Ana", "~Ana" ou já "+55 11 99999-0000 ~Ana" (membro de grupo): perfilDoNome lê todos.
  for nome in [buscarEmMapaPorId(mapaNomesContatosGlobal, info.id), buscarEmMapaPorId(mapaNomesChatAberto, info.id),
               info.nome]:
    result = perfilDoNome(nome)
    if result.len > 0: return

proc abrirAdicionarContato(info: ConversaInfo, idx: int, nome = "", numero = "") =
  ## "Adicionar aos contatos": mesmo diálogo de Nova conversa, direto em "Novo contato", já com número e nome.
  ## `nome` e `numero` (contato recebido numa mensagem) valem no lugar dos da conversa.
  let numDig = digitosDaConversa(info.id, info.nome, idx)
  let numIni = if numero.len > 0: numero
               elif numDig.len >= 8: "+" & numDig
               else: ""
  abrirNovaConversaDialogo(
    hwndPai, hFonteChat, contatosSalvosLista, nil,
    proc (idAnt, jid, nomeCompleto: string) =
      salvarContatoLocalUi(idAnt, jid, nomeCompleto)
      let chAlvo = chaveCanonicaContato(jid)
      for ci in 0 ..< chatIds.len:
        if chatIds[ci] == jid or chatIds[ci] == info.id or
           (chAlvo.len > 0 and chaveCanonicaContato(chatIds[ci]) == chAlvo):
          if ci < chatNomes.len: chatNomes[ci] = nomeCompleto
          if ci < chatNomesNorm.len: chatNomesNorm[ci] = normalizarBusca(nomeCompleto)
      atualizarConversasComMeusContatos(),
    nil,
    ddiPadrao = ddiPadraoDeIds(meusContatos),
    diretoNovoContato = true,
    numeroInicialDireto = numIni,
    nomePerfilDireto = (if nome.len > 0: nome else: nomePerfilDaConversa(info))
  )

proc adicionarMembrosAoGrupo(info: ConversaInfo) =
  ## Escolhe contatos (pesquisa e marcação, o mesmo seletor do Novo grupo) e pede ao servidor para adicioná-los.
  var itens: seq[ItemMarcavel]
  for j in 0 ..< chatIds.len:
    if chatIds[j].endsWith("@c.us") and j < chatNomes.len:
      let numero = chatIds[j].split('@')[0]
      itens.add itemMarcavel(numero, chatNomes[j], numero)
  if itens.len == 0:
    falar(t("Nenhum contato disponível.", "No contact available.", "Ningún contacto disponible."))
    return
  adicionarMembros(info, escolherVarios(hwndPai, t("Adicionar membros a ", "Add members to ", "Añadir miembros a ") & info.nome, t("Contatos", "Contacts", "Contactos"), t("Adicionar", "Add", "Añadir"),
                                        itens, erroMembrosNovoGrupo))

proc abrirDadosDaLista(info: ConversaInfo, idx: int)   # mais abaixo, depois das telas de dados

proc abrirMenuConversa() =
  ## Tecla Aplicação numa conversa da lista: dados, bloquear, adicionar aos contatos, limpar, arquivar, fixar, silenciar.
  if abaCanaisAtiva():
    menuDoCanalSelecionado()
    return
  let linha = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  if linha < 0 or linha >= chatVisiveis.len: return
  var idx = chatVisiveis[linha]
  if idx == LINHA_SEM_CONVERSA and linha < listaConvIds.len and menuDoLink(listaConvIds[linha]): return
  if idx == LINHA_SEM_CONVERSA:            # aba Ligações: a conversa com a pessoa ou o grupo, se houver
    var r: RegistroLigacao
    if linha < listaConvIds.len and acharLigacao(listaConvIds[linha], r): idx = chatIds.find(alvoParaLigarDeNovo(r))
  if idx < 0 or idx >= chatIds.len or idx >= chatNomes.len: return
  let info = infoDaConversa(idx)
  var duracao = dsNenhuma
  let acao = escolherAcaoConversa(hwndPai, info, duracao)
  var apagarMidias = false
  if acao in {acLimparConversa, acApagarConversa} and
     not perguntarLimpar(hwndPai, nomeDaConversa(info), apagarMidias, apagar = acao == acApagarConversa,
                         saiDoGrupo = acao == acApagarConversa and podeSairDoGrupo(info)):
    discard SetFocus(hwndListConv)
    return
  if acao == acAdicionarContato:
    abrirAdicionarContato(info, idx)
    discard SetFocus(hwndListConv)
    return
  if acao == acAdicionarMembros:
    adicionarMembrosAoGrupo(info)
    discard SetFocus(hwndListConv)
    return
  if acao == acDados:
    abrirDadosDaLista(info, idx)
    return
  if acao != acNenhuma:
    aplicarEfeitoConv(info, executarAcaoConversa(hwndPai, acao, info, duracao, apagarMidias))
  discard SetFocus(hwndListConv)

# ---------------------------------------------------------------------------------------------
# Cabeçalho da conversa aberta: nome do contato (abre "Dados do contato") e botão "Mais opções" (⋮)
# ---------------------------------------------------------------------------------------------

proc ehCabecalhoConversa(h: HWND): bool = h != 0 and (h == hwndLblMsg or h == hwndBtnMaisOpcoes or h == hwndBtnLigar)

proc focoDeVolta(foco, padrao: HWND): HWND =
  ## Para onde o foco volta ao fechar uma janela/menu do cabeçalho: de onde o atalho foi usado, ou `padrao`.
  if foco != 0 and IsWindowVisible(foco) != 0 and IsWindowEnabled(foco) != 0: foco else: padrao

proc mostrarDadosDoContato(pai: HWND, info: ConversaInfo, idx: int, propria: bool) =
  ## "Dados do contato" de qualquer contato (o da conversa aberta ou um membro de grupo). Tudo vem da
  ## memória/cache local: abre na hora. O recado e os grupos em comum, se ainda não vieram, são pedidos agora
  ## e a linha mostra "carregando" (Enter nela relê). Quem chama devolve o foco.
  let numFmt = formatarFoneLimpo(digitosDaConversa(info.id, info.nome, idx))
  let nome = if propria: nomeDaConversa(info)
             else: nomeParaDados(buscarEmMapaPorId(mapaNomesSalvos, info.id), nomePerfilDaConversa(info),
                                 (if numFmt.len > 0: numFmt else: formatarSeFone(info.nome)))
  let robo = ehRoboWhatsApp(info.id)
  if not propria and not robo: pedirInfoContato(info.id)      # atualiza em segundo plano (barato)
  proc textoDe(it: ItemDadosContato): string =
    let extra = infoContato(info.id)
    case it
    of idcFoto: t("Foto do perfil", "Profile photo", "Foto del perfil")
    of idcNome: nome
    of idcNumero: (if numFmt.len > 0: numFmt else: t("Número de telefone indisponível", "Phone number unavailable", "Número de teléfono no disponible"))
    of idcRecado:
      let recado = recadoLocal(info.id)
      if recado.texto.len > 0: t("Recado: ", "About: ", "Info: ") & recado.texto & (if recado.data.len > 0: ", " & recado.data else: "")
      elif propria or robo: t("Recado: não disponível", "About: not available", "Info: no disponible")
      elif not extra.recadoCarregado: t("Recado: carregando", "About: loading", "Info: cargando")
      else: t("Recado: não disponível ou oculto pela privacidade", "About: not available or hidden by privacy", "Info: no disponible u oculto por la privacidad")
    of idcMidia: t("Mídia, links e docs", "Media, links and docs", "Multimedia, enlaces y docs")
    of idcTemporarias:
      t("Mensagens temporárias", "Disappearing messages", "Mensajes temporales") & (if extra.temporaria != dtNenhuma: ": " & textoTemporaria(extra.temporaria) else: "")
    of idcTrancar: t("Trancar conversa", "Chat lock", "Bloqueo del chat")
    of idcGruposComum:
      if not extra.carregada: t("Grupos em comum: carregando", "Groups in common: loading", "Grupos en común: cargando")
      elif extra.grupos.len == 0: t("Nenhum grupo em comum", "No groups in common", "Ningún grupo en común")
      else: $extra.grupos.len & (if extra.grupos.len == 1: t(" grupo em comum", " group in common", " grupo en común") else: t(" grupos em comum", " groups in common", " grupos en común"))
    of idcFavoritos: (if contatoFavorito(info.id): t("Remover dos Favoritos", "Remove from Favorites", "Quitar de Favoritos") else: t("Adicionar aos Favoritos", "Add to Favorites", "Añadir a Favoritos"))
    of idcDenunciar: t("Denunciar ", "Report ", "Denunciar ") & nome
  var linhas: seq[LinhaDadosContato]
  for it in itensDadosContato(info, propria):
    linhas.add LinhaDadosContato(item: it, texto: textoDe(it))
  var depois: proc () = nil          # abrir um grupo em comum: só depois que a tela fechar
  mostrarDadosContato(pai, t("Dados do contato", "Contact info", "Datos del contacto"), linhas, textoAtual = textoDe,
    aoAcionar = proc (dlg: HWND, it: ItemDadosContato): tuple[fechar: bool, novoTexto: string] =
      case it
      of idcNome, idcNumero, idcRecado:            # só leitura: Enter repete o texto (o recado pode ter chegado)
        let t = textoDe(it)
        falar(t)
        return (false, t)
      of idcFoto:
        pedirFotoPerfil(info.id, nome)
      of idcTemporarias:
        let d = escolherDuracaoTemporaria(dlg, GetFocus(), infoContato(info.id).temporaria)
        if d != dtNenhuma: definirMensagensTemporarias(info.id, d)
      of idcGruposComum:
        let extra = infoContato(info.id)
        let t = textoDe(it)
        if extra.grupos.len == 0:
          falar(t)
          return (false, t)
        var nomes: seq[string]
        for g in extra.grupos: nomes.add g.nome
        var escolhido = -1
        mostrarListaAcionavel(dlg, t, nomes, proc (d2: HWND, i: int): tuple[fechar: bool, novoTexto: string] =
          escolhido = i
          (true, ""))
        if escolhido >= 0:
          let g = extra.grupos[escolhido]
          depois = proc () = abrirChat(g.id, g.nome)
          return (true, "")
        return (false, t)
      else: executarDadosContatoPendente(it, info)
      (false, ""))
  if depois != nil: depois()

proc grupoPerfilDe(info: ConversaInfo): GrupoPerfilUI =
  ## ViewModel do grupo, só com o que a tela já tem em memória (participantes, admin e o que o servidor
  ## informou do grupo: descrição, "só admins editam/enviam" e temporárias). Sem rede: abre na hora.
  ## Grupo aberto: o estado da conversa aberta; outro grupo (tecla Aplicação na lista): o cache por grupo.
  let aberto = info.id == chatAbertoId
  let parts = if aberto: grupoParticipantesAberto else: grupoParticipantesCache.getOrDefault(info.id, @[])
  let admin = if aberto: grupoSouAdminAberto else: grupoAdminCache.getOrDefault(info.id, false)
  let meta = if aberto: grupoMetaAberto else: grupoMetaCache.getOrDefault(info.id)
  var ps: seq[ParticipanteGrupoUI]
  for p in parts: ps.add participanteUI(p)
  # Flags vazias (grupo fora da lista ou ainda não carregado) não dão permissão: só "1" ou ser admin.
  grupoPerfilDaMeta(info.id, nomeDaConversa(info), ps, meta,
                    souAdmin = admin,
                    podeAdicionar = admin,   # a DLL não informa se membros comuns adicionam
                    podeEnviar = (if aberto: not somenteLeituraCom() else: admin or not meta.soAdminsEnviam),
                    participa = info.grupoFlags != "0",
                    soAdminsEnviamConhecido = aberto and chatSoAdmin)

proc conversaDoMembro(p: ParticipanteGrupoUI): tuple[id, nome: string] =
  ## Conversa 1:1 com um membro: a que já existe na lista (pelo id, pelo número ou pela chave canônica, mesmo
  ## quando o membro chega como @lid); senão uma nova pelo número. Evita abrir conversa vazia em duplicidade.
  result.nome = nomeDoMembro(p)
  let jid = normalizarJidContato(p.jid)
  var dig = digitosTelefone(jid)
  if dig.len < 8: dig = mapaLidFoneUi.getOrDefault(jid)
  let chave = if dig.len >= 8: chaveCanonicaContato(dig & "@c.us") else: ""
  for i in 0 ..< chatIds.len:
    let c = chatIds[i]
    if c == p.jid or c == jid or (dig.len >= 8 and digitosTelefone(c) == dig) or
       (chave.len > 0 and chaveCanonicaContato(c) == chave):
      result.id = c
      if i < chatNomes.len and chatNomes[i].len > 0: result.nome = chatNomes[i]
      return
  result.id = if dig.len >= 8: dig & "@c.us" else: jid

proc contatoVcardSalvo(c: ContatoVcard): bool =
  c.digitos.len >= 8 and buscarEmMapaPorId(mapaNomesSalvos, c.digitos & "@c.us").len > 0

proc contatosDaMsgSalvos(m: MsgUi): bool =
  ## Todos os contatos da mensagem já estão na agenda? Aí o menu não mostra "Adicionar".
  let lista = contatosDaMensagem(m.id)
  for c in lista:
    if not contatoVcardSalvo(c): return false
  lista.len > 0

proc contatoEscolhidoDaMsg(m: MsgUi, titulo: string, soNaoSalvos = false): ContatoVcard =
  ## O contato da mensagem; se ela traz vários, pergunta qual. Nome vazio = cancelou ou não há dados.
  var lista = contatosDaMensagem(m.id)
  if lista.len == 0:
    falar(t("Os dados deste contato não estão guardados neste computador.",
            "This contact's details aren't saved on this computer.",
            "Los datos de este contacto no están guardados en este equipo."))
    return
  if soNaoSalvos: lista.keepItIf(not contatoVcardSalvo(it))
  if lista.len == 0: return
  if lista.len == 1: return lista[0]
  var linhas: seq[string]
  for c in lista:
    let fone = if c.digitos.len > 0: formatarFoneLimpo(c.digitos) else: c.telefone
    linhas.add c.nome & (if fone.len > 0 and fone != c.nome: ", " & fone else: "")
  let i = escolherContatoDaMsg(hwndPai, titulo, linhas)
  if i >= 0 and i < lista.len: return lista[i]

proc conversarComContatoDaMsg(m: MsgUi): bool =
  ## "Conversar" numa mensagem de contato: abre a conversa que já existe com ele ou uma nova.
  let c = contatoEscolhidoDaMsg(m, t("Conversar com", "Message", "Enviar mensaje a"))
  if c.nome.len == 0: return false
  if c.digitos.len < 8:
    falar(t("Este contato não tem um número do WhatsApp.", "This contact doesn't have a WhatsApp number.",
            "Este contacto no tiene un número de WhatsApp."))
    return false
  let jid = c.digitos & "@c.us"
  let salvo = buscarEmMapaPorId(mapaNomesSalvos, jid)
  let conversa = conversaDoMembro(ParticipanteGrupoUI(jid: jid, nomeSalvo: (if salvo.len > 0: salvo else: c.nome)))
  abrirChat(conversa.id, conversa.nome)
  falar(t("Conversa com ", "Chat with ", "Chat con ") & conversa.nome & ".")
  true

proc adicionarContatoDaMsg(m: MsgUi) =
  ## "Adicionar" numa mensagem de contato: a janela de adicionar contato, já com o nome e o número dele.
  let c = contatoEscolhidoDaMsg(m, t("Adicionar contato", "Add contact", "Añadir contacto"), soNaoSalvos = true)
  if c.nome.len == 0: return
  let numero = if c.digitos.len > 0: "+" & c.digitos
               else: numeroInicialNovoContato(c.telefone, ddiPadraoDeIds(meusContatos))
  abrirAdicionarContato(ConversaInfo(id: (if c.digitos.len > 0: c.digitos & "@c.us" else: ""), nome: c.nome), -1,
                        c.nome, numero)

proc infoDoMembro(p: ParticipanteGrupoUI): ConversaInfo =
  ## Membro de grupo como conversa 1:1 (para Dados e Adicionar aos contatos).
  let nome = if p.nomeSalvo.len > 0: p.nomeSalvo
             elif p.nomePush.len > 0: p.nomePush
             else: p.numeroFormatado
  ConversaInfo(id: p.jid, nome: nome, salvoAgenda: (if p.nomeSalvo.len > 0: 1'i8 else: 0'i8))

proc abrirDadosGrupo(info: ConversaInfo, foco: HWND) =
  ## Tela "Dados do grupo". O que precisa fechar a tela antes (abrir outra conversa, outro diálogo do
  ## programa) fica em `depois` e roda quando ela fecha; o resto acontece com a tela aberta.
  let g = grupoPerfilDe(info)
  var versaoVista = versaoGrupoUi.getOrDefault(info.id, 0)
  let abertaAntes = chatAbertoId
  var depois: proc () = nil
  var devolverFoco = true            # falso quando a ação abre outra janela que deve ficar com o foco
  mostrarDadosGrupo(hwndPai, g, AcoesDadosGrupo(
    adicionarMembros: proc (dlg: HWND): bool =
      depois = proc () = adicionarMembrosAoGrupo(info)
      true,
    sairDoGrupo: proc (dlg: HWND): bool =
      depois = proc () = discard executarAcaoConversa(hwndPai, acSairGrupo, info, dsNenhuma, false)
      true,
    membro: proc (dlg: HWND, acao: AcaoMembro, p: ParticipanteGrupoUI): bool =
      case acao
      of ambConversar:
        let c = conversaDoMembro(p)
        depois = proc () = abrirChat(c.id, c.nome)
        true
      of ambLigar, ambVideo:
        let c = conversaDoMembro(p)
        depois = proc () = solicitarLigacao(c.id, c.nome, acao == ambVideo)
        devolverFoco = false         # a janela da chamada fica na frente
        true
      of ambDados:
        mostrarDadosDoContato(dlg, infoDoMembro(p), -1, false)
        false
      of ambAdicionarContato:
        depois = proc () = abrirAdicionarContato(infoDoMembro(p), -1)
        true
      of ambTornarAdmin, ambRemoverAdmin, ambRemoverDoGrupo:
        membroDoGrupo(dlg, info.id, acao, p.jid, nomeDoMembro(p))
        false                        # a lista nova chega pelo servidor; a tela segue aberta e se refaz
      of ambNenhuma: false),
    proc (): tuple[mudou: bool, ui: GrupoPerfilUI] =
      let v = versaoGrupoUi.getOrDefault(info.id, 0)
      if v == versaoVista: return (false, GrupoPerfilUI())
      versaoVista = v
      (true, grupoPerfilDe(info)))
  if depois != nil: depois()
  # Volta para onde estava (cabeçalho ou lista), a não ser que "Conversar" tenha aberto outra conversa.
  if devolverFoco and chatAbertoId == abertaAntes: discard SetFocus(focoDeVolta(foco, hwndLblMsg))

proc abrirDados(info: ConversaInfo, idx: int, propria: bool, foco: HWND) =
  ## "Dados do contato" ou "Dados do grupo", com as regras de cada um, venha do cabeçalho ou da lista. Ao
  ## fechar, o foco volta a `foco` (ou ao nome no cabeçalho), a não ser que a tela tenha aberto outra conversa.
  if info.grupo:
    abrirDadosGrupo(info, foco)
    return
  let abertaAntes = chatAbertoId
  mostrarDadosDoContato(hwndPai, info, idx, propria)
  if chatAbertoId == abertaAntes: discard SetFocus(focoDeVolta(foco, hwndLblMsg))

proc abrirDadosContato(foco: HWND = 0) =
  ## Enter ou clique no nome do contato/grupo, ou Ctrl+I de qualquer ponto da conversa: "Dados do contato" ou
  ## "Dados do grupo". Esc fecha e devolve o foco a `foco` (ou ao nome no cabeçalho).
  if chatAbertoId.endsWith("@newsletter"):
    let k = canalPorId(chatAbertoId)
    if k >= 0: abrirTelaCanal(k)
    return
  let (ok, info, idx, propria) = conversaAberta()
  if not ok: return
  voltarAoNomeDoContato()
  abrirDados(info, idx, propria, foco)

var dadosGrupoPendente: tuple[id: string, desde: float]   ## grupo pedido pela lista, esperando os membros

proc abrirDadosDaLista(info: ConversaInfo, idx: int) =
  ## "Dados do contato" / "Dados do grupo" pela tecla Aplicação na lista, com as mesmas regras do cabeçalho.
  ## Grupo cujos membros ainda não vieram: pede ao servidor e abre quando chegarem (aoParticipantesGrupo).
  if info.grupo and grupoParticipantesCache.getOrDefault(info.id, @[]).len == 0 and info.id != chatAbertoId:
    dadosGrupoPendente = (id: info.id, desde: epochTime())
    falar(t("Carregando os dados do grupo.", "Loading group info.", "Cargando los datos del grupo."))
    enviarComando(CMD_PARTICIPANTES_GRUPO, info.id)
    return
  abrirDados(info, idx, ehConversaPropria(info.id), hwndListConv)

proc abrirDadosGrupoPendente(gid: string) =
  ## Chegaram os membros do grupo pedido pela lista: abre a tela (se o pedido não ficou velho).
  if dadosGrupoPendente.id.len == 0 or dadosGrupoPendente.id != gid: return
  let velho = epochTime() - dadosGrupoPendente.desde > 15.0
  dadosGrupoPendente = (id: "", desde: 0.0)
  if velho: return
  let i = chatIds.find(gid)
  if i < 0 or i >= chatNomes.len: return
  abrirDadosGrupo(infoDaConversa(i), hwndListConv)

aoGrupoCarregado = abrirDadosGrupoPendente

proc pesquisarNaConversa() =
  ## "Pesquisar" do Mais opções: procura o texto nas mensagens guardadas desta conversa, da mais nova para a
  ## mais antiga (no thread do WPP: a tela não trava). Repetir com o mesmo texto procura a anterior.
  if chatAbertoId.len == 0: return
  var termo = ""
  if not pedirTextoCurto(hwndPai, t("Pesquisar na conversa", "Search in chat", "Buscar en el chat"),
                         t("Texto a procurar (repita com o mesmo texto para achar a anterior)", "Text to find (repeat the same text to find the previous one)", "Texto a buscar (repite el mismo texto para encontrar el anterior)"), buscaConvTermo, 200, termo):
    return
  if termo.len == 0:
    falar(t("Digite o texto a procurar.", "Type the text to find.", "Escribe el texto a buscar."))
    return
  if termo != buscaConvTermo: buscaConvUltimoId = ""
  buscaConvTermo = termo
  falar(t("Pesquisando.", "Searching.", "Buscando."))
  enviarComando(CMD_BUSCAR_NA_CONVERSA, chatAbertoId & SEP_CAMPO & termo & SEP_CAMPO & buscaConvUltimoId)

proc abrirMaisOpcoesConversa(foco: HWND = 0) =
  ## Botão "Mais opções" (⋮) no canto direito do cabeçalho: Enter, Espaço, clique ou Alt+M de qualquer ponto
  ## da conversa. Esc fecha o menu e devolve o foco a `foco` (ou ao botão).
  if chatAbertoId.endsWith("@newsletter"):
    # Canal: os dados e as opções (notificações, deixar de seguir, copiar o link, atualizar).
    let k = canalPorId(chatAbertoId)
    if k >= 0: menuDoCanal(k, if foco != 0: 0.HWND else: hwndBtnMaisOpcoes)
    return
  let (ok, info, idx, propria) = conversaAberta()
  if not ok: return
  # Conversa individual: só a temporária em vigor (marcada no submenu, como no grupo)
  let g = if info.grupo: grupoPerfilDe(info) else: GrupoPerfilUI(temporaria: infoContato(info.id).temporaria)
  var duracao = dsNenhuma
  var temporaria = dtNenhuma
  let acao = escolherAcaoMaisOpcoes(hwndPai, hwndBtnMaisOpcoes, info, propria, g, duracao, temporaria)
  let volta = focoDeVolta(foco, hwndBtnMaisOpcoes)
  var texto = ""
  case acao
  of amoAdicionarMembros: adicionarMembrosAoGrupo(info)
  of amoEditarNome:
    if pedirTextoCurto(hwndPai, t("Editar nome", "Edit name", "Editar nombre"), t("Nome do grupo", "Group name", "Nombre del grupo"), g.nome, LIMITE_NOME_GRUPO, texto):
      salvarNomeGrupo(info.id, texto)
  of amoEditarDescricao:
    if podeEditarDescricaoAgora(g) and pedirTextoCurto(hwndPai, t("Editar descrição", "Edit description", "Editar descripción"), t("Descrição do grupo", "Group description", "Descripción del grupo"), g.descricao,
                                                       LIMITE_DESCRICAO_GRUPO, texto, multilinha = true):
      salvarDescricaoGrupo(info.id, texto)
  of amoTemporarias: definirMensagensTemporarias(info.id, temporaria)
  of amoPermissoes:
    var perm = g.permissoes
    let antes = perm
    if editarPermissoesGrupo(hwndPai, perm): salvarPermissoesGrupo(info.id, antes, perm)
  of amoSairGrupo: discard executarAcaoConversa(hwndPai, acSairGrupo, info, dsNenhuma, false)
  of amoAdicionarContato: abrirAdicionarContato(info, idx)
  of amoSilenciar:
    aplicarEfeitoConv(info, executarAcaoConversa(hwndPai, acSilenciar, info, duracao, false))
  of amoLimparConversa:
    var apagarMidias = false
    if perguntarLimpar(hwndPai, nomeDaConversa(info), apagarMidias):
      discard executarAcaoConversa(hwndPai, acLimparConversa, info, dsNenhuma, apagarMidias)
  of amoBloquear: discard executarAcaoConversa(hwndPai, acBloquear, info, dsNenhuma, false)
  of amoTranscreverSozinha: discard executarAcaoConversa(hwndPai, acTranscreverSozinha, info, dsNenhuma, false)
  of amoDenunciar: denunciarGrupo(info.id)
  of amoPesquisar: pesquisarNaConversa()   # achada: o resultado (EV_BUSCA_CONVERSA) leva o foco à mensagem
  of amoExportar:
    falar(t("Exportando a conversa para a pasta Downloads.", "Exporting the chat to the Downloads folder.", "Exportando el chat a la carpeta Downloads."))
    enviarComando(CMD_EXPORTAR_CONVERSA, info.id & SEP_CAMPO & nomeDaConversa(info))
  of amoMidia, amoAdicionarComunidade: executarMaisOpcoesPendente(acao)
  of amoNenhuma: discard
  discard SetFocus(volta)

proc focarListaFixadas() =
  ## Tab / Shift+Tab chegando na área: começa sempre pela mais recente.
  if SendMessageW(hwndListFix, LB_GETCOUNT, 0, 0).int > 0:
    discard SendMessageW(hwndListFix, LB_SETCURSEL, 0, 0)
  discard SetFocus(hwndListFix)

proc fixadaSelecionada(): int =
  let r = SendMessageW(hwndListFix, LB_GETCURSEL, 0, 0).int
  if r >= 0 and r < fixLinhaIds.len: r else: -1

proc carregarAteMsg(ehProcurada: proc (m: MsgUi): bool): bool =
  ## A mensagem procurada (fixada ou respondida) é mais antiga que o histórico em memória: lê do SQLite local,
  ## numa só consulta, tudo o que vem antes da primeira carregada e acrescenta apenas o trecho até ela.
  if chatAbertoId.len == 0 or todasMsgs.len == 0 or todasMsgs[0].id.len == 0: return false
  try:
    let corpo = payloadMsgsLocal(chatAbertoId, LIMITE_BUSCA_FIXADA, todasMsgs[0].id)
    let p = corpo.split(SEP_GRUPO, 1)
    if p.len < 2: return false
    let velhas = msgsDoCorpo(p[1])
    var pos = -1
    for k in countdown(velhas.len - 1, 0):
      if ehProcurada(velhas[k]):
        pos = k
        break
    if pos < 0: return false
    var novas: seq[MsgUi]
    let comparar = min(todasMsgs.len, 100)   # repetidas só existem na borda
    for k in pos ..< velhas.len:
      var repetida = false
      for i in 0 ..< comparar:
        if mesmaMsg(todasMsgs[i], velhas[k]):
          repetida = true
          break
      if not repetida: novas.add velhas[k]
    if novas.len == 0: return false
    todasMsgs = novas & todasMsgs
    return true
  except Exception:
    return false

proc focarMsgDoHistorico(i: int) =
  ## Foco na mensagem de índice `i` de todasMsgs, trazendo para a tela o trecho dela se estiver fora.
  let ini = indiceTodas(idPrimeiraVisivel)
  var linha = -1
  if ini >= 0 and i >= ini: linha = linhaDaMsg(i - ini)
  if linha < 0:
    reconstruirLista(max(0, i - 20), todasMsgs[i].id, false)
  else:
    discard SendMessageW(hwndListMsg, LB_SETCURSEL, linha.WPARAM, 0)
    atualizarBotaoReproduzir()
  historicoVisitado = true
  discard SetFocus(hwndListMsg)

proc textoParaComparar(s: string): string = s.multiReplace(("\r", " "), ("\n", " ")).splitWhitespace().join(" ")

proc irParaMsgRespondida(m: MsgUi) =
  ## Alt+Shift+Q ou "Ir para a mensagem respondida": leva o foco à mensagem que `m` responde.
  if m.citTipo.len == 0 and m.citTexto.len == 0 and m.citId.len == 0:
    falar(t("Esta mensagem não é uma resposta.", "This message is not a reply.", "Este mensaje no es una respuesta."))
    return
  if m.citTipo.startsWith("status"):
    falar(t("Esta é uma resposta a um status, que não fica na conversa.", "This is a reply to a status, which is not kept in the chat.", "Esta es una respuesta a un estado, que no queda en el chat."))
    return
  let base = idBaseMsg(m.citId)
  let trecho = textoParaComparar(m.citTexto)
  let citadaMinha = m.citEu
  proc ehEla(x: MsgUi): bool =
    ## Pelo id. Resposta gravada antes de o id ser guardado: pelo texto e por quem escreveu.
    if x.id.len == 0 or x.id == m.id: return false
    if base.len > 0: return idBaseMsg(x.id) == base
    trecho.len > 0 and x.euMesmo == citadaMinha and (citadaMinha or not ehGrupoId(chatAbertoId) or x.remetente == m.citAutor) and
      textoParaComparar(x.texto) == trecho
  proc procurar(): int =
    var fim = todasMsgs.high       # a respondida vem sempre antes da resposta
    if m.id.len > 0:
      let propria = indiceTodas(m.id)
      if propria >= 0: fim = propria - 1
    for k in countdown(fim, 0):
      if ehEla(todasMsgs[k]): return k
    -1
  var i = procurar()
  if i < 0 and carregarAteMsg(ehEla): i = procurar()
  if i < 0:
    falar(t("A mensagem respondida não está no histórico guardado neste computador.", "The replied message is not in the history stored on this computer.", "El mensaje respondido no está en el historial guardado en este ordenador."))
    return
  # Sem o id, duas mensagens iguais da mesma pessoa não se distinguem: vai à mais próxima da resposta e avisa.
  var iguais = 0
  if base.len == 0:
    for k in 0 .. i:
      if ehEla(todasMsgs[k]): inc iguais
  focarMsgDoHistorico(i)
  if iguais > 1:
    falar(t("Há outras mensagens iguais a esta. A respondida pode ser outra.",
            "There are other messages identical to this one. The replied one may be another.",
            "Hay otros mensajes iguales a este. El respondido puede ser otro."), false)

proc irParaMsgFixada(id: string) =
  ## Enter numa fixada: leva o foco para essa mensagem na lista de mensagens da conversa.
  if id.len == 0 or chatAbertoId.len == 0: return
  var i = indiceTodas(id)
  if i < 0 and carregarAteMsg(proc (m: MsgUi): bool = m.id == id): i = indiceTodas(id)
  if i < 0:
    falar(t("Esta mensagem fixada não está no histórico carregado. Role a conversa para cima para carregar mais mensagens.", "This pinned message is not in the loaded history. Scroll up in the chat to load more messages.", "Este mensaje fijado no está en el historial cargado. Desplázate hacia arriba en el chat para cargar más mensajes."))
    return
  focarMsgDoHistorico(i)

proc irParaFixadaSelecionada() =
  let r = fixadaSelecionada()
  if r < 0:
    falar(t("Nenhuma mensagem fixada selecionada.", "No pinned message selected.", "Ningún mensaje fijado seleccionado."))
    return
  irParaMsgFixada(fixLinhaIds[r])

proc desafixarFixadaSelecionada() =
  let r = fixadaSelecionada()
  if r < 0: return
  let id = fixLinhaIds[r]
  desafixarMsg(chatAbertoId, id)
  atualizarFixadasUI()           # se era a última, a área some e o foco vai para as mensagens
  redesenharMsgsPorId(@[id])

proc abrirGrupoDaComunidade() =
  ## Enter na lista de grupos: avisos = volta para as mensagens; grupo onde já participo = abre; senão pede entrada.
  let r = SendMessageW(hwndListCom, LB_GETCURSEL, 0, 0).int
  if r < 0 or r >= comMapa.len: return
  let m = comMapa[r]
  if m == -1:
    discard SetFocus(hwndListMsg)
    falar(t("Avisos da comunidade.", "Community announcements.", "Avisos de la comunidad."))
    return
  if m == -2:
    falar(listaTexto(hwndListCom, r))
    return
  let i = m
  if i >= comIds.len: return
  if comPart[i]:
    abrirChat(comIds[i], comNomes[i])
    falar(t("Grupo ", "Group ", "Grupo ") & comNomes[i] & ".")
  elif i < comPedido.len and comPedido[i]:
    falar(t("Pedido enviado. Aguardando um admin aprovar.", "Request sent. Waiting for an admin to approve.", "Solicitud enviada. Esperando a que un admin apruebe."))
  else:
    pedirEntradaNaComunidade(comIds[i], comNomes[i], comPaiAberta, chatAbertoId)

proc aoBuscaConversa*(payload: string) =
  ## EV_BUSCA_CONVERSA: chatId SEP_CAMPO termo SEP_CAMPO msgId (vazio = nenhuma mais antiga com o texto).
  let f = payload.split(SEP_CAMPO)
  if f.len < 3 or f[0] != chatAbertoId or f[1] != buscaConvTermo: return
  if f[2].len == 0:
    falar(if buscaConvUltimoId.len > 0: t("Não há mensagens mais antigas com ", "No older messages with ", "No hay mensajes más antiguos con ") & f[1] & "."
          else: t("Nenhuma mensagem com ", "No message with ", "Ningún mensaje con ") & f[1] & t(" nesta conversa.", " in this chat.", " en este chat."))
    buscaConvUltimoId = ""
    return
  buscaConvUltimoId = f[2]
  irParaMsgFixada(f[2])              # mesma rotina das fixadas: carrega o trecho do banco e põe o foco nela

# --- links do WhatsApp: mensagem, protocolo "whatsapp:" e "Mais opções" (tela em linkwhatsapp.nim) ---

proc nomeDoCriador(id, pn: string): string {.nimcall.} =
  ## Quem criou o grupo ou o link: contato salvo, nome conhecido ou o número.
  for j in [pn, id]:
    if j.len > 0:
      let n = nomeDaConversaPorId(j)
      if n.len > 0: return n
  if pn.len > 0: "+" & pn.split('@')[0] else: ""

proc participaDoGrupo(jid: string): bool {.nimcall.} = chatIds.find(jid) >= 0

proc devolverFoco(h: HWND) =
  if h != 0 and IsWindow(h) != 0: discard SetFocus(h)

proc abrirLinkWhatsAppNaTela(url: string): bool {.nimcall.} =
  ## Link do WhatsApp: a tela do próprio programa (como no WhatsApp), nunca o navegador.
  ## false = não é link do WhatsApp (quem chamou segue com o navegador).
  let wa = lerLinkWhatsApp(url)
  if wa.tipo == lwNenhum or hwndPai == 0: return false
  result = true
  if wa.tipo in {lwGrupo, lwChamada} and not neonizeConvitesDisponivel():
    falar(textoFalhaLinkWhatsApp(wa.tipo, "dll"))
    return
  let foco = GetFocus()
  let e = mostrarLinkWhatsApp(hwndPai, wa, nomeDoCriador, participaDoGrupo)
  if not e.escolheu:
    devolverFoco(foco)
    return
  case e.acao
  of acvEntrarGrupo, acvPedirEntrada:
    let pedido = e.acao == acvPedirEntrada
    falar(if pedido: t("Enviando o pedido.", "Sending the request.", "Enviando la solicitud.")
          else: t("Entrando no grupo ", "Joining the group ", "Uniéndote al grupo ") & e.grupo.nome & ".")
    enviarComando(CMD_GRUPO_ENTRAR_LINK, wa.codigo & SEP_CAMPO & e.grupo.nome & SEP_CAMPO & (if pedido: "1" else: "0"))
    devolverFoco(foco)
  of acvAbrirConversa:
    let n = nomeDaConversaPorId(e.grupo.jid)
    abrirChat(e.grupo.jid, (if n.len > 0: n else: e.grupo.nome))
  of acvEntrarChamada:
    entrarNoLinkChamada(wa.url, e.chamada.video)
  of acvSeguirCanal:
    falar(t("Seguindo o canal.", "Following the channel.", "Siguiendo el canal."))
    enviarComando(CMD_SEGUIR_CANAL_LINK, wa.url)
    devolverFoco(foco)
  of acvAbrirCanal:
    let ix = canalPorId(e.canal.id)
    if ix >= 0: abrirTelaCanal(ix)
    else: falar(t("O canal ainda não apareceu na lista. Tente de novo em instantes.", "The channel isn't in the list yet. Try again in a moment.", "El canal aún no aparece en la lista. Inténtalo de nuevo en un momento."))

proc aoGrupoEntrarLink*(payload: string) =
  ## EV_GRUPO_ENTRAR_LINK: jid SEP_CAMPO nome SEP_CAMPO erro SEP_CAMPO pedido. Entrou: abre a conversa do grupo.
  let f = payload.split(SEP_CAMPO)
  if f.len < 4: return
  let (jid, nome, erro, pedido) = (f[0], f[1], f[2], f[3] == "1")
  if erro.len > 0:
    falar(textoFalhaLinkWhatsApp(lwGrupo, erro))
    return
  if not pedido and jid.len > 0: abrirChat(jid, nome)
  falar(textoEntrouNoGrupo(nome, pedido))

proc abrirLinkExterno*(url: string) =
  ## Link que chegou de fora (protocolo "whatsapp:", linha de comando ou "Abrir link do WhatsApp").
  if not abrirLinkWhatsAppNaTela(url):
    falar(t("Este tipo de link do WhatsApp ainda não abre no LiteZapp.", "This kind of WhatsApp link doesn't open in LiteZapp yet.", "Este tipo de enlace de WhatsApp aún no se abre en LiteZapp."))

proc abrirLinkWhatsAppDigitado() =
  ## "Mais opções" > "Abrir link do WhatsApp": o link que veio de fora (no computador, o site do link de chamada
  ## não passa para nenhum aplicativo). Sempre pede o link: um link do WhatsApp copiado já vem no campo,
  ## selecionado, e colar outro (Ctrl+V) ou digitar o substitui. O botão é Abrir.
  let copiado = textoDaAreaDeTransferencia().strip()
  let inicial = if copiado.len <= 300 and lerLinkWhatsApp(copiado).tipo != lwNenhum: copiado else: ""
  var link = ""
  if not pedirTextoCurto(hwndPai, t("Abrir link do WhatsApp", "Open WhatsApp link", "Abrir enlace de WhatsApp"),
                         t("Link do grupo, da chamada ou do canal", "Group, call or channel link", "Enlace del grupo, de la llamada o del canal"),
                         inicial, 300, link, rotuloOk = t("Abrir", "Open", "Abrir")) or link.strip().len == 0:
    return
  abrirLinkExterno(link.strip())
