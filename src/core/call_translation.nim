## Turns the call events of the DLL into events for the window.

import std/[strutils, unicode]
import call_event_codec, call_group_rules, call_model

# Eventos da DLL (SetCallCallback) -> eventos da janela
type
  EventoNeonizeCh* = object
    nome*: string      ## incoming, state, peer_accept, ready, mute, ended, video, video_orient, keyframe
    id*, peer*: string
    video*, mudo*: bool
    detalhe*: string   ## state: calling/ringing/connecting/active...; ended: motivo; video: "estado,orientação,pedido"

proc lerEventoNeonizeCh*(raw: string, ev: var EventoNeonizeCh): bool =
  let f = raw.split('|', 5)
  if f.len < 6 or f[0].len == 0 or f[1].len == 0: return false
  ev = EventoNeonizeCh(nome: f[0].strip(), id: f[1].strip(), peer: f[2].strip(), video: f[3] == "1",
                       mudo: f[4] == "1", detalhe: f[5].strip())
  true

proc resultadoDoMotivo*(motivo: string): string =
  ## Motivo do fim (meowcaller / terminate_reason do WhatsApp) -> resultado entendido por textoFim.
  let m = motivo.toLowerAscii()
  if m.len == 0 or m == "hangup": ""                # vazio: o texto sai de porMim / conectou
  elif "accepted_elsewhere" in m: "accepted_elsewhere"
  elif "reject" in m: "rejected"
  elif "busy" in m: "unavailable"
  elif "timeout" in m: "missed"
  elif m.startsWith("server:") or "fail" in m: "failed"
  else: ""

proc faseDoNeonize(n: EventoNeonizeCh, direcao: Direcao, atual: Fase): Fase =
  ## Fases do meowcaller -> fases da janela, no padrão do WhatsApp:
  ##   feita:    calling = "Chamando"; ringing (o aparelho da pessoa recebeu) = "Tocando"; "connecting" é só a
  ##             mídia se preparando enquanto toca, NÃO é atendimento; peer_accept / active / ready = atendida.
  ##   recebida: ringing = tocando aqui; connecting (depois de atender) = conectando; active / ready = em ligação.
  case n.nome
  of "ready": faseEmLigacao
  of "peer_accept": (if atual in {faseChamando, faseTocando}: faseConectando else: atual)
  of "state":
    case n.detalhe
    of "active": faseEmLigacao
    of "ringing": (if direcao == dirEntrada: faseRecebendo elif atual == faseChamando: faseTocando else: atual)
    of "connecting": (if direcao == dirEntrada and atual == faseRecebendo: faseConectando else: atual)
    else: atual
  else: atual

proc traduzirEventoNeonize*(n: EventoNeonizeCh, c: Chamada, agora: float): seq[EventoChamada] =
  ## `c` é a ligação da janela. "incoming" com ligação em curso não vira evento: quem chama recusa (ocupado).
  ## Eventos de outra ligação são ignorados; a 1ª notícia da ligação que ACABAMOS de pedir revela o id dela.
  if n.nome == "incoming":
    if not c.ativa:
      result.add EventoChamada(acao: aeNova, id: n.id, direcao: dirEntrada, video: n.video, peer: n.peer,
                               fase: faseRecebendo)
    return
  if not c.ativa: return
  # Ligação feita ainda sem id (oferta saindo): adota o 1º evento DELA (mesma pessoa), nunca um fim, que pode
  # ser de outra ligação que chegou ou acabou nesse meio-tempo.
  let adotar = c.id.len == 0 and c.direcao == dirSaida and n.nome != "ended" and (c.grupo or n.peer == c.peer)
  if n.id != c.id and not adotar: return
  var ev = EventoChamada(id: n.id, direcao: c.direcao, video: c.video or n.video, grupo: c.grupo,
                         peer: (if n.peer.len > 0 and not c.grupo: n.peer else: c.peer), grupoId: c.grupoId,
                         fase: c.fase, mudo: c.mudo)
  case n.nome
  of "state", "peer_accept", "ready":
    let nova = faseDoNeonize(n, c.direcao, c.fase)
    if nova != c.fase or adotar:
      ev.acao = aeFase
      ev.fase = nova
      result.add ev
  of "mute":
    # Microfone do OUTRO lado. Ao atender a rede manda o estado inicial ("ativado"): não é mudança, não vira
    # evento. Só uma troca de estado de verdade é informada.
    if n.mudo != c.outroMudo:
      ev.acao = aeMudoOutro
      ev.mudo = n.mudo
      result.add ev
  of "video":
    # Estado da câmera do outro lado. `video` já vem como "ligada ou pedindo para ligar".
    let d = n.detalhe.split(',')
    ev.acao = aeVideoOutro
    ev.camera = n.video
    ev.pedidoVideo = d.len >= 3 and d[2] == "1"
    ev.orientacao = (if d.len >= 2: max(0, inteiroEmFaixa(d[1], 3)) else: 0)
    if ev.camera != c.cameraOutro or ev.pedidoVideo: result.add ev
    elif ev.camera:
      ev.acao = aeOrientacao
      result.add ev
  of "video_orient":
    ev.acao = aeOrientacao
    ev.orientacao = max(0, inteiroEmFaixa(n.detalhe, 3))
    result.add ev
  of "keyframe":
    ev.acao = aeQuadroChave
    result.add ev
  of "group":
    ev.acao = aeParticipantes
    ev.texto = n.detalhe
    result.add ev
  of "reconnect":
    # Padrão do WhatsApp: a ligação não acaba na queda; mostra "Reconectando..." enquanto a DLL refaz a conexão.
    ev.acao = aeReconexao
    ev.conectou = n.detalhe != "1"
    result.add ev
  of "pmute":
    ev.acao = aeMudoParticipante
    ev.peer = n.peer
    ev.mudo = n.mudo
    result.add ev
  of "video_peer":
    ev.acao = aeVideoParticipante
    ev.peer = n.peer
    ev.video = true
    ev.camera = true
    result.add ev
  of "waiting":
    ev.acao = aeSalaEspera
    ev.texto = n.detalhe
    result.add ev
  of "hand":
    ev.acao = aeMao
    ev.peer = n.peer
    ev.texto = n.detalhe
    result.add ev
  of "moderation_ok", "moderation_failed":
    ev.acao = aeModeracao
    ev.peer = n.peer
    ev.texto = n.detalhe
    ev.conectou = n.nome == "moderation_ok"
    result.add ev
  of "limit":
    ev.acao = aeLimite
    ev.texto = n.detalhe
    result.add ev
  of "codec_warn":
    ev.acao = aeAvisoCodec
    ev.texto = textoAvisoCodec(n.detalhe)
    result.add ev
  of "ended":
    ev.acao = aeFim
    ev.conectou = c.conectouEm > 0.0
    ev.duracaoSeg = if ev.conectou: int(agora - c.conectouEm) else: 0
    ev.resultado = resultadoDoMotivo(n.detalhe)
    result.add ev
  else: discard
