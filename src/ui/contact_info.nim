## Contact info and group info, for the open chat, the list, members and shared contacts.

import winim/lean
import std/[strutils, tables, sequtils]
import accessibility, wppapi, message_tools, message_popup, call_screen_window, chat_menus, chat_menu_actions, mentions, contact_rules,
  contact_details, group_details, group_rules, group_actions, meta_ai_rules, chat_list, saved_contacts, i18n
import channel_screen, channels_tab, chat_access, chat_contact, chat_header, chat_list_state, chat_opening,
  chat_windows, group_state, open_chat_state
from std/times import epochTime
from phone_numbers import formatarFoneLimpo

var dadosGrupoPendente: tuple[id: string, desde: float]   ## grupo pedido pela lista, esperando os membros

proc ehCabecalhoConversa*(h: HWND): bool = h != 0 and (h == hwndBtnDados or h == hwndBtnMaisOpcoes or h == hwndBtnLigar)

proc focoDeVolta*(foco, padrao: HWND): HWND =
  ## Para onde o foco volta ao fechar uma janela/menu do cabeçalho: de onde o atalho foi usado, ou `padrao`.
  if foco != 0 and IsWindowVisible(foco) != 0 and IsWindowEnabled(foco) != 0: foco else: padrao

proc mostrarDadosDoContato(pai: HWND, info: ConversaInfo, idx: int, propria: bool) =
  ## "Dados do contato" de qualquer contato (o da conversa aberta ou um membro de grupo). Tudo vem da
  ## memória/cache local: abre na hora. O recado e os grupos em comum, se ainda não vieram, são pedidos agora
  ## e a tela mostra "carregando" até a resposta chegar. Quem chama devolve o foco.
  let numFmt = formatarFoneLimpo(digitosDaConversa(info.id, info.nome, idx))
  let nome = if propria: nomeDaConversa(info)
             else: nomeParaMostrar(identidade(findName(savedNames, info.id), nomePerfilDaConversa(info),
                                             (if numFmt.len > 0: numFmt else: info.nome)))
  let robo = ehRoboWhatsApp(info.id)
  if not propria and not robo: pedirInfoContato(info.id)      # atualiza em segundo plano (barato)
  proc textoDe(it: ItemDadosContato): string =
    let extra = infoContato(info.id)
    case it
    of idcFoto: t("Ver foto do perfil", "View profile photo", "Ver foto del perfil")
    of idcNome: nome
    of idcNumero: (if numFmt.len > 0: numFmt else: t("Número de telefone indisponível", "Phone number unavailable", "Número de teléfono no disponible"))
    of idcRecado:
      let recado = recadoLocal(info.id)
      if recado.texto.len > 0: recado.texto & (if recado.data.len > 0: ", " & recado.data else: "")
      elif propria or robo: t("Não disponível", "Not available", "No disponible")
      elif not extra.recadoCarregado: t("Carregando...", "Loading...", "Cargando...")
      else: t("Não disponível ou oculto pela privacidade", "Not available or hidden by privacy", "No disponible u oculto por la privacidad")
    of idcMidia: t("Mídia, links e docs", "Media, links and docs", "Multimedia, enlaces y docs")
    of idcTemporarias:
      t("Mensagens temporárias", "Disappearing messages", "Mensajes temporales") & (if extra.temporaria != dtNenhuma: ": " & textoTemporaria(extra.temporaria) else: "")
    of idcTrancar: (if info.trancada: t("Destrancar conversa", "Unlock chat", "Desbloquear chat")
                    else: t("Trancar conversa", "Lock chat", "Bloquear chat"))
    of idcGruposComum:
      if not extra.carregada: t("Grupos em comum: carregando", "Groups in common: loading", "Grupos en común: cargando")
      elif extra.grupos.len == 0: t("Nenhum grupo em comum", "No groups in common", "Ningún grupo en común")
      else: $extra.grupos.len & (if extra.grupos.len == 1: t(" grupo em comum", " group in common", " grupo en común") else: t(" grupos em comum", " groups in common", " grupos en común"))
    of idcFavoritos: (if contatoFavorito(info.id): t("Remover dos Favoritos", "Remove from Favorites", "Quitar de Favoritos") else: t("Adicionar aos Favoritos", "Add to Favorites", "Añadir a Favoritos"))
    of idcDenunciar: t("Denunciar ", "Report ", "Denunciar ") & nome
  var linhas: seq[LinhaDadosContato]
  for it in itensNaTelaDadosContato(info, propria):
    linhas.add LinhaDadosContato(item: it, texto: textoDe(it))
  var depois: proc () = nil          # abrir um grupo em comum: só depois que a tela fechar
  mostrarDadosContato(pai, t("Dados do contato", "Contact info", "Datos del contacto"), linhas, textoAtual = textoDe,
    aoAcionar = proc (dlg: HWND, it: ItemDadosContato): tuple[fechar: bool, novoTexto: string] =
      case it
      of idcNome, idcNumero, idcRecado: discard    # campos só de leitura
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

proc grupoPerfilDe*(info: ConversaInfo): GrupoPerfilUI =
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
  if dig.len < 8: dig = lidPhones.getOrDefault(jid)
  let chave = if dig.len >= 8: chaveCanonicaContato(dig & "@c.us") else: ""
  for chat in chats:
    let c = chat.id
    if c == p.jid or c == jid or (dig.len >= 8 and digitosTelefone(c) == dig) or
       (chave.len > 0 and chaveCanonicaContato(c) == chave):
      result.id = c
      if chat.name.len > 0: result.nome = chat.name
      return
  result.id = if dig.len >= 8: dig & "@c.us" else: jid

proc contatoVcardSalvo(c: ContatoVcard): bool =
  c.digitos.len >= 8 and findName(savedNames, c.digitos & "@c.us").len > 0

proc contatosDaMsgSalvos*(m: MsgUi): bool =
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

proc conversarComContatoDaMsg*(m: MsgUi): bool =
  ## "Conversar" numa mensagem de contato: abre a conversa que já existe com ele ou uma nova.
  let c = contatoEscolhidoDaMsg(m, t("Conversar com", "Message", "Enviar mensaje a"))
  if c.nome.len == 0: return false
  if c.digitos.len < 8:
    falar(t("Este contato não tem um número do WhatsApp.", "This contact doesn't have a WhatsApp number.",
            "Este contacto no tiene un número de WhatsApp."))
    return false
  let jid = c.digitos & "@c.us"
  let salvo = findName(savedNames, jid)
  let conversa = conversaDoMembro(ParticipanteGrupoUI(jid: jid, nomeSalvo: (if salvo.len > 0: salvo else: c.nome)))
  abrirChat(conversa.id, conversa.nome)
  falar(t("Conversa com ", "Chat with ", "Chat con ") & conversa.nome & ".")
  true

proc adicionarContatoDaMsg*(m: MsgUi) =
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
  if devolverFoco and chatAbertoId == abertaAntes: discard SetFocus(focoDeVolta(foco, hwndBtnDados))

proc abrirDados(info: ConversaInfo, idx: int, propria: bool, foco: HWND) =
  ## "Dados do contato" ou "Dados do grupo", com as regras de cada um, venha do cabeçalho ou da lista. Ao
  ## fechar, o foco volta a `foco` (ou ao nome no cabeçalho), a não ser que a tela tenha aberto outra conversa.
  if info.grupo:
    abrirDadosGrupo(info, foco)
    return
  let abertaAntes = chatAbertoId
  mostrarDadosDoContato(hwndPai, info, idx, propria)
  if chatAbertoId == abertaAntes: discard SetFocus(focoDeVolta(foco, hwndBtnDados))

proc abrirDadosContato*(foco: HWND = 0) =
  ## Enter ou clique no nome do contato/grupo, ou Ctrl+I de qualquer ponto da conversa: "Dados do contato" ou
  ## "Dados do grupo". Esc fecha e devolve o foco a `foco` (ou ao nome no cabeçalho).
  if chatAbertoId.endsWith("@newsletter"):
    let k = canalPorId(chatAbertoId)
    if k >= 0: abrirTelaCanal(k)
    return
  let (ok, info, idx, propria) = conversaAberta()
  if not ok: return
  abrirDados(info, idx, propria, foco)

proc abrirDadosDaLista*(info: ConversaInfo, idx: int) =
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
  let i = chats.find(gid)
  if i < 0: return
  abrirDadosGrupo(infoDaConversa(i), hwndListConv)

aoGrupoCarregado = abrirDadosGrupoPendente
