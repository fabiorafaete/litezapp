## Menus of the chat list.

import winim/lean
import chat_menus, chat_menu_actions, chat_list, calls_tab, call_log
import channel_screen, chat_contact, chat_list_state, chat_list_view, chat_tab_info, chat_windows,
  contact_info, group_creation, whatsapp_links_screen

proc abrirMenuLista*() =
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

proc aplicarEfeitoConv*(info: ConversaInfo, ef: EfeitoConv) =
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

proc abrirMenuConversa*() =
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
