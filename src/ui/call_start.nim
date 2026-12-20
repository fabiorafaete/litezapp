## Starting a call, joining one that is going on and joining by link. The window opens at once; the request
## goes to the server in the background and a refusal closes the window saying why.

import winim/lean
import std/[strutils, times]
import acessibilidade, call_camera, call_records, call_screen, call_session, call_shortcuts, call_state, chamadas,
  i18n, somdopc, sons, videochamada, wppapi
from neonize_ffi import neonizeEntrarEmChamadaDisponivel, neonizeLinkChamadaDisponivel
from mencoes import pareceTelefone

var
  requestVideo = false

proc solicitarLigacao*(chatId, nome: string, videoPedido: bool) =
  ## Botão/atalho de ligar na conversa aberta. A janela abre NA HORA em "Chamando..." e o pedido segue ao servidor
  ## em segundo plano; a confirmação (ou o motivo de uma recusa) volta como evento.
  ## Chamada de vídeo sem câmera (ou sem suporte a vídeo na DLL) vira chamada de voz, avisando antes.
  ## `chatId` "a,b,c": ligação em grupo feita só com contatos (aba Ligações); `nome` traz os nomes deles.
  if not windowCreated:
    falar(t("Não foi possível abrir a janela da ligação.", "Could not open the call window.", "No se pudo abrir la ventana de la llamada."))
    return
  let perm = validarInicio(ContextoInicio(alvo: chatId,
                                          proprio: ehProprio != nil and ehProprio(chatId),
                                          conectado: true, reconectando: false, emChamada: false))
  if not perm.permitido:
    falar(perm.motivo)
    return
  if chamadaAtiva() or not reservarLigacaoSaida():
    falar(t("Você já está em uma ligação.", "You are already in a call.", "Ya estás en una llamada."))
    return
  var aviso = if videoPedido: noVideoReason(mvLigar) else: ""
  let video = videoPedido and aviso.len == 0
  if aviso.len > 0: aviso.add " "
  generation = geracaoChamada()
  let grupo = classificarAlvo(chatId) == alvoGrupo
  let soContatos = ',' in chatId
  if soContatos:
    for p in chatId.split(','): rememberPerson(p)
  let nomeRes = if soContatos: nome else: nameOf(chatId)
  let nomeInicial = if nomeRes.len > 0 and not pareceTelefone(nomeRes) and nomeRes != unknownContact(): nomeRes
                    elif nome.len > 0: nome
                    else: nomeRes
  requesting = true
  requestTarget = chatId
  requestName = nomeInicial
  requestVideo = video
  requestedAt = epochTime()
  call = Chamada(ativa: true, direcao: dirSaida, video: video, grupo: grupo, peer: (if grupo: "" else: canonicoLigacao(chatId)),
                 grupoId: (if grupo and not soContatos: chatId else: ""), nome: nomeInicial,
                 fase: faseChamando, inicio: epochTime())
  answering = false
  ending = false
  wantsCamera = video
  somChamadaIniciar(scChamando)            # tom de chamada no instante do pedido, antes da rede responder
  ringingSince = epochTime()
  startTimer()
  syncShortcuts()
  updateScreen()
  showCallWindow(comFoco = true)
  # Com o foco na janela, o leitor de tela já lê o título ("Ligando para..."): só o aviso de câmera é falado.
  if GetForegroundWindow() == callWindow:
    if aviso.len > 0: falar(aviso.strip(), false)
  else:
    falar(aviso & tituloLigacao(nomeExibido(call), dirSaida, video, grupo) & ".")
  enviarComando(CMD_LIGAR, chatId & SEP_CH & (if video: "1" else: "0") & SEP_CH & $generation)

