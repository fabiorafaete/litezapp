import std/[base64, json, os, strutils, locks, times, tables, algorithm, sets, atomics, options, sequtils]
import winim/lean
import session_files, link_previews, message_status, app_data, database, message_changes, media_storage, app_log, media_transfers, message_search, media_queue, outgoing_rules, mentions, contact_book_data, contact_rules
from config import baixarMidiasAuto, downloadPolicy
from i18n import t
import neonize_ffi, protobuf_mini, sha256_mini, ../utils/qrcodegen
from i18n import nil                        # i18n.t: textos dos avisos das mensagens agendadas
import std/math, ../utils/[audio_convert, audio_duration, media_look, opus_decoder]
import calls                            # regras das ligações de voz e vídeo (e duração por extenso)
import call_log                     # registro das ligações (aba Ligações)
import meta_ai_rules                         # conversa com a Meta IA (resposta pelo robô, em pedaços)
import status_rules                         # regras dos Status (privacidade, fontes, cores, quem viu)
from link_rules import extrairLinks
import whatsapp_links, invites, chat_batches, chat_removals, phone_pairing
from chat_vault import deleteVault
from player_rules import InfoVideo, analisarVideo, limparTitulo
import attachment_rules, message_kinds, separators
import mute_rules, chat_choices
import connection_rules                     # why WhatsApp closed the connection
from crash_report import marcarTarefa
from pb_wire import campoBytes, readNumber
export app_log, separators


# Partes do módulo, na ordem em que o código precisa delas (ver cada arquivo .inc).
include "wpp_queues.inc"
include "wpp_call_queue.inc"
include "wpp_commands.inc"
include "wpp_state.inc"
include "wpp_transfers.inc"
include "wpp_api.inc"
include "wpp_chat_cache.inc"
include "wpp_message_merge.inc"
include "wpp_identity.inc"
include "wpp_message_text.inc"
include "wpp_contact_names.inc"
include "wpp_message_convert.inc"
include "wpp_chat_list.inc"
include "wpp_chat_restore.inc"
include "wpp_message_payload.inc"
include "wpp_local_queries.inc"
include "wpp_message_store.inc"
include "wpp_chat_state.inc"
include "wpp_sync.inc"
include "wpp_server.inc"
include "wpp_chat_changes.inc"
include "wpp_history_sync.inc"
include "wpp_incoming.inc"
include "wpp_receipts.inc"
include "wpp_events.inc"
include "wpp_session.inc"
include "wpp_presence.inc"
include "wpp_ticks.inc"
include "wpp_send.inc"
include "wpp_download.inc"
include "wpp_polls.inc"
include "wpp_history.inc"
include "wpp_message_commands.inc"
include "wpp_outgoing.inc"
include "wpp_scheduled.inc"
include "wpp_pinned.inc"
include "wpp_media_actions.inc"
include "wpp_address_book.inc"
include "wpp_group_data.inc"
include "wpp_open_chat.inc"
include "wpp_chat_commands.inc"
include "wpp_groups.inc"
include "wpp_profile_info.inc"
include "wpp_communities.inc"
include "wpp_channels.inc"
include "wpp_calls.inc"
include "wpp_invites.inc"
include "wpp_status_receive.inc"
include "wpp_status.inc"

proc forgetAccount(e: var Estado) =
  ## Everything in memory that belongs to the account that was connected.
  esquecerMemoriaChat()
  e.saidas.setLen(0)
  forgetTransfers()
  midiaFila.setLen(0)
  stopSearch()   # its connection would not let the database be deleted
  fixadasPorChat.clear()
  fixadasOcultas.clear()
  ultimoPayloadFix.clear()
  histUltimaAncora.clear()
  histSemCrescer.clear()
  histAutoPedido.clear()
  e.collectionsReloaded.clear()
  e.convCarregado = false
  e.convArq.clear()
  e.convSil.clear()
  e.srvArquivadas.clear()
  e.srvSilencio.clear()
  forgetLockedChats(e)
  e.convFix.clear()
  e.srvFixadas.clear()
  e.srvGrupo.clear()
  e.srvCom.clear()
  e.comOculta.clear()
  e.comNomePai.clear()
  e.comAnuncio.clear()
  e.meuUser = ""
  e.meusIds.clear()
  e.meuLidBuscado = false
  e.ultimoEvMeusIds = ""
  esquecerMeuUsuarioWpp()
  esquecerNomesDaConta()
  e.lidFone.clear()
  e.contatosAgenda.clear()
  e.chatsHist.clear()
  e.chatsSync.setLen(0)
  e.listaSalva = ""
  e.histPushnames.clear()
  e.histContatos.clear()
  e.ultimasHist.clear()
  e.gruposMeta.clear()
  myMembership.clear()
  groupsToReload.setLen(0)
  changedGroups.setLen(0)
  e.gruposAtualizadosEm = 0
  e.chatsDirty = false
  try: metaGravar("chats_tempos", "")
  except Exception: discard
  e.agendaAtualizadaEm = 0
  e.agendaRecarregarEm = 0.0
  e.perfisTelaEm = 0.0
  e.perfisNovos.clear()
  e.grupoParticipantes.clear()
  e.grupoSouAdmin.clear()
  e.grupoPartConsulta.clear()
  e.histInicialRecebido = false
  e.histEsperaDesde = 0.0
  e.histReconexoes = 0
  enviarEvento(EV_MEUS_IDS, "")

