## Part of chatview.nim (used with `include`: same module and same variables).
## Menu of the list ("More options") and menu of one chat.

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
  let i = chats.find(info.id)
  if i < 0: return
  let linhaAntes = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  if ef.mudouSil: chats[i].mutedUntil = ef.silAte
  if ef.mudouFix: chats[i].pinned = ef.fix
  if ef.mudouArq: chats[i].archived = ef.arq
  refazerLinha(chats[i])
  aplicarFiltroConversas(info.id)
  if ef.mudouArq and chatVisiveis.len > 0:       # a conversa saiu desta aba: o foco fica na vizinha
    let nova = min(max(linhaAntes, 0), chatVisiveis.len - 1)
    discard SendMessageW(hwndListConv, LB_SETCURSEL, nova.WPARAM, 0)
    discard SendMessageW(hwndListConv, LB_SETCARETINDEX, nova.WPARAM, 0)

proc salvoNaAgenda(id: string): int8 =
  ## 1 = salvo, 0 = não salvo, -1 = agenda ainda não sincronizada (convregras usa a heurística do nome).
  if savedNames.len == 0: -1'i8
  elif findName(savedNames, id).len > 0: 1'i8
  else: 0'i8

proc infoDaConversa(idx: int): ConversaInfo =
  ## Estado da conversa na posição `idx` de chats, lido só da memória da tela (sem rede).
  var totalFix = 0
  for c in chats:
    if c.pinned: inc totalFix
  let c = chats[idx]
  ConversaInfo(id: c.id, nome: c.name, grupo: c.isGroup, arquivada: c.archived, silenciadaAte: c.mutedUntil,
               fixada: c.pinned, totalFixadas: totalFix, grupoFlags: c.groupFlags,
               salvoAgenda: salvoNaAgenda(c.id), trancada: c.locked)

type ConversaAberta = tuple[ok: bool, info: ConversaInfo, idx: int, propria: bool]

proc conversaAberta(): ConversaAberta =
  ## Estado da conversa aberta para o cabeçalho. `idx` = posição em chats, ou -1 (contato sem conversa na
  ## lista). ok = false (e aviso falado) quando não há conversa aberta.
  if chatAbertoId.len == 0:
    falar(t("Abra uma conversa primeiro.", "Open a chat first.", "Abre un chat primero."))
    return
  result.ok = true
  result.idx = chats.find(chatAbertoId)
  result.info = if result.idx >= 0: infoDaConversa(result.idx)
                else: ConversaInfo(id: chatAbertoId, nome: chatAbertoNome, grupo: ehGrupoId(chatAbertoId),
                                   salvoAgenda: salvoNaAgenda(chatAbertoId))
  result.propria = chatAbertoProprio or ehConversaPropria(chatAbertoId)

proc digitosDaConversa(id, nome: string, idx: int): string =
  ## Telefone (só dígitos, com DDI) de uma conversa 1:1: do id, do cache da lista, do mapa @lid ou do nome.
  result = digitosTelefone(id)
  if result.len < 8 and idx >= 0 and idx < chats.len and chats[idx].phone.len >= 8:
    result = chats[idx].phone
  if result.len < 8:
    result = lidPhones.getOrDefault(normalizarJidContato(id))
  if result.len < 8 and pareceTelefone(nome):
    let nv = normalizarNumeroContato(nome)
    if nv.ok and nv.digitos.len >= 8: result = nv.digitos
  if result.len < 8: result = ""

proc nomePerfilDaConversa(info: ConversaInfo): string =
  ## Nome público (do perfil) de quem não está salvo, sem "~"; vazio se só houver o número.
  # Os mapas guardam "Ana", "~Ana" ou já "+55 11 99999-0000 ~Ana" (membro de grupo): perfilDoNome lê todos.
  for nome in [info.nome, findName(knownNames, info.id),
               findName(mapaNomesChatAberto, info.id)]:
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
    hwndPai, hFonteChat, addressBook, nil,
    proc (idAnt, jid, nomeCompleto: string) =
      salvarContatoLocalUi(idAnt, jid, nomeCompleto)
      let chAlvo = chaveCanonicaContato(jid)
      for c in chats.mitems:
        if c.id == jid or c.id == info.id or (chAlvo.len > 0 and chaveCanonicaContato(c.id) == chAlvo):
          c.name = nomeCompleto
          c.searchName = normalizarBusca(nomeCompleto)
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
  for c in chats:
    if c.id.endsWith("@c.us"):
      let numero = c.id.split('@')[0]
      itens.add itemMarcavel(numero, c.name, numero)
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
  if idx == ROW_NO_CHAT and linha < listaConvIds.len and showLinkMenu(hwndPai, listaConvIds[linha]): return
  if idx == ROW_NO_CHAT:            # aba Ligações: a conversa com a pessoa ou o grupo, se houver
    var r: RegistroLigacao
    if linha < listaConvIds.len and findCall(listaConvIds[linha], r): idx = chats.find(alvoParaLigarDeNovo(r))
  if idx < 0 or idx >= chats.len: return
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
