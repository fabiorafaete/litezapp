## Sends each event of the WhatsApp thread to the module that handles it.

import winim/lean
import accessibility, winutil, wppapi, chat_menu_actions, background, sounds, group_actions, message_events,
  status_actions, status_sync, locked_chats, channel_posts, channels_tab, chat_access, chat_header,
  chat_list_view, chat_reset, join_requests, chat_search, chat_tabs, group_creation, media_playback, message_actions,
  message_buttons, message_history, message_menu, outgoing_messages, pinned_messages, voice_transcripts, whatsapp_links_screen
import account_menu, accounts, connection_events, login_screen, main_window_state, sync_progress, window_return
from create_call_link import aoLinkChamada
from whatsapp_link_dialog import aoLinkWhatsApp

proc handleEvent*(k: int, s: string) =
  case k
  of EV_STATUS:
    setWinText(hwndLblStatus, s)
    if severalAccounts and escondido: falar(noticePrefix() & s, false)   # says which one, without cutting the others
    else: falar(s)
  of EV_STATUS_LISTA:
    mostrarListaStatus(hwndMain, s)
  of EV_STATUS_AO_VIVO:
    registrarStatusAoVivo(s)
  of EV_STATUS_VISTO:
    aoStatusVisto(s)
  of EV_STATUS_VISTO_EXT:
    aoStatusVistoExterno(s)
  of EV_STATUS_PUBLICADO:
    aoResultadoPublicarStatus(s)
  of EV_STATUS_REMOVIDO:
    aoResultadoRemoverStatus(s)
  of EV_STATUS_VISTOS_LISTA:
    aoResultadoVistosStatus(s)
  of EV_STATUS_RESPOSTA:
    aoResultadoResponderStatus(s)
  of EV_STATUS_REACAO:
    aoResultadoReacaoStatus(s)
  of EV_MIDIA_ABERTA:
    onMediaReady(s)
  of EV_ERRO: handleError(s)
  of EV_PRONTO: handleReady()
  of EV_QR: showQrCode(s)
  of EV_CODIGO: showPairingCode(s)
  of EV_CONECTADO: handleConnected(s)
  of EV_DESCONECTADO:
    clearChatState()
    if finishRemoval(s): return
    backToLogin(s)
    if escondido: restoreFromTray()        # sessão perdida em segundo plano: traz a janela para entrar de novo
  of EV_CHATS: handleChats(s)
  of EV_CHATS_CACHE: handleCachedChats(s)
  of EV_BUSCA: onSearchResult(s)
  of EV_LIGACOES: onCallLogChanged()
  of EV_LINK_CHAMADA: aoLinkChamada(s)
  of EV_LINK_WHATSAPP: aoLinkWhatsApp(s)
  of EV_GRUPO_ENTRAR_LINK: onGroupJoinedByLink(s)
  of EV_PROGRESSO:
    if currentScreen notin {tLogin, tQr, tNumero} and isWindowActive(): falar(s, false)
  of EV_DOWNLOAD_STAGE: onDownloadStage(s)
  of EV_MSGS: fillMessages(s)
  of EV_REACAO_MSG: onMessageReaction(s)
  of EV_BLOQUEADOS: definirBloqueados(s)
  of EV_LID_FONES: onLidPhones(s)
  of EV_FIXADAS: onPinned(s)
  of EV_CANAIS: onChannels(s)
  of EV_CANAL_ATUALIZACOES: onChannelPosts(s)
  of EV_CANAL_ACAO: onChannelAction(s)
  of EV_ENQUETE: onPoll(s)
  of EV_ENQUETE_VOTO: onPollVote(s)
  of EV_SAIDA: onOutgoing(s)
  of EV_MIDIA_PROG: onMediaProgress(s)
  of EV_FAVORITAS: onStarred(s)
  of EV_PRESENCA: refreshContactStatus(s)
  of EV_DIGITANDO: onTyping(s)
  of EV_MEUS_IDS: setMyContacts(s)
  of EV_CONTATOS_SALVOS: setSavedContacts(s)
  of EV_CONTATO_RESULTADO: onContactResult(s)
  of EV_PARTICIPANTES_GRUPO: onGroupMembers(s)
  of EV_INFO_CONTATO: aoInfoContato(s)
  of EV_GRUPO_LINK: aoLinkGrupo(hwndMain, s)
  of EV_JOIN_REQUESTS: onJoinRequests(s)
  of EV_FOTO_PERFIL: aoFotoPerfil(hwndMain, s)
  of EV_BUSCA_CONVERSA: onChatSearchResult(s)
  of EV_GRUPO_CRIADO: onGroupCreated(s)
  of EV_FIM_HISTORICO: onHistoryEnd(s)
  of EV_VOZ_RECEBIDA: onVoiceReceived(s)
  of EV_AUDIO_PRONTO: handleAudioReady(s)
  of EV_BOOT_PROGRESSO: handleInitialSyncProgress(s)
  of EV_BANDEJA: updateTrayStatus(s)
  of EV_BOOT_FIM: finishInitialSync(s)
  of EV_NOVA: notifyNewMessage(s, isWindowActive())
  of EV_CODIGO_TRANCADAS: setSecretCode(s)
  of EV_MUSE_AVAILABLE: setMuseAvailable(s == "1")
  of EV_MUSE_PREPARED: onMusePrepared(s == "1")
  of EV_APAGADO, EV_ACAO_OK: falar(s)   # resultado de apagar/reagir/editar/fixar/favoritar/salvar...
  of EV_ENVIADO: tocarSom(sEnviada)   # só chega aqui quando o servidor confirmou o envio (offline não emite)
  else: discard
