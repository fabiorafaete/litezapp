## Messages scheduled in the WhatsApp server (litezapp_agendar.go). These run in the WhatsApp thread.

import std/strutils
import i18n, neonize_dll

proc neonizeAgendaNoServidor*(): bool = dllHandle != nil and fnAgendarMensagem != nil

proc neonizeAgendarMensagem*(chat, texto: string, quando: int64): tuple[msgId, rkid, erro: string] =
  ## O servidor do WhatsApp guarda a mensagem trancada e libera na hora (de 10 min a 14 dias à frente).
  if not neonizeAgendaNoServidor(): return ("", "", "LzAgendarMensagem" & SEM_FUNCAO)
  let r = lerCStrEFree(fnAgendarMensagem(cstring(GO_UUID), cstring(chat), cstring(texto), clonglong(quando)))
  let f = r.split('\x1f')
  if f.len == 3 and f[0] == "OK": return (f[1], f[2], "")
  ("", "", (if r.startsWith("ERR:"): r[4 .. ^1].strip() else: r))

proc neonizeAbrirAgendada*(eventoB64, chave: string, quando: int64): tuple[eventoB64, erro: string] =
  ## Mensagem agendada recebida + a chave dela -> o mesmo evento com a mensagem aberta, na hora marcada. Sem rede.
  if dllHandle == nil or fnAbrirAgendada == nil: return ("", "LzAbrirAgendada" & SEM_FUNCAO)
  let r = lerCStrEFree(fnAbrirAgendada(cstring(eventoB64), cstring(chave), clonglong(quando)))
  if r.startsWith("OK\x1f"): return (r[3 .. ^1], "")
  ("", (if r.startsWith("ERR:"): r[4 .. ^1].strip() else: r))

proc neonizeDesagendarMensagem*(chat, msgId, rkid: string): string =
  ## Cancela no servidor. Devolve "" se deu certo, senão o erro.
  if dllHandle == nil or fnDesagendarMensagem == nil: return "LzDesagendarMensagem" & SEM_FUNCAO
  let r = lerCStrEFree(fnDesagendarMensagem(cstring(GO_UUID), cstring(chat), cstring(msgId), cstring(rkid)))
  if r.startsWith("ERR:"): r[4 .. ^1].strip() else: r
