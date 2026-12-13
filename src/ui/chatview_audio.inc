## Parte de chatview.nim (incluída com `include`: mesmo módulo, mesmas variáveis e mesma ordem).
## Mensagens de voz e áudio: reprodução, fila de áudios e gravação.

proc msgEhVoz(m: MsgUi): bool =
  m.texto.startsWith("Mensagem de voz")

proc msgEhImagemVideo(m: MsgUi): bool =
  m.chave.len == 0 and (m.texto.startsWith("Imagem") or m.texto.startsWith("Vídeo"))

proc msgEhReproduzivel(m: MsgUi): bool =
  m.chave.len == 0 and not m.texto.startsWith("Vídeo") and
    (m.ehAudio or msgEhVoz(m) or m.texto.startsWith("Áudio"))

proc qtdLinksMsg(m: MsgUi): int =
  ## Links abríveis no texto (regras em linkregras). Envio local ainda sem mensagem real e mensagem apagada: 0.
  if m.chave.len != 0 or ehApagada(m): 0 else: contarLinks(m.texto)

proc rotuloBotaoReprod(t: string) =
  if getWinText(hwndBtnReprod) != t:
    setWinText(hwndBtnReprod, t)

proc indiceMsgSelecionada*(): int =
  let row = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
  if row >= 0 and row < linhaMsg.len: linhaMsg[row] else: -1

proc linhaDaMsg(i: int): int =
  for r in 0 ..< linhaMsg.len:
    if linhaMsg[r] == i: return r
  -1

proc atualizarBotaoReproduzir*() =
  atualizarBotaoReprodStatus()
  if estadoVoz == 2:
    discard EnableWindow(hwndBtnReprod, TRUE)
    if tocando and msgIdTocandoAtual == "previa":
      rotuloBotaoReprod(if pausado: "Continuar" else: "Pausar")
    else:
      rotuloBotaoReprod("Reproduzir")
    return
  let idx = indiceMsgSelecionada()
  if idx >= 0 and idx < msgsAtuais.len and msgEhReproduzivel(msgsAtuais[idx]):
    discard EnableWindow(hwndBtnReprod, TRUE)
    let id = msgsAtuais[idx].id
    if tocando and id == msgIdTocandoAtual:
      rotuloBotaoReprod(if pausado: "Continuar" else: "Pausar")
    elif msgIdAguardandoDownload == id:
      rotuloBotaoReprod("Cancelar")
    else:
      rotuloBotaoReprod("Reproduzir")
  else:
    discard EnableWindow(hwndBtnReprod, FALSE)
    rotuloBotaoReprod("Reproduzir")

proc verificarEsperaDownload*() =
  if msgIdAguardandoDownload.len == 0:
    esperaAnunciada = true
    return
  if not esperaAnunciada and esperaDesde > 0 and
     int64(GetTickCount64()) - esperaDesde > 1500:
    esperaAnunciada = true
    falar("Baixando.")

proc agendarPrefetchProximoFila*() =
  let proxIdx = indiceFilaAtual + 1
  if proxIdx >= 0 and proxIdx < filaAudios.len:
    let proxId = filaAudios[proxIdx]
    if caminhoCacheParaId(proxId).len == 0:
      enviarComando(CMD_PREFETCH_AUDIO, proxId)

proc notificarAudioReproduzido*(msgId: string) =
  if chatAbertoId.len == 0 or msgId.len == 0: return
  for m in msgsAtuais:
    if m.id == msgId:
      if not m.euMesmo:
        enviarComando(CMD_MARCAR_REPRODUZIDO, chatAbertoId & SEP_CAMPO & msgId)
      return

proc iniciarReproducaoPorId*(msgId: string, falarInicio: bool = true) =
  for i in 0 ..< msgsAtuais.len:
    if msgsAtuais[i].id == msgId:
      let r = linhaDaMsg(i)
      if r >= 0 and SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int != r:
        discard SendMessageW(hwndListMsg, LB_SETCURSEL, r.WPARAM, 0)
      break

  let arqCache = caminhoCacheParaId(msgId)
  var erro = ""
  if arqCache.len > 0:
    msgIdAguardandoDownload = ""
    if tocarArquivoLocal(arqCache, msgId, erro):
      notificarAudioReproduzido(msgId)
      atualizarBotaoReproduzir()
      agendarPrefetchProximoFila()
    else:
      atualizarBotaoReproduzir()
      falar("Erro ao reproduzir: " & erro)
      pararReproducao()
  else:
    msgIdAguardandoDownload = msgId
    esperaDesde = int64(GetTickCount64())
    esperaAnunciada = not falarInicio
    atualizarBotaoReproduzir()
    enviarComando(CMD_BAIXAR_AUDIO, msgId)

proc avancarFilaAudio*() =
  if indiceFilaAtual < 0 or filaAudios.len == 0:
    atualizarBotaoReproduzir()
    return

  inc indiceFilaAtual
  if indiceFilaAtual >= filaAudios.len:
    pararReproducao()
    atualizarBotaoReproduzir()
    return

  let proxId = filaAudios[indiceFilaAtual]
  iniciarReproducaoPorId(proxId, falarInicio = false)

