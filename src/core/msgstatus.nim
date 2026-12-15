## Status de mensagens (enviada / entregue / lida / vista / reproduzida) e duração de áudio.
## Módulo puro (sem Windows): só formata texto. Usado por wppapi.nim e chatview.nim.

import std/strutils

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

proc duracaoCurta*(seg: int): string =
  ## "m:ss", como o relógio do áudio ("0:04", "1:32"). Para a prévia da lista de conversas.
  if seg <= 0: return ""
  $(seg div 60) & ":" & align($(seg mod 60), 2, '0')

proc textoDuracao*(seg: int): string =
  if seg <= 0: return ""
  let m = seg div 60
  let s = seg mod 60
  if m == 0: unidade(s, "segundo", "segundos")
  elif s == 0: unidade(m, "minuto", "minutos")
  else: unidade(m, "minuto", "minutos") & " e " & unidade(s, "segundo", "segundos")

proc textoStatus*(ehAudio: bool, ack: int, hora: string, grupo: bool = false): string =
  ## Em grupo não existe "lida"/"reproduzida" (são várias pessoas): só "enviada" (ninguém recebeu
  ## ainda) ou "entregue" (pelo menos um recebeu), como no WhatsApp.
  var rot: string
  var a = ack
  if grupo and a > ACK_ENTREGUE: a = ACK_ENTREGUE
  case a
  of ACK_FALHA: return "falha no envio"
  of ACK_PENDENTE: return "enviando pendente"
  of ACK_RELOGIO: return "enviando"
  of ACK_ENTREGUE: rot = "entregue"
  of ACK_LIDA: rot = "lida"
  of ACK_REPRODUZIDA: rot = "reproduzida"
  else: 
    rot = if ehAudio: "enviada" else: "enviado"

  if hora.len > 0: 
    rot & " às " & hora 
  else: 
    rot