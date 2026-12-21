## Calls: start, answer, hang up, mute, video, participants, raised hand and computer sound.
## The DLL handles the media: microphone and speaker in WASAPI shared mode.

import std/strutils
import i18n, neonize_dll, neonize_events

template SEM_LIGACAO_NA_DLL*: string =
  ## calls.nim recognizes this text by the markers "não faz ligações", "doesn't support calls" and "no hace llamadas".
  t("Esta versão do Neonize não faz ligações. Atualize a DLL da pasta bin.",
    "This version of Neonize doesn't support calls. Update the DLL in the bin folder.",
    "Esta versión de Neonize no hace llamadas. Actualiza la DLL de la carpeta bin.")

proc erroDaDll*(r: string): string =
  ## As funções de ligação devolvem NULL (ok) ou "ERR: motivo".
  if r.startsWith("ERR:"): r[4 .. ^1].strip() else: ""


proc winCoInitEx(reservado: pointer, modelo: uint32): int32
  {.stdcall, dynlib: "ole32", importc: "CoInitializeEx".}

type
  TipoPedidoCall* = enum pcStart, pcAnswer, pcHangup, pcMute, pcLink

  PedidoCall = object
    tipo: TipoPedidoCall
    alvo: cstring
    flag: bool
    aprovacao: cint   ## pcLink: 1 exige aprovação, 0 não, -1 não mexe
    ret: pointer