proc signedOutOnlyHere*(): string =
  ## Without a connection, WhatsApp does not know that this device left.
  t("Sessão encerrada neste computador, mas o WhatsApp não foi avisado. No celular, abra Dispositivos conectados e remova o LiteZapp.",
    "Logged out on this computer, but WhatsApp was not told. On the phone, open Linked devices and remove LiteZapp.",
    "Sesión cerrada en este equipo, pero no se avisó a WhatsApp. En el teléfono, abre Dispositivos vinculados y quita LiteZapp.")

proc cmdSair(e: var Estado) =
  finalizarChamadaForcada(e, t("A ligação foi encerrada porque a sessão foi desconectada.", "The call ended because the session was disconnected.", "La llamada finalizó porque la sesión se desconectó."))
  forgetAccount(e)
  let problem = neonizeLogout()
  if problem.len > 0: escreverLog("LOGOUT: " & problem)
  neonizeParar()
  e.neonizeOnline = false
  clearPaired()
  e.modo = mOciosa
  e.chatId = ""
  e.syncAtiva = false
  e.syncPendente = false
  try:
    if limparTudoLocal(): discard deleteVault()      # the PIN of the locked chats goes with them, and never before
  except Exception: registrarExcecao("Could not erase the data of the account")
  resetarSyncStatus()
  enviarEvento(EV_DESCONECTADO, if problem.len > 0: signedOutOnlyHere() else: t("Sessão encerrada com sucesso.", "Logged out successfully.", "Sesión cerrada correctamente."))