proc buscarNoAudioAtual*(deltaSeg: float) =
  case buscarRelativo(deltaSeg)
  of 0:
    if pausado: falar(textoPosicaoAudio())
  of 1:
    avancarFilaAudio()
  else: discard

proc reproduzirMensagemSelecionada*() =
  let idx = indiceMsgSelecionada()
  if idx < 0 or idx >= msgsAtuais.len:
    return

  let m = msgsAtuais[idx]
  if not msgEhReproduzivel(m):
    return

  if tocando and m.id == msgIdTocandoAtual:
    if pausado: discard retomarReproducao()
    else: discard pausarReproducao()
    atualizarBotaoReproduzir()
    return

  if msgIdAguardandoDownload == m.id:
    msgIdAguardandoDownload = ""
    pararReproducao()
    atualizarBotaoReproduzir()
    return

  msgIdAguardandoDownload = ""
  pararReproducao()

  velocidadeAtual = 1.0
  filaAudios.setLen(0)
  filaAudios.add(m.id)

  if msgEhVoz(m):
    for i in (idx + 1) ..< msgsAtuais.len:
      if msgEhVoz(msgsAtuais[i]):
        filaAudios.add(msgsAtuais[i].id)
      else:
        break

  indiceFilaAtual = 0
  iniciarReproducaoPorId(m.id, falarInicio = true)

proc reproduzirPrevia() =
  if arqVoz.len == 0: return
  if tocando and msgIdTocandoAtual == "previa":
    if pausado: discard retomarReproducao()
    else: discard pausarReproducao()
    atualizarBotaoReproduzir()
    return
  filaAudios.setLen(0)
  indiceFilaAtual = -1
  velocidadeAtual = 1.0
  msgIdAguardandoDownload = ""
  var erro = ""
  if not tocarArquivoLocal(arqVoz, "previa", erro):
    falar("Erro ao reproduzir: " & erro)
  atualizarBotaoReproduzir()

proc descartarVoz*(avisar: bool = true, moverFoco: bool = true) =
  if estadoVoz == 0: return
  if tocando and msgIdTocandoAtual == "previa": pararReproducao()
  if gravando: discard pararGravacao(false)
  if arqVoz.len > 0:
    try: removeFile(arqVoz)
    except Exception: discard
  arqVoz = ""
  estadoVoz = 0
  atualizarBarraVoz()
  atualizarBotaoReproduzir()
  if moverFoco: discard SetFocus(hwndBtnGravar)

proc enviarVozRevisada() =
  if estadoVoz != 2 or arqVoz.len == 0 or chatAbertoId.len == 0: return
  let arq = arqVoz
  if tocando and msgIdTocandoAtual == "previa": pararReproducao()
  arqVoz = ""
  estadoVoz = 0
  atualizarBarraVoz()
  atualizarBotaoReproduzir()
  enviarComando(CMD_ENVIAR_AUDIO, chatAbertoId & SEP_CAMPO &
    (if ehGrupoId(chatAbertoId): "1" else: "0") & SEP_CAMPO & arq)

proc alternarGravacao*() =
  if chatAbertoId.len == 0:
    falar("Abra uma conversa primeiro.")
    return
  if estadoVoz == 0:
    if iniciarGravacao():
      estadoVoz = 1
      atualizarBarraVoz()
      discard SetFocus(hwndBtnGravar)
  elif estadoVoz == 1:
    let arq = pararGravacao(true)
    if arq.len > 0:
      arqVoz = arq
      estadoVoz = 2
      atualizarBarraVoz()
      atualizarBotaoReproduzir()
      discard SetFocus(hwndBtnReprod)
    else:
      estadoVoz = 0
      atualizarBarraVoz()
      discard SetFocus(hwndBtnGravar)

proc ajustarFocoVoz(foco: HWND) =
  ## Se o botão que tinha o foco sumiu da barra (mudou o estado da gravação), o foco vai para o campo.
  if foco in [hwndBtnReprod, hwndBtnEmojis, hwndBtnAnexar, hwndBtnEnviar, hwndBtnGravar, hwndBtnDescartar] and
     foco notin botoesBarra():
    discard SetFocus(hwndEditMsg)

proc atalhoGravacao(foco: HWND) =
  ## Ctrl+R: inicia a gravação; com ela em andamento, finaliza e já envia (mesmas regras e sons de antes).
  case estadoVoz
  of 0:
    if iniciarGravacao():
      estadoVoz = 1
      atualizarBarraVoz()
  of 1:
    let arq = pararGravacao(true)
    if arq.len > 0:
      arqVoz = arq
      estadoVoz = 2
      enviarVozRevisada()
    else:
      estadoVoz = 0
      atualizarBarraVoz()
      falar("Gravação muito curta. Descartada.")
  else:
    enviarVozRevisada()   # gravação pronta (veio do botão): Ctrl+R envia
  ajustarFocoVoz(foco)
