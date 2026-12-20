## "More options" of the open chat, and searching inside it.

import winim/lean
import std/strutils
import accessibility, wppapi, chat_menus, chat_menu_actions, group_details, group_rules, group_actions, i18n
import channel_screen, channels_tab, chat_contact, chat_list_menu, chat_windows, contact_info, group_creation,
  message_lists, open_chat_state

proc searchInChat() =
  ## "Pesquisar" do Mais opções: procura o texto nas mensagens guardadas desta conversa, da mais nova para a
  ## mais antiga (no thread do WPP: a tela não trava). Repetir com o mesmo texto procura a anterior.
  if openChatId.len == 0: return
  var termo = ""
  if not pedirTextoCurto(hwndChatParent, t("Pesquisar na conversa", "Search in chat", "Buscar en el chat"),
                         t("Texto a procurar (repita com o mesmo texto para achar a anterior)", "Text to find (repeat the same text to find the previous one)", "Texto a buscar (repite el mismo texto para encontrar el anterior)"), chatSearchTerm, 200, termo):
    return
  if termo.len == 0:
    falar(t("Digite o texto a procurar.", "Type the text to find.", "Escribe el texto a buscar."))
    return
  if termo != chatSearchTerm: chatSearchLastId = ""
  chatSearchTerm = termo
  falar(t("Pesquisando.", "Searching.", "Buscando."))
  enviarComando(CMD_BUSCAR_NA_CONVERSA, openChatId & SEP_CAMPO & termo & SEP_CAMPO & chatSearchLastId)

proc openChatMoreOptions*(foco: HWND = 0) =
  ## Botão "Mais opções" (⋮) no canto direito do cabeçalho: Enter, Espaço, clique ou Alt+M de qualquer ponto
  ## da conversa. Esc fecha o menu e devolve o foco a `foco` (ou ao botão).
  if openChatId.endsWith("@newsletter"):
    # Canal: os dados e as opções (notificações, deixar de seguir, copiar o link, atualizar).
    let k = channelById(openChatId)
    if k >= 0: channelMenu(k, if foco != 0: 0.HWND else: hwndBtnMoreOptions)
    return
  let (ok, info, idx, propria) = openChatSnapshot()
  if not ok: return
  # Conversa individual: só a temporária em vigor (marcada no submenu, como no grupo)
  let g = if info.grupo: profileGroupOf(info) else: GrupoPerfilUI(temporaria: infoContato(info.id).temporaria)
  var duracao = dsNenhuma
  var temporaria = dtNenhuma
  let acao = escolherAcaoMaisOpcoes(hwndChatParent, hwndBtnMoreOptions, info, propria, g, duracao, temporaria)
  let volta = focusToReturnTo(foco, hwndBtnMoreOptions)
  var texto = ""
  case acao
  of amoAdicionarMembros: addMembersToGroup(info)
  of amoEditarNome:
    if pedirTextoCurto(hwndChatParent, t("Editar nome", "Edit name", "Editar nombre"), t("Nome do grupo", "Group name", "Nombre del grupo"), g.nome, LIMITE_NOME_GRUPO, texto):
      salvarNomeGrupo(info.id, texto)
  of amoEditarDescricao:
    if podeEditarDescricaoAgora(g) and pedirTextoCurto(hwndChatParent, t("Editar descrição", "Edit description", "Editar descripción"), t("Descrição do grupo", "Group description", "Descripción del grupo"), g.descricao,
                                                       LIMITE_DESCRICAO_GRUPO, texto, multilinha = true):
      salvarDescricaoGrupo(info.id, texto)
  of amoTemporarias: definirMensagensTemporarias(info.id, temporaria)
  of amoPermissoes:
    var perm = g.permissoes
    let antes = perm
    if editarPermissoesGrupo(hwndChatParent, perm): salvarPermissoesGrupo(info.id, antes, perm)
  of amoSairGrupo: discard executarAcaoConversa(hwndChatParent, acSairGrupo, info, dsNenhuma, false)
  of amoAdicionarContato: openAddContact(info, idx)
  of amoSilenciar:
    applyChatEffect(info, executarAcaoConversa(hwndChatParent, acSilenciar, info, duracao, false))
  of amoLimparConversa:
    var apagarMidias = false
    if perguntarLimpar(hwndChatParent, nomeDaConversa(info), apagarMidias):
      discard executarAcaoConversa(hwndChatParent, acLimparConversa, info, dsNenhuma, apagarMidias)
  of amoBloquear: discard executarAcaoConversa(hwndChatParent, acBloquear, info, dsNenhuma, false)
  of amoTranscreverSozinha: discard executarAcaoConversa(hwndChatParent, acTranscreverSozinha, info, dsNenhuma, false)
  of amoPesquisar: searchInChat()   # achada: o resultado (EV_BUSCA_CONVERSA) leva o foco à mensagem
  of amoExportar:
    falar(t("Exportando a conversa para a pasta Downloads.", "Exporting the chat to the Downloads folder.", "Exportando el chat a la carpeta Downloads."))
    enviarComando(CMD_EXPORTAR_CONVERSA, info.id & SEP_CAMPO & nomeDaConversa(info))
  of amoAdicionarComunidade: addGroupToCommunity(info.id)
  of amoMidia:
    let goThere = pickChatFile(hwndChatParent, info.id, nomeDaConversa(info))
    if goThere != nil:
      goThere()
      return
  of amoNenhuma: discard
  discard SetFocus(volta)