proc entrarEmChamadaAtiva*(id, nomes: string) =
  ## "Entrar na chamada": abre a janela em "Entrando na ligação com ..." e pede à DLL para entrar de novo,
  ## com o mesmo id; quem está nela aparece na lista da janela quando o servidor mandar o roster.
  var a: ChamadaAtiva
  if not acharChamadaAtiva(id, a):
    falar(TEXTO_LIGACAO_TERMINOU)
    return
  if not windowCreated:
    falar(t("Não foi possível abrir a janela da ligação.", "Couldn't open the call window.", "No se pudo abrir la ventana de la llamada."))
    return
  if not neonizeEntrarEmChamadaDisponivel():
    falar(t("Esta versão da DLL não permite entrar de novo na ligação.", "This version of the DLL doesn't allow rejoining the call.", "Esta versión de la DLL no permite volver a entrar en la llamada."))
    return
  if chamadaAtiva() or not reservarLigacaoSaida():
    falar(t("Você já está em uma ligação.", "You're already in a call.", "Ya estás en una llamada."))
    return
  generation = geracaoChamada()
  requesting = true
  requestTarget = ""
  requestName = ""
  requestVideo = false
  requestedAt = epochTime()
  call = Chamada(ativa: true, id: id, direcao: dirSaida, video: false, grupo: true, reentrada: true,
                 nome: (if nomes.len > 0: nomes else: t("ligação em grupo", "group call", "llamada grupal")), fase: faseConectando,
                 inicio: epochTime())
  revelarIdChamada(id)
  answering = false
  ending = false
  wantsCamera = false
  ringingSince = epochTime()
  startTimer()
  syncShortcuts()
  updateScreen()
  showCallWindow(comFoco = true)
  if GetForegroundWindow() != callWindow: falar(t("Entrando na ligação com ", "Joining the call with ", "Entrando en la llamada con ") & nomeExibido(call) & ".")
  enviarComando(CMD_CHAMADA_ENTRAR, id & SEP_CH & $generation)

proc entrarNoLinkChamada*(link: string, video: bool, aprovacao = -1) =
  ## "Entrar na chamada" de um link: o criado aqui (você entra como host) ou o recebido numa mensagem (convidado).
  ## A janela abre na hora em "Entrando na chamada do link"; o id da chamada vem da DLL. `aprovacao`, só para o
  ## host: 1 = quem entrar espera em "Aguardando aprovação", 0 = entra direto, -1 = não mexe.
  if link.len == 0: return
  if not windowCreated:
    falar(t("Não foi possível abrir a janela da ligação.", "Couldn't open the call window.", "No se pudo abrir la ventana de la llamada."))
    return
  if not neonizeLinkChamadaDisponivel():
    falar(t("Esta versão da DLL não faz chamada por link. Atualize a DLL da pasta bin.", "This version of the DLL doesn't support call links. Update the DLL in the bin folder.", "Esta versión de la DLL no admite enlaces de llamada. Actualiza la DLL de la carpeta bin."))
    return
  if chamadaAtiva() or not reservarLigacaoSaida():
    falar(t("Você já está em uma ligação.", "You're already in a call.", "Ya estás en una llamada."))
    return
  var aviso = if video: noVideoReason(mvLigar) else: ""
  let comVideo = video and aviso.len == 0
  generation = geracaoChamada()
  requesting = true
  requestTarget = ""
  requestName = ""
  requestVideo = comVideo
  requestedAt = epochTime()
  call = Chamada(ativa: true, direcao: dirSaida, video: comVideo, grupo: true, porLink: true,
                 nome: t("chamada do link", "call link", "llamada del enlace"), fase: faseConectando, inicio: epochTime())
  answering = false
  ending = false
  wantsCamera = comVideo
  ringingSince = epochTime()
  startTimer()
  syncShortcuts()
  updateScreen()
  showCallWindow(comFoco = true)
  if aviso.len > 0: falar(aviso, false)
  elif GetForegroundWindow() != callWindow: falar(t("Entrando na chamada do link.", "Joining the call link.", "Entrando en la llamada del enlace."))
  enviarComando(CMD_LINK_CHAMADA_ENTRAR, link & SEP_CH & (if comVideo: "1" else: "0") & SEP_CH &
                                         $aprovacao & SEP_CH & $generation)
