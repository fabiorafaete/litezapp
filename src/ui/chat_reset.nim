## Clears the chat screen when the session ends.

import winim/lean
import std/[tables, sets]
import winutil, wppapi, audio, message_tools, attachments, group_rules, status_data, status_player, chat_list, calls_tab,
  locked_chats, saved_contacts, i18n
import chat_controls, chat_layout, chat_list_state, chat_tab_info, chat_tabs, chat_windows, group_state,
  link_video_rows, media_state, mention_state, message_rows, open_chat_state, typing_state, voice_playback,
  voice_recording

proc limparEstadoChat*() =
  liberarLeituraLocal()    # chamado no fim do logout (EV_DESCONECTADO): o banco novo já existe
  forgetCalls()
  msgIdAguardandoDownload = ""
  pararReproducao()
  pararMidiaChat()
  descartarVoz(false, false)
  sairModoEnvio(false)
  fecharSeletorMencoes(false)
  chatAbertoId = ""
  chatAbertoProprio = false
  meusContatos.clear()
  grupoParticipantesCache.clear()
  grupoAdminCache.clear()
  grupoParticipantesAberto.setLen(0)
  grupoSouAdminAberto = false
  grupoMetaAberto = MetaGrupoUI()
  grupoMetaCache.clear()
  mencoesAtivas.setLen(0)
  rascunhoMencoesPreEdicao.setLen(0)
  rascunhosMencoes.clear()
  knownNames.clear()
  savedNames.clear()
  lidPhones.clear()
  addressBook.setLen(0)
  mapaNomesChatAberto.clear()
  comAvisos = false
  chatSoAdmin = false
  comPaiAberta = ""
  comAdmin = ""
  comCache.clear()
  limparFila()
  resetarHistorico()
  painelMsgAberto = false
  saidas.setLen(0)
  proxSaidasMeta.setLen(0)
  alvoCitMeta = ("", "", "", false)
  progMidia.clear()
  aguardandoAudioTranscricao.clear()
  transcricoesAutomaticas.clear()
  fecharJanelaStatus()
  resetStatusData()
  if hwndLblConv != 0: setWinText(hwndLblConv, nomesGuias()[TAB_CHATS])
  definirRotuloBusca(rotuloBuscaAtual())
  ultimoPayloadMsgs = ""
  chats.setLen(0)
  modoTrancadas = false
  setSecretCode("")              # the next account must not inherit this one's code
  chatVisiveis.setLen(0)
  listaConvIds.setLen(0)
  listaConvLinhas.setLen(0)
  buscaIds.setLen(0)
  discard SendMessageW(hwndTabs, TABM_DEF_SEL, 0, 0)
  marcarFiltro(FILTER_ALL)
  ultimaChaveLista = chaveListaAtual()
  setWinText(hwndEditBusca, "")
  msgsAtuais.setLen(0)
  linhaMsg.setLen(0)
  linhasTela.setLen(0)
  esquecerTitulosVideo()
  discard SendMessageW(hwndListConv, LB_RESETCONTENT, 0, 0)
  listaAdicionar(hwndListConv, t("Carregando...", "Loading...", "Cargando..."))
  listaAviso(t("Carregando...", "Loading...", "Cargando..."))
  fixadasChat.setLen(0)
  atualizarFixadasUI()
