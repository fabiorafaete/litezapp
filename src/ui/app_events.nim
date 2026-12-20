## Sends each event of the WhatsApp thread to the module that handles it.

import winim/lean
import accessibility, winutil, wppapi, chat_menu_actions, background, sounds, group_actions, message_events,
  status_actions, status_sync, locked_chats, channel_posts, channels_tab, chat_access, chat_header,
  chat_list_view, chat_reset, chat_search, chat_tabs, group_creation, media_playback, message_actions,
  message_history, outgoing_messages, pinned_messages, voice_transcripts, whatsapp_links_screen
import connection_events, login_screen, main_window_state, sync_progress, window_return
from create_call_link import aoLinkChamada
from whatsapp_link_dialog import aoLinkWhatsApp

proc tratarEvento*(k: int, s: string) =
  case k
  of EV_STATUS:
    setWinText(hwndLblStatus, s)
    falar(s)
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
    aoMidiaPronta(s)
  of EV_ERRO: handleError(s)
  of EV_PRONTO: handleReady()
  of EV_QR: showQrCode(s)
  of EV_CODIGO: showPairingCode(s)
  of EV_CONECTADO: handleConnected(s)
  of EV_DESCONECTADO:
    limparEstadoChat()
    voltarParaLogin(s)
    if escondido: reaparecer()        # sessão perdida em segundo plano: traz a janela para entrar de novo
  of EV_CHATS: handleChats(s)
  of EV_CHATS_CACHE: handleCachedChats(s)
  of EV_BUSCA: aoResultadoBusca(s)
  of EV_LIGACOES: aoMudarRegistroLigacoes()
  of EV_LINK_CHAMADA: aoLinkChamada(s)
  of EV_LINK_WHATSAPP: aoLinkWhatsApp(s)
  of EV_GRUPO_ENTRAR_LINK: aoGrupoEntrarLink(s)
  of EV_PROGRESSO:
    if telaAtual notin {tLogin, tQr, tNumero} and janelaAtiva(): falar(s, false)
  of EV_DOWNLOAD_STAGE: onDownloadStage(s)
  of EV_MSGS: preencherMsgs(s)
  of EV_REACAO_MSG: aoReacaoMsgAtualizada(s)
  of EV_BLOQUEADOS: definirBloqueados(s)
  of EV_LID_FONES: aoFonesDosLids(s)
  of EV_FIXADAS: aoFixadas(s)
  of EV_CANAIS: aoCanais(s)
  of EV_CANAL_ATUALIZACOES: aoCanalAtualizacoes(s)
  of EV_CANAL_ACAO: aoCanalAcao(s)
  of EV_ENQUETE: aoEnquete(s)
  of EV_ENQUETE_VOTO: aoVotoEnquete(s)
  of EV_SAIDA: aoSaida(s)
  of EV_MIDIA_PROG: aoProgressoMidia(s)
  of EV_FAVORITAS: aoFavoritas(s)
  of EV_PRESENCA: atualizarStatusContato(s)
  of EV_DIGITANDO: aoDigitando(s)
  of EV_MEUS_IDS: definirMeusContatos(s)
  of EV_CONTATOS_SALVOS: definirContatosSalvos(s)
  of EV_CONTATO_RESULTADO: aoResultadoContato(s)
  of EV_PARTICIPANTES_GRUPO: aoParticipantesGrupo(s)
  of EV_INFO_CONTATO: aoInfoContato(s)
  of EV_GRUPO_LINK: aoLinkGrupo(hwndMain, s)
  of EV_FOTO_PERFIL: aoFotoPerfil(hwndMain, s)
  of EV_BUSCA_CONVERSA: aoBuscaConversa(s)
  of EV_GRUPO_CRIADO: aoGrupoCriado(s)
  of EV_FIM_HISTORICO: aoFimHistorico(s)
  of EV_VOZ_RECEBIDA: aoVozRecebida(s)
  of EV_AUDIO_PRONTO: handleAudioReady(s)
  of EV_BOOT_PROGRESSO: handleInitialSyncProgress(s)
  of EV_BANDEJA: updateTrayStatus(s)
  of EV_BOOT_FIM: finishInitialSync(s)
  of EV_NOVA: notifyNewMessage(s, janelaAtiva())
  of EV_CODIGO_TRANCADAS: setSecretCode(s)
  of EV_APAGADO, EV_ACAO_OK: falar(s)   # resultado de apagar/reagir/editar/fixar/favoritar/salvar...
  of EV_ENVIADO: tocarSom(sEnviada)   # só chega aqui quando o servidor confirmou o envio (offline não emite)
  else: discard
