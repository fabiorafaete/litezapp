## Status de mensagens (enviada / entregue / lida / vista / reproduzida) e duração de áudio.
## Módulo puro (sem Windows): só formata texto. Usado por wppapi.nim e chatview.nim.

import std/strutils
import i18n

const
  ACK_DESCONHECIDO* = -99   ## o servidor não informou (ex.: cache antigo)
  ACK_PENDENTE*     = -2    ## ainda não saiu do computador (sem conexão): só existe na tela
  ACK_FALHA*        = -1
  ACK_RELOGIO*      = 0     ## ainda enviando
  ACK_ENVIADA*      = 1
  ACK_ENTREGUE*     = 2
  ACK_LIDA*         = 3     ## lida (visualizada)
  ACK_REPRODUZIDA*  = 4     ## reproduzida (ouvida no caso de áudio/voz)

  SEP_RODAPE* = ""

proc normalizarAck*(a: int): int =
  if a == ACK_DESCONHECIDO: ACK_DESCONHECIDO
  elif a < 0: ACK_FALHA
  elif a > ACK_REPRODUZIDA: ACK_REPRODUZIDA
  else: a

proc unidade(n: int, singular, plural: string): string =
  $n & " " & (if n == 1: singular else: plural)

proc duracaoFalada*(seg: int): string =
  ## "45 segundos", "1 minuto e 5 segundos" (sem horas: 90 minutos continua "90 minutos"). 0 vira "0 segundos".
  let s = max(0, seg)
  let m = s div 60
  let r = s mod 60
  let segundos = unidade(r, t("segundo", "second", "segundo"), t("segundos", "seconds", "segundos"))
  let minutos = unidade(m, t("minuto", "minute", "minuto"), t("minutos", "minutes", "minutos"))
  if m == 0: segundos
  elif r == 0: minutos
  else: minutos & t(" e ", " and ", " y ") & segundos

proc duracaoCurta*(seg: int): string =
  ## "m:ss", como o relógio do áudio ("0:04", "1:32"). Para a prévia da lista de conversas.
  if seg <= 0: return ""
  $(seg div 60) & ":" & align($(seg mod 60), 2, '0')

proc textoDuracao*(seg: int): string =
  if seg <= 0: return ""
  duracaoFalada(seg)

proc textoStatus*(ehAudio: bool, ack: int, hora: string, grupo: bool = false): string =
  ## Em grupo não existe "lida"/"reproduzida" (são várias pessoas): só "enviada" (ninguém recebeu
  ## ainda) ou "entregue" (pelo menos um recebeu), como no WhatsApp.
  var rot: string
  var a = ack
  if grupo and a > ACK_ENTREGUE: a = ACK_ENTREGUE
  case a
  of ACK_FALHA: return t("falha no envio", "failed to send", "error de envío")
  of ACK_PENDENTE: return t("enviando pendente", "sending pending", "envío pendiente")
  of ACK_RELOGIO: return t("enviando", "sending", "enviando")
  of ACK_ENTREGUE: rot = t("entregue", "delivered", "entregado")
  of ACK_LIDA: rot = t("lida", "read", "leído")
  of ACK_REPRODUZIDA: rot = t("reproduzida", "played", "reproducido")
  else: 
    rot = if ehAudio: t("enviada", "sent", "enviado") else: t("enviado", "sent", "enviado")

  if hora.len > 0: 
    rot & t(" às ", " at ", " a las ") & hora 
  else: 
    rot