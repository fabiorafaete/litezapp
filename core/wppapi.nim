import std/[httpclient, json, os, osproc, strutils, locks, times, tables, base64, uri, algorithm, sets]
import winim/lean
import sessao, msgstatus, dados, banco, midia, lotes, registro, progressoenvio, mencoes, wppapi_grupos
import chamadas except duracaoPorExtenso   # regras das ligações de voz e vídeo
import capturaprocesso   # compartilhar o áudio de um aplicativo na ligação (wpp_compartilhar_audio.inc)
from anexos import mimeParaEnvio, mimePorExt, tamanhoTexto, limiteDe, categoriaDe
export registro


# Partes do módulo, na ordem em que o código precisa delas (ver cada arquivo .inc).
include "wpp_filas.inc"
include "wpp_ligacao_fila.inc"
include "wpp_comandos.inc"
include "wpp_estado.inc"
include "wpp_api.inc"
include "wpp_mensagens.inc"
include "wpp_conversas_estado.inc"
include "wpp_sincronizacao.inc"
include "wpp_servidor.inc"
include "wpp_sessao.inc"
include "wpp_presenca.inc"
include "wpp_webhook.inc"
include "wpp_cmd_presenca.inc"
include "wpp_ticks.inc"
include "wpp_envio.inc"
include "wpp_canais.inc"
include "wpp_historico.inc"
include "wpp_acoes_msg.inc"
include "wpp_saidas.inc"
include "wpp_fixadas.inc"
include "wpp_acoes_conversa.inc"
include "wpp_conversas_cmd.inc"
include "wpp_ligacoes.inc"
include "wpp_compartilhar_audio.inc"
include "wpp_status.inc"
include "wpp_enquetes.inc"
include "wpp_figurinhas.inc"
include "wpp_dados_conversa.inc"

proc cmdSair(e: var Estado) =
  if e.chamada.ativo: finalizarChamadaForcada(e, "A ligação foi encerrada porque a sessão foi desconectada.")
  esquecerMemoriaChat()
  e.saidas.setLen(0)
  fixadasPorChat.clear()
  fixadasOcultas.clear()
  ultimoPayloadFix.clear()
  e.convCarregado = false
  e.convArq.clear()
  e.convSil.clear()
  e.srvArquivadas.clear()
  e.srvSilencio.clear()
  e.convFix.clear()
  e.srvFixadas.clear()
  e.srvGrupo.clear()
  e.contatosBloqueados.clear()
  e.bloqueadosAtualizadoEm = 0
  e.meuUser = ""
  e.meusIds.clear()
  e.meuLidBuscado = false
  e.ultimoEvMeusIds = ""
  esquecerMeuUsuarioWpp()
  meuNomeWpp = ""
  nomesJidsGlobal.clear()
  contatosAgendaGlobal.clear()
  e.lidFone.clear()
  lidFoneGlobal.clear()
  lidFalhou.clear()
  e.contatosAgenda.clear()
  e.agendaAtualizadaEm = 0
  e.grupoParticipantes.clear()
  e.grupoSouAdmin.clear()
  e.grupoPartConsulta.clear()
  enviarEvento(EV_MEUS_IDS, "")
  discard api(e, HttpPost, rotaBase(e) & "/logout-session", "{}", 30000)
  e.modo = mOciosa
  e.chatId = ""
  e.syncAtiva = false
  e.syncPendente = false
  try: limparTudoLocal()
  except Exception: discard
  while canalStatusWebhook.tryRecv().dataAvailable: discard
  while canalStatusAckWebhook.tryRecv().dataAvailable: discard
  resetarSyncStatus()
  enviarEvento(EV_DESCONECTADO, "Sessão encerrada com sucesso.")