proc threadWpp*() {.thread.} =
  marcarWppIniciado()
  defer: marcarWppEncerrado()
  let erroBanco = abrirBanco()
  if erroBanco.len == 0:
    try: migrarHistorico()
    except Exception: registrarExcecao("Migração do histórico falhou")
  if erroBanco.len > 0:
    escreverLog("BANCO: " & erroBanco)
    enviarEvento(EV_ERRO, erroBanco)
    return
  if databaseSetAside:
    enviarEvento(EV_ERRO, t("As conversas guardadas neste computador não puderam ser abertas. Elas foram separadas e o LiteZapp começou de novo. O que está no celular não mudou.",
                            "The chats saved on this computer could not be opened. They were set aside and LiteZapp started over. What is on the phone did not change.",
                            "No se pudieron abrir los chats guardados en este equipo. Se apartaron y LiteZapp empezó de nuevo. Lo que hay en el teléfono no cambió."))
  removePartialFiles()
  var e = Estado(cfg: carregarConfig(), modo: mOciosa, naoLidas: initTable[string, int](),
                 primeiraLista: true, confirmacaoLeitura: true)
  while true:
    try:
      marcarTarefa("eventos do WhatsApp")
      processarEventosNeonize(e)
      finishTransfers(e)
      var k = 0
      var s = ""
      if proximoComando(k, s):
        marcarTarefa("comando " & nomeComando(k) & " (" & $s.len & " bytes)")
        case k
        of CMD_ENCERRAR:
          forgetTransfers()
          stopSearch()
          # Grava primeiro o que a DLL já recebeu (e confirmou ao WhatsApp); depois para o cliente.
          if e.modo != mLogin: guardarEventosAoEncerrar(e)
          if s == "1":
            if e.modo in {mConectado, mReconectando, mLogin}: fecharSessao(e, 3000)
            pararServidor(e)
          else: soltarServidor(e)
          fecharBanco()
          acquire(lockFilas)
          try: limparFila(filaEv); limparFila(filaCmd)
          finally: release(lockFilas)
          return
        of CMD_INICIAR: cmdIniciar(e)
        of CMD_QR: cmdQr(e, s == "1")
        of CMD_FONE: cmdFone(e, s)
        of CMD_CANCELAR:
          if e.modo == mLogin: fecharSessao(e)
          e.modo = mOciosa
          enviarEvento(EV_PRONTO)
        of CMD_ABRIR: cmdAbrir(e, s)
        of CMD_FECHAR_CHAT:
          e.chatId = ""
          esquecerMemoriaChat()
        of CMD_ENVIAR, CMD_ANEXO, CMD_ENVIAR_AUDIO, CMD_RESPONDER:
          enfileirarSaida(e, k, s)
          # Sai já, nesta volta do laço, sem esperar a próxima drenagem de eventos (até 50 ms ou uma rajada).
          if e.modo == mConectado: tickSaidas(e)
        of CMD_BAIXAR_AUDIO: cmdBaixarAudio(e, s, false)
        of CMD_PREFETCH_AUDIO: cmdBaixarAudio(e, s, true)
        of CMD_MARCAR_REPRODUZIDO:
          let pRec = s.split(SEP_CAMPO, 1)
          if pRec.len == 2 and pRec[0].len > 0 and pRec[1].len > 0:
            enviarReciboLeituraChat(e, normalizarJid(pRec[0]), @[pRec[1]], played = true)
        of CMD_PRESENCA: cmdPresenca(e, s)
        of CMD_BUSCAR: cmdBuscar(e, s)
        of CMD_MAIS_ANTIGAS: cmdMaisAntigas(e)
        of CMD_APAGAR_MENSAGEM: cmdApagarMensagem(e, s)
        of CMD_ENCAMINHAR: cmdEncaminhar(e, s)
        of CMD_REAGIR: cmdReagir(e, s)
        of CMD_EDITAR: cmdEditar(e, s)
        of CMD_FIXAR: cmdFixar(e, s)
        of CMD_FAVORITAR: cmdFavoritar(e, s)
        of CMD_LISTAR_FIXADAS: cmdListarFixadas(e, s)
        of CMD_MARK_READ: cmdMarkRead(e, s)
        of CMD_SALVAR_MIDIA: cmdSalvarMidia(e, s)
        of CMD_ARQUIVAR: cmdArquivar(e, s)
        of CMD_SILENCIAR: cmdSilenciar(e, s)
        of CMD_LIMPAR_CONVERSA: cmdLimparConversa(e, s)
        of CMD_LIMPAR_TODAS: cmdLimparTodas(e, s)
        of CMD_FIXAR_CONVERSA: cmdFixarConversa(e, s)
        of CMD_SAIR_GRUPO: cmdSairGrupo(e, s)
        of CMD_ADD_MEMBROS: cmdAdicionarMembros(e, s)
        of CMD_COMUNIDADE: cmdComunidade(e, s)
        of CMD_LISTAR_CANAIS: cmdListarCanais(e)
        of CMD_CANAL_ATUALIZACOES: cmdCanalAtualizacoes(e, s)
        of CMD_CANAL_ACAO: cmdCanalAcao(e, s)
        of CMD_SEGUIR_CANAL_LINK: cmdSeguirCanalLink(e, s)
        of CMD_ENQUETE_INFO: cmdEnqueteInfo(e, s)
        of CMD_ENQUETE_VOTAR: cmdEnqueteVotar(e, s)
        of CMD_ENQUETE_CRIAR: cmdEnqueteCriar(e, s)
        of CMD_CONTATOS_ENVIAR: cmdContatosEnviar(e, s)
        of CMD_TITULO_VIDEO:
          let pTit = s.split(SEP_CAMPO, 1)
          if pTit.len == 2: guardarTituloVideo(pTit[0], pTit[1])
        of CMD_AGENDAR: cmdAgendar(e, s)
        of CMD_DESAGENDAR: cmdDesagendar(e, s)
        of CMD_ENTRAR_SUBGRUPO: cmdEntrarSubgrupo(e, s)
        of CMD_PARTICIPANTES_GRUPO: cmdParticipantesGrupo(e, s)
        of CMD_LISTAR_STATUS: cmdListarStatus(e)
        of CMD_MARCAR_STATUS_VISTO: cmdMarcarStatusVisto(e, s)
        of CMD_PUBLICAR_STATUS: cmdPublicarStatus(e, s)
        of CMD_FORWARD_TO_STATUS: cmdForwardToStatus(e, s)
        of CMD_REMOVER_STATUS: cmdRemoverStatus(e, s)
        of CMD_VISTOS_STATUS: cmdVerVistosStatus(e, s)
        of CMD_RESPONDER_STATUS: cmdResponderStatus(e, s)
        of CMD_REAGIR_STATUS: cmdReagirStatus(e, s)
        of CMD_LISTAR_CONTATOS: atualizarAgendaContatos(e)   # agenda de até 5 min vale; mudanças no celular chegam por ContactSyncEv
        of CMD_SALVAR_CONTATO: cmdSalvarContato(e, s)
        of CMD_REMOVER_CONTATO: cmdRemoverContato(e, s)
        of CMD_BLOQUEAR: cmdBloquear(e, s)
        of CMD_APAGAR_CONVERSA: cmdApagarConversa(e, s)
        of CMD_GRUPO_NOME: cmdGrupoNome(e, s)
        of CMD_GRUPO_DESCRICAO: cmdGrupoDescricao(e, s)
        of CMD_GRUPO_MEMBRO: cmdGrupoMembro(e, s)
        of CMD_GRUPO_CONFIG: cmdGrupoConfig(e, s)
        of CMD_TEMPORARIAS: cmdTemporarias(e, s)
        of CMD_GRUPO_LINK: cmdGrupoLink(e, s)
        of CMD_JOIN_REQUESTS: cmdJoinRequests(e, s)
        of CMD_ANSWER_JOIN_REQUESTS: cmdAnswerJoinRequests(e, s)
        of CMD_SAVE_DRAFTS: metaGravar("drafts", s)
        of CMD_PREPARE_MUSE:
          let errMuse = if e.modo == mConectado: neonizePrepareMuse() else: "offline"
          enviarEvento(EV_MUSE_PREPARED, if errMuse.len == 0: "1" else: "0")
        of CMD_INFO_CONTATO: cmdInfoContato(e, s)
        of CMD_FOTO_PERFIL: cmdFotoPerfil(e, s)
        of CMD_BUSCAR_NA_CONVERSA: cmdBuscarNaConversa(e, s)
        of CMD_EXPORTAR_CONVERSA: cmdExportarConversa(e, s)
        of CMD_CRIAR_GRUPO: cmdCriarGrupo(e, s)
        of CMD_CRIAR_COMUNIDADE: cmdCriarComunidade(e, s)
        of CMD_VINCULAR_GRUPOS: cmdVincularGrupos(e, s)
        of CMD_SAIR_COMUNIDADE: cmdSairComunidade(e, s)
        of CMD_LIGAR: cmdLigar(e, s)
        of CMD_CHAMADA_ATENDER: cmdChamadaAtender(e, s)
        of CMD_CHAMADA_ENCERRAR: cmdChamadaEncerrar(e, s)
        of CMD_CHAMADA_MUDO: cmdChamadaMudo(e, s)
        of CMD_CHAMADA_CAMERA: cmdChamadaCamera(e, s)
        of CMD_CHAMADA_RECUSAR_OUTRA: cmdChamadaRecusarOutra(e, s)
        of CMD_CHAMADA_ADICIONAR: cmdChamadaAdicionar(e, s)
        of CMD_CHAMADA_ENTRAR: cmdChamadaEntrar(e, s)
        of CMD_LIGACOES_GRAVAR: cmdLigacoesGravar(e, s)
        of CMD_LINK_CHAMADA_CRIAR: cmdLinkChamadaCriar(e, s)
        of CMD_LINK_CHAMADA_ENTRAR: cmdLinkChamadaEntrar(e, s)
        of CMD_CHAMADA_APROVAR: cmdChamadaAprovar(e, s)
        of CMD_CHAMADA_MAO: cmdChamadaMao(e, s)
        of CMD_LIGACAO_REMOVER: cmdLigacaoRemover(e, s)
        of CMD_PERFIL_LIGACAO: cmdPerfilLigacao(s)
        of CMD_TRANCAR_CONVERSA: cmdTrancarConversa(e, s)
        of CMD_CHAMADA_MODERAR: cmdChamadaModerar(s)
        of CMD_LINK_WHATSAPP: cmdLinkWhatsApp(e, s)
        of CMD_GRUPO_ENTRAR_LINK: cmdGrupoEntrarLink(e, s)
        of CMD_MINHA_PRESENCA: cmdMinhaPresenca(e, s)
        of CMD_SAIR: cmdSair(e)
        of CMD_ATUALIZAR:
          if e.modo == mConectado:
            e.ultimoChats = 0
            atualizarChats(e)
        of CMD_RETOMAR: e.retomou = true
        else: discard
        continue
      if e.retomou and e.modo != mConectado:
        if e.modo == mReconectando:
          e.reconProx = 0
          e.reconForcar = true
        e.retomou = false
      tickChamada(e)
      case e.modo
      of mLogin: tickLogin(e)
      of mConectado: tickConectado(e)
      of mReconectando: tickReconectando(e)
      of mOciosa, mAtualizando: discard
      tickPresenca(e)   # conversa aberta: reassina a presença e expira o "online" velho
      tickStatus(e)   # Status: lista do banco, recibos/remoções pendentes e histórico de status@broadcast
      atualizarEstadoBandeja(e)

      # Com eventos ou comandos esperando, não dorme; ocioso, aguarda eventoCmd (acorda < 0,1 ms em enviarComando).
      let t0 = epochTime()
      if not (neonizeTemEventos() or haComandoPendente()):
        aguardarComandoWpp(20)
      if epochTime() - t0 > 20.0:
        e.retomou = true
    except Exception:
      registrarExcecao("Erro no laço do Neonize")
      sleep(500)
