## Calls that did not go through the window: group calls still going on (Calls tab, "Join call"), missed
## ones and the history that comes from the phone.

import winim/lean
import std/[strutils, times]
import call_state, calls, app_log, call_log, pc_sound, call_video, wppapi

const
  RECORDS_DELAY_MS = 400   ## o histórico do celular chega às centenas: junta tudo num comando só

var
  ongoingCalls: seq[ChamadaAtiva]
  aoMudarChamadasAtivas*: proc() {.nimcall.} = nil
    ## Quem mostra a aba Ligações (chatview.nim): redesenha a lista quando uma chamada fica ativa ou acaba.
  phoneRecords: seq[string]   ## chegam às dezenas no histórico: vão num comando só (savePhoneRecords)

proc listaChamadasAtivas*(): seq[ChamadaAtiva] = ongoingCalls

proc acharChamadaAtiva*(id: string, a: var ChamadaAtiva): bool =
  for x in ongoingCalls:
    if x.id == id:
      a = x
      return true

proc recordMissed*(nz: EventoNeonizeCh, pessoas: seq[string] = @[]) =
  ## Ligação que não passou pela janela: se nada melhor for registeredOption para o mesmo id, fica como perdida.
  let minha = souEu(nz.peer, "")
  enviarComando(CMD_LIGACOES_GRAVAR, codificar(RegistroLigacao(
    id: nz.id, peer: (if minha or pessoas.len > 0: "" else: nz.peer), criador: (if minha: "" else: nz.peer),
    pessoas: pessoas, t: int64(epochTime()), feita: minha, video: nz.video, grupo: pessoas.len > 0,
    resultado: rlPerdida)))

proc recordOngoing(nz: EventoNeonizeCh) =
  ## A ligação em grupo em andamento fica no registro com quem está nela, para ligar de novo quando acabar.
  var pessoas: seq[string]
  for p in pessoasDaChamadaAtiva(nz.detalhe):
    let c = canonicoLigacao(if p.pn.len > 0: p.pn else: p.id)
    if c.len > 0 and c notin pessoas and not souEu(p.id, p.pn): pessoas.add c
  if pessoas.len > 0: recordMissed(nz, pessoas)

proc handleOngoingEvent*(nz: EventoNeonizeCh): bool =
  ## "joinable"/"joinable_end": lista da aba Ligações; nunca é evento da janela.
  if nz.nome notin ["joinable", "joinable_end"]: return false
  result = true
  if nz.nome == "joinable": recordOngoing(nz)
  if aplicarEventoChamadaAtiva(ongoingCalls, nz) and aoMudarChamadasAtivas != nil:
    try: aoMudarChamadasAtivas()
    except Exception: registrarExcecao("Erro ao atualizar as chamadas ativas")

proc handlePhoneRecord*(nz: EventoNeonizeCh): bool =
  ## "calllog": ligação do registro do celular; não mexe na janela. "calllog_fora": o que do servidor não deu para usar.
  if nz.nome == "calllog_fora":
    logInfo("LIGACAO: registro do servidor incompleto: " & nz.detalhe)
    return true
  if nz.nome == "calllog_registro":   # ligação feita aqui, no registro de ligações do WhatsApp (só o resultado)
    logInfo("LIGACAO: registro no WhatsApp: " & nz.detalhe)
    return true
  if nz.nome != "calllog": return false
  var r: RegistroLigacao
  if registroDoCelular(nz, r):
    if r.criador.len > 0: r.criador = canonicoLigacao(r.criador)
    for p in r.pessoas.mitems: p = canonicoLigacao(p)
    if phoneRecords.len == 0: discard SetTimer(callWindow, ID_TIMER_RECORDS, RECORDS_DELAY_MS, nil)
    phoneRecords.add codificar(r)
  true

proc savePhoneRecords*() =
  discard KillTimer(callWindow, ID_TIMER_RECORDS)
  if phoneRecords.len == 0: return
  enviarComando(CMD_LIGACOES_GRAVAR, phoneRecords.join($SEP_REG))
  phoneRecords.setLen(0)
