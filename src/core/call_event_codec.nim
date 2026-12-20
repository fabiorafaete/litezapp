## Call events as text, to cross from the WhatsApp thread to the window.

import std/strutils
import call_model

# Codificação dos eventos (thread do servidor / webhook  ->  janela)
proc bit(b: bool): string = (if b: "1" else: "0")

proc codificar*(ev: EventoChamada): string =
  [$ord(ev.acao), ev.id, $ord(ev.direcao), bit(ev.video), bit(ev.grupo), ev.peer, ev.grupoId,
   $ord(ev.fase), bit(ev.mudo), bit(ev.porMim), bit(ev.conectou), $ev.duracaoSeg,
   ev.resultado.replace(SEP_CH, ' '), ev.texto.replace(SEP_CH, ' '),
   bit(ev.camera), bit(ev.pedidoVideo), $ev.orientacao].join($SEP_CH)

proc inteiroEmFaixa*(s: string, alto: int): int =
  try: result = parseInt(s)
  except ValueError: return -1
  if result < 0 or result > alto: result = -1

proc decodificar*(s: string, ev: var EventoChamada): bool =
  let f = s.split(SEP_CH, 16)
  if f.len < 17: return false
  let a = inteiroEmFaixa(f[0], ord(high(AcaoEv)))
  let d = inteiroEmFaixa(f[2], ord(high(Direcao)))
  let fa = inteiroEmFaixa(f[7], ord(high(Fase)))
  if a < 0 or d < 0 or fa < 0: return false
  ev = EventoChamada(acao: AcaoEv(a), id: f[1], direcao: Direcao(d), video: f[3] == "1", grupo: f[4] == "1",
                     peer: f[5], grupoId: f[6], fase: Fase(fa), mudo: f[8] == "1", porMim: f[9] == "1",
                     conectou: f[10] == "1", resultado: f[12], texto: f[13], camera: f[14] == "1",
                     pedidoVideo: f[15] == "1", orientacao: max(0, inteiroEmFaixa(f[16], 3)))
  try: ev.duracaoSeg = parseInt(f[11])
  except ValueError: ev.duracaoSeg = 0
  true