proc threadPedidoCall(p: ptr PedidoCall) {.thread.} =
  ## O malgo abre microfone e alto-falante (WASAPI) na thread que chama a DLL. Na thread do WhatsApp o COM pode
  ## estar em STA sem laço de mensagens: os dispositivos abrem, mas as threads de áudio do miniaudio não
  ## conseguem usá-los e a ligação fica muda nos dois sentidos. Aqui a chamada roda numa thread em MTA, como o
  ## WASAPI espera. Sem CoUninitialize: o MTA continua vivo enquanto os dispositivos da ligação existirem.
  discard winCoInitEx(nil, 0'u32)   # 0 = COINIT_MULTITHREADED
  case p.tipo
  of pcStart: p.ret = fnCallStart(cstring(GO_UUID), p.alvo, p.flag)
  of pcAnswer: p.ret = fnCallAnswer(cstring(GO_UUID), p.alvo)
  of pcHangup: p.ret = fnCallHangup(cstring(GO_UUID), p.alvo)
  of pcMute: p.ret = fnCallSetMute(cstring(GO_UUID), p.alvo, p.flag)
  of pcLink: p.ret = fnCallLinkJoin(cstring(GO_UUID), p.alvo, p.flag, p.aprovacao)

proc pedirCallEmMta*(tipo: TipoPedidoCall, alvo: string, flag = false, aprovacao = -1): string =
  ## Executa o pedido de ligação numa thread MTA e espera a resposta (quem chama já esperaria a DLL).
  var ped = PedidoCall(tipo: tipo, alvo: cstring(alvo), flag: flag, aprovacao: cint(aprovacao))
  var thr: Thread[ptr PedidoCall]
  createThread(thr, threadPedidoCall, addr ped)
  joinThread(thr)
  lerCStrEFree(ped.ret)

proc neonizeCallStart*(alvo: string, video: bool): tuple[id, erro: string] =
  ## Bloqueia até a oferta sair (até 20 s, na DLL). Devolve o id da ligação.
  if dllHandle == nil or fnCallStart == nil: return ("", SEM_LIGACAO_NA_DLL)
  let r = pedirCallEmMta(pcStart, alvo, video)
  let erro = erroDaDll(r)
  if erro.len > 0 or r.startsWith("ERR:"): return ("", (if erro.len > 0: erro else: t("falha", "failed", "falló")))
  if r.strip().len == 0: return ("", t("a ligação não começou", "the call didn't start", "la llamada no empezó"))
  (r.strip(), "")

proc neonizeCallAnswer*(callId: string): string =
  if dllHandle == nil or fnCallAnswer == nil: return SEM_LIGACAO_NA_DLL
  erroDaDll(pedirCallEmMta(pcAnswer, callId))

proc neonizeCallHangup*(callId: string): string =
  ## Recusa (tocando) ou encerra; fecha microfone e alto-falante na hora.
  if dllHandle == nil or fnCallHangup == nil: return SEM_LIGACAO_NA_DLL
  erroDaDll(pedirCallEmMta(pcHangup, callId))

proc neonizeCallSetMute*(callId: string, mudo: bool): string =
  if dllHandle == nil or fnCallSetMute == nil: return SEM_LIGACAO_NA_DLL
  erroDaDll(pedirCallEmMta(pcMute, callId, mudo))

type
  OpVideo* = enum ovIniciar, ovAceitar, ovParar, ovLigar, ovDesligar

proc neonizeVideoDisponivel*(): bool = fnCallSendVideo != nil and fnCallSetVideoEnabled != nil

proc neonizeCallVideo*(callId: string, op: OpVideo): string =
  ## Sinalização do vídeo (sem dispositivo de som: não precisa da thread MTA).
  if dllHandle == nil or not neonizeVideoDisponivel(): return t("Esta versão do Neonize não faz vídeo.", "This version of Neonize doesn't support video.", "Esta versión de Neonize no admite video.")
  let id = cstring(GO_UUID)
  let r = case op
    of ovIniciar: fnCallStartVideo(id, cstring(callId))
    of ovAceitar: fnCallAcceptVideo(id, cstring(callId))
    of ovParar: fnCallStopVideo(id, cstring(callId))
    of ovLigar: fnCallSetVideoEnabled(id, cstring(callId), 1)
    of ovDesligar: fnCallSetVideoEnabled(id, cstring(callId), 0)
  erroDaDll(lerCStrEFree(r))

proc neonizeCallSendVideo*(callId: cstring, dados: pointer, n: cint): cint {.gcsafe.} =
  ## Um quadro da câmera. Roda na thread da câmera a cada quadro: não aloca. 0 = enviado.
  if fnCallSendVideo == nil: return 1
  fnCallSendVideo(cstring(GO_UUID), callId, dados, n)

proc definirReceptorVideo*(cb: FnVideoCb) =
  ## Quem desenha o vídeo do outro lado. O callback roda numa goroutine: só memória nativa, sem ORC.
  receptorVideo = cb
  if fnSetVideoCallback != nil: fnSetVideoCallback(cb)

proc neonizePedirQuadroChave*(uuid, callId: cstring) {.gcsafe.} =
  ## Pede ao outro lado um quadro-chave (a DLL limita a repetição). Roda dentro do callback de vídeo: não aloca.
  if fnCallPedirQuadroChave != nil: discard fnCallPedirQuadroChave(uuid, callId)

proc neonizeSelecionarVideoDisponivel*(): bool = fnCallMostrarVideoDe != nil

proc neonizeCallMostrarVideoDe*(callId, participante: string): string =
  ## Escolhe qual participante da chamada em grupo terá o vídeo enviado ao palco ("" = automático no 1º IDR).
  if dllHandle == nil or fnCallMostrarVideoDe == nil: return t("Esta versão da DLL não seleciona vídeo por participante.", "This version of the DLL can't pick video by participant.", "Esta versión de la DLL no selecciona el video por participante.")
  erroDaDll(lerCStrEFree(fnCallMostrarVideoDe(cstring(GO_UUID), cstring(callId), cstring(participante))))

proc neonizeAdicionarParticipanteDisponivel*(): bool = fnCallAddParticipant != nil

proc neonizeCallAddParticipant*(callId, alvo: string): string =
  ## Convida `alvo` (número ou JID) para a ligação já atendida; numa 1:1 ela vira chamada em grupo.
  ## Bloqueia até o convite sair (até 20 s, na DLL): rodar na thread do WhatsApp. Sem dispositivo de som.
  if dllHandle == nil or fnCallAddParticipant == nil: return SEM_LIGACAO_NA_DLL
  erroDaDll(lerCStrEFree(fnCallAddParticipant(cstring(GO_UUID), cstring(callId), cstring(alvo))))

proc neonizeEntrarEmChamadaDisponivel*(): bool = fnCallJoin != nil

proc neonizeCallJoin*(callId: string): string =
  ## Entra de novo numa chamada em grupo em andamento (evento "joinable"), com o mesmo id. Bloqueia até o
  ## pedido sair (até 20 s, na DLL): rodar na thread do WhatsApp. "" = entrando; senão, o erro.
  if dllHandle == nil or fnCallJoin == nil: return SEM_LIGACAO_NA_DLL
  erroDaDll(lerCStrEFree(fnCallJoin(cstring(GO_UUID), cstring(callId))))

proc neonizeCallWaitingAdmit*(callId, usuario: string, aprovar: bool): string =
  ## Aprova ou recusa quem está na sala de espera. Rodar na thread do WhatsApp (até 20 s, na DLL).
  if dllHandle == nil or fnCallWaitingAdmit == nil: return SEM_LIGACAO_NA_DLL
  erroDaDll(lerCStrEFree(fnCallWaitingAdmit(cstring(GO_UUID), cstring(callId), cstring(usuario), aprovar)))

proc neonizeMaoLevantadaDisponivel*(): bool = fnCallSetHandRaised != nil

proc neonizeCallModerar*(callId, usuario, acao: string): string =
  ## Administrador da chamada: "mute" pede ao aparelho da pessoa que desligue o microfone; "remove" tira a pessoa
  ## da chamada. A resposta do servidor volta como evento "moderation_ok" / "moderation_failed".
  if dllHandle == nil or fnCallModerate == nil: return SEM_LIGACAO_NA_DLL
  erroDaDll(lerCStrEFree(fnCallModerate(cstring(GO_UUID), cstring(callId), cstring(usuario), cstring(acao))))

proc neonizeCallLogRegister*(callId, peer: string, inicio, duracao: int64, recebida, video: bool,
                              resultado: string): string =
  ## Ligação de duas pessoas feita ou recebida aqui: entra no registro de ligações do WhatsApp (celular e outros
  ## aparelhos), no formato que o celular usa. Só acrescenta. O resultado volta no evento "calllog_registro".
  if dllHandle == nil or fnCallLogRegister == nil: return SEM_LIGACAO_NA_DLL
  erroDaDll(lerCStrEFree(fnCallLogRegister(cstring(GO_UUID), cstring(callId), cstring(peer), inicio, duracao,
                                           recebida, video, cstring(resultado))))

proc neonizeCallSetHandRaised*(callId: string, levantada: bool): string =
  if dllHandle == nil or fnCallSetHandRaised == nil: return SEM_LIGACAO_NA_DLL
  erroDaDll(lerCStrEFree(fnCallSetHandRaised(cstring(GO_UUID), cstring(callId), levantada)))

proc neonizeSomPcDisponivel*(): bool = fnSomPcIniciar != nil and fnSomPcEnviar != nil and fnSomPcParar != nil

proc neonizeSomPcIniciar*(callId: string): int32 =
  ## Liga a mistura na ligação. Devolve a alça (> 0) para o envio, ou 0 se a ligação não tem áudio aberto.
  ## Não abre dispositivo: pode rodar na thread da interface.
  if dllHandle == nil or not neonizeSomPcDisponivel(): return 0
  int32(fnSomPcIniciar(cstring(GO_UUID), cstring(callId)))

proc neonizeSomPcEnvio*(): FnSomPcEnviar = fnSomPcEnviar
  ## Chamado direto pela thread de áudio da captura (C), sem passar pelo Nim.

proc neonizeSomPcParar*(alca: int32) =
  if alca > 0 and fnSomPcParar != nil: fnSomPcParar(cint(alca))