proc threadWpp*() {.thread.} =
  marcarWppIniciado()
  defer: marcarWppEncerrado()
  iniciarWebhook()
  let erroBanco = abrirBanco()
  if erroBanco.len == 0:
    try: migrarHistorico()
    except Exception: registrarExcecao("Migração do histórico falhou")
  if erroBanco.len > 0:
    escreverLog("BANCO: " & erroBanco)
    enviarEvento(EV_ERRO, erroBanco)
    return
  var e = Estado(cfg: carregarConfig(), modo: mOciosa, naoLidas: initTable[string, int](), primeiraLista: true)
  atualizarCfgStatus(e.cfg)
  while true:
    try:
      var k = 0
      var s = ""
      if proximoComando(k, s):
        case k
        of CMD_ENCERRAR:
          pararCompartilhamento(true)
          if s == "1":
            if e.modo in {mConectado, mReconectando, mLogin}: fecharSessao(e, 3000)
            pararServidor(e)
            matarChromeOrfao(acharPastaServidor(e))
          else: soltarServidor(e)
          liberarDesktopOculto()
          fecharBanco()
          acquire(lockFilas)
          try: limparFila(filaEv); limparFila(filaCmd)
          finally: release(lockFilas)
          return
        of CMD_INICIAR: cmdIniciar(e)
        of CMD_QR: cmdQr(e, s == "1")
        of CMD_FONE: cmdFone(e, s)
        of CMD_INSTALAR_NODE: cmdInstalarNode(e)
        of CMD_CANCELAR:
          if e.modo == mLogin: fecharSessao(e)
          e.modo = mOciosa
          enviarEvento(EV_PRONTO)
        of CMD_ABRIR: cmdAbrir(e, s)
        of CMD_FECHAR_CHAT:
          e.chatId = ""
          esquecerMemoriaChat()
        of CMD_ENVIAR, CMD_ANEXO, CMD_ENVIAR_AUDIO, CMD_RESPONDER: enfileirarSaida(e, k, s)
        of CMD_BAIXAR_AUDIO: cmdBaixarAudio(e, s, false)
        of CMD_PREFETCH_AUDIO: cmdBaixarAudio(e, s, true)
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
        of CMD_DENUNCIAR: cmdDenunciar(e, s)
        of CMD_SALVAR_MIDIA: cmdSalvarMidia(e, s)
        of CMD_ARQUIVAR: cmdArquivar(e, s)
        of CMD_SILENCIAR: cmdSilenciar(e, s)
        of CMD_LIMPAR_CONVERSA: cmdLimparConversa(e, s)
        of CMD_FIXAR_CONVERSA: cmdFixarConversa(e, s)
        of CMD_SAIR_GRUPO: cmdSairGrupo(e, s)
        of CMD_ADD_MEMBROS: cmdAdicionarMembros(e, s)
        of CMD_COMUNIDADE: cmdComunidade(e, s)
        of CMD_ENTRAR_SUBGRUPO: cmdEntrarSubgrupo(e, s)
        of CMD_PARTICIPANTES_GRUPO: cmdParticipantesGrupo(e, s)
        of CMD_LISTAR_CONTATOS: cmdListarContatosParaGrupo(e, s)
        of CMD_BLOQUEAR_CONTATO: cmdBloquearContato(e, s)
        of CMD_CRIAR_GRUPO: cmdCriarGrupo(e, s)
        of CMD_LISTAR_STATUS: cmdListarStatus(e)
        of CMD_MARCAR_STATUS_VISTO: cmdMarcarStatusVisto(e, s)
        of CMD_LIGAR: cmdLigar(e, s)
        of CMD_CHAMADA_ENTRADA: cmdChamadaEntrada(e, s)
        of CMD_CHAMADA_ATENDER: cmdChamadaAtender(e)
        of CMD_CHAMADA_ENCERRAR: cmdChamadaEncerrar(e, s == "1")
        of CMD_CHAMADA_MUDO: cmdChamadaMudo(e, s == "1")
        of CMD_CHAMADA_RECUSAR_OUTRA: cmdChamadaRecusarOutra(e, s)
        of CMD_CHAMADA_COMPARTILHAR: cmdChamadaCompartilhar(e, s)
        of CMD_ENQUETE_INFO: cmdEnqueteInfo(e, s)
        of CMD_ENQUETE_VOTAR: cmdEnqueteVotar(e, s)
        of CMD_ENQUETE_CRIAR: cmdEnqueteCriar(e, s)
        of CMD_ENVIAR_CONTATO: cmdEnviarContato(e, s)
        of CMD_ENVIAR_LOCAL: cmdEnviarLocal(e, s)
        of CMD_FIGURINHA_SOM: cmdFigurinhaSom(e, s)
        of CMD_FIGURINHA_FAVORITAR: cmdFigurinhaFavoritar(e, s)
        of CMD_FIGURINHAS_LISTAR: cmdFigurinhasListar(e)
        of CMD_FIGURINHA_ENVIAR: cmdFigurinhaEnviar(e, s)
        of CMD_CANAL_INFO: cmdCanalInfo(e, s)
        of CMD_CANAL_REACOES: cmdCanalReacoes(e, s)
        of CMD_CANAL_SEGUIR: cmdCanalSeguir(e, s)
        of CMD_CANAL_PROCURAR: cmdCanalProcurar(e, s)
        of CMD_CONVERSA_DADOS: cmdConversaDados(e, s)
        of CMD_PARTICIPANTE_ACAO: cmdParticipanteAcao(e, s)
        of CMD_SAIR: cmdSair(e)
        of CMD_ATUALIZAR:
          if e.modo == mConectado:
            e.ultimoChats = 0
            atualizarChats(e)
        of CMD_RETOMAR: e.retomou = true
        of CMD_INICIAR_ATUALIZACAO:
          e.modo = mAtualizando
          discard garantirServidorParado(e)
          enviarEvento(EV_ATUALIZACAO_PRONTA)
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

      let t0 = epochTime()
      sleep(20)
      if epochTime() - t0 > 20.0:
        e.retomou = true
    except Exception:
      registrarExcecao("Erro no laço do WPPConnect")
      sleep(500)
    let t1 = epochTime()
    sleep(40)
    if epochTime() - t1 > 20.0:
      e.retomou = true
