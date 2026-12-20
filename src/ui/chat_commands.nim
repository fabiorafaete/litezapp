## Clicks and notifications (WM_COMMAND) of the controls of the chat screen.

import winim/lean
import accessibility, winutil, wppapi, message_tools, attachments, i18n
import chat_header, chat_layout, chat_list_menu, chat_list_open, chat_options, chat_search, chat_tabs,
  chat_windows, contact_info, group_creation, link_video_player, media_playback, mention_picker, mention_state,
  message_actions, message_composer, message_rows, open_chat_state, pc_audio_recording, pinned_messages,
  typing_state, voice_playback, voice_recording

proc pedirDesconectar*() =
  ## Item do menu principal (Alt): pergunta e, se confirmado, desconecta o aparelho.
  if MessageBoxW(hwndPai, t("Desconectar este aparelho do WhatsApp?", "Disconnect this device from WhatsApp?", "¿Desconectar este dispositivo de WhatsApp?"), t("Confirmar", "Confirm", "Confirmar"),
                 MB_YESNO or MB_ICONQUESTION) == IDYES:
    enviarComando(CMD_SAIR)

proc tratarComandoChat*(id, code: int): bool =
  if id == ID_EDIT_BUSCA:
    if code == EN_MUDOU: aoDigitarBusca()
    return true
  if id == ID_EDIT_MSG:
    if code == EN_MUDOU: aoDigitarMsg()
    return true
  if id == ID_LIST_MENCOES:
    if code == LBN_DBLCLK:
      let idx = SendMessageW(hwndListMencoes, LB_GETCURSEL, 0, 0).int
      if idx >= 0 and idx < candidatosMencao.len:
        indiceMencao = idx
        confirmarMencaoSelecionada(false)
      discard SetFocus(hwndEditMsg)
      return true
    if code == LBN_SELCHANGE:
      let idx = SendMessageW(hwndListMencoes, LB_GETCURSEL, 0, 0).int
      if idx >= 0 and idx < candidatosMencao.len:
        indiceMencao = idx
        falar(candidatosMencao[idx].nomeExibicao & ", " & $(idx + 1) & t(" de ", " of ", " de ") & $candidatosMencao.len)
      discard SetFocus(hwndEditMsg)
      return true
    return false
  if id >= ID_REMOVER_BASE and id < ID_REMOVER_BASE + MAX_FILA:
    let index = id - ID_REMOVER_BASE
    if index >= 0 and index < fila.len:
      let nomeRemovido = fila[index].nome
      removerAnexo(index)
      reconstruirControles(hwndPai, hFonteChat, painelMsgAberto)
      sincronizarBotaoEnviar()
      if fila.len > 0 and ctlRemover.len > 0:
        discard SetFocus(ctlRemover[min(index, min(fila.len, ctlRemover.len) - 1)])
      else: discard SetFocus(hwndEditMsg)
      falar(t("Removido ", "Removed ", "Quitado ") & nomeRemovido & ". " &
        (if fila.len == 0: t("Fila vazia.", "Queue empty.", "Cola vacía.") else: $fila.len & t(" na fila.", " in the queue.", " en la cola.")))
    return true

  if code == LBN_DBLCLK and id == ID_LIST_FIX:
    irParaFixadaSelecionada()
    return true
  if code == LBN_SELCHANGE and id == ID_LIST_FIX:
    if not leitorDeTelaAtivo():
      let idx = SendMessageW(hwndListFix, LB_GETCURSEL, 0, 0).int
      if idx >= 0: falar(listaTexto(hwndListFix, idx))
    return true
  if code == LBN_DBLCLK and id == ID_LIST_COM:
    abrirGrupoDaComunidade()
    return true
  if code == LBN_SELCHANGE and id == ID_LIST_COM:
    if not leitorDeTelaAtivo():
      let idx = SendMessageW(hwndListCom, LB_GETCURSEL, 0, 0).int
      if idx >= 0: falar(listaTexto(hwndListCom, idx))
    return true
  if code == LBN_DBLCLK and id == ID_LIST_CONV:
    abrirConversaSelecionada()
    return true
  if code == LBN_DBLCLK and id == ID_LIST_MSG:
    if acionarBotaoVideo(): return true
    let idx = indiceMsgSelecionada()
    if idx >= 0 and idx < msgsAtuais.len and msgEhMidiaMpv(msgsAtuais[idx]):
      reproduzirMidiaMsg(msgsAtuais[idx])
    elif idx >= 0 and idx < msgsAtuais.len and isPicture(msgsAtuais[idx]):
      visualizarMidia(msgsAtuais[idx])
    elif idx >= 0 and idx < msgsAtuais.len and not msgEhReproduzivel(msgsAtuais[idx]) and
         linkCount(msgsAtuais[idx]) > 0:
      abrirLinkDaMensagem(msgsAtuais[idx])
    else:
      reproduzirMensagemSelecionada()
    return true
  if code == LBN_SELCHANGE and id == ID_LIST_CONV:
    if not leitorDeTelaAtivo():
      let idx = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
      if idx >= 0: falar(listaTexto(hwndListConv, idx))
    return true
  if code == LBN_KILLFOCUS and id == ID_LIST_MSG:
    releaseHeldRows()
    return true
  if code == LBN_SELCHANGE and id == ID_LIST_MSG:
    releaseHeldRows()
    atualizarBotaoReproduzir()
    if not leitorDeTelaAtivo():
      let idx = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
      if idx >= 0: falar(listaTexto(hwndListMsg, idx))
    return true

  case id
  of ID_BTN_OPCOES_LISTA:
    abrirMenuLista()
    return true
  of ID_BTN_DADOS:         # clique no nome, no alto da conversa
    abrirDadosContato()
    return true
  of ID_BTN_MAIS_OPCOES:   # clique no ⋮ do cabeçalho (o teclado é tratado em tratarTeclaChat)
    abrirMaisOpcoesConversa()
    return true
  of ID_BTN_LIGAR:         # clique no Ligar do cabeçalho
    abrirMenuLigar()
    return true
  of ID_BTN_NOVO_STATUS:
    abrirNovoStatus()
    return true
  of ID_BTN_CRIAR_LINK:
    abrirCriarLink()
    return true
  of ID_RAD_TODAS, ID_RAD_NAO_LIDAS, ID_RAD_GRUPOS:
    if code == BN_CLICKED: aplicarSelecaoFiltro(anunciarSempre = false)
    return true
  of ID_BTN_REPROD:
    if estadoVoz == 2: reproduzirPrevia()
    else: reproduzirMensagemSelecionada()
    return true
  of ID_BTN_DESCARTAR:
    descartarVoz()
    return true
  of ID_BTN_EMOJIS:
    abrirSeletorEmojisConversa()
    return true
  of ID_BTN_ANEXAR:
    escolherAnexoComMenu()
    return true
  of ID_BTN_ENVIAR:
    enviarTexto()
    return true
  of ID_BTN_GRAVAR:
    alternarGravacao()
    return true
  of ID_BTN_AUDIO_PC:
    abrirMenuAudioComputador()
    return true
  else:
    return false
