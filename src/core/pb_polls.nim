## Polls: the data needed to vote and the votes already decrypted.

import pb_jid, pb_replies, pb_wire

proc codificarMessageInfoMinima*(chat, sender: string, fromMe, grupo: bool, id: string): string =
  ## MessageInfo com todos os campos obrigatórios (proto2) preenchidos: só chat, autor e id importam
  ## para montar o voto de uma enquete (BuildPollVote). Usada quando não se tem o MessageInfo original.
  let vazio = codificarJid(PbJid())
  var src = ""
  addMsgField(src, 1, codificarJid(parsearJidString(chat)))
  addMsgField(src, 2, (if sender.len > 0: codificarJid(parsearJidString(sender)) else: vazio))
  addBool(src, 3, fromMe)
  addBool(src, 4, grupo)
  addMsgField(src, 6, vazio)
  addMsgField(src, 7, vazio)
  addMsgField(src, 8, vazio)
  result = ""
  addMsgField(result, 1, src)
  addStr(result, 2, id)
  addI64(result, 3, 0)
  addStr(result, 4, "")
  addStr(result, 5, "")
  addI64(result, 6, 0)
  addStr(result, 7, "")
  addBool(result, 8, false)
  addStr(result, 9, "")
  addStr(result, 10, "")

proc decodificarVotoAbertoRet*(buf: string): tuple[erro: string, opcoes: seq[string]] =
  ## ReturnFunctionWithError de DecryptPollVote: Error (1) e PollVoteMessage (3) com selectedOptions (1):
  ## o SHA-256 do nome de cada opção escolhida. Nenhuma = a pessoa tirou o voto.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 2:
        let sub = lerSlice(buf, pos)
        var p2 = 0
        var c2, w2: int
        while lerTag(sub, p2, c2, w2):
          if c2 == 1 and w2 == 2: result.opcoes.add lerSlice(sub, p2)
          else: pularCampo(sub, p2, w2)
      else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarVotoMontadoRet*(buf: string): PbBuildMessageRet =
  ## BuildPollVoteReturnFunction: PollVote (1, a mensagem pronta para enviar) e Error (2).
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.msgBytes = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)
