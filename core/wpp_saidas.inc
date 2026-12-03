# LiteZapp — Fila de envios (saídas) e edição de mensagem.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

proc avisarSaida(s: Saida, estado: string) =
  enviarEvento(EV_SAIDA, s.chave & SEP_CAMPO & s.chat & SEP_CAMPO & estado & SEP_CAMPO & s.rotulo)

proc tamanhoDoArquivo(caminho: string): string =
  ## " (2,4 MB)" para o rótulo do envio; vazio se não deu para ler o tamanho.
  try:
    let tam = getFileSize(caminho)
    if tam > 0: result = " (" & tamanhoTexto(tam) & ")"
  except Exception: discard

proc enfileirarSaida(e: var Estado, cmd: int, payload: string) =
  let f = campos(payload, 4)
  let rotulo =
    case cmd
    of CMD_ENVIAR: (if f.len > 2: f[2] else: "")
    of CMD_RESPONDER: (if f.len > 3: f[3] else: "")
    of CMD_ANEXO: (if f.len > 2: "Arquivo " & extractFilename(f[2]) & tamanhoDoArquivo(f[2]) else: "")
    else: (if f.len > 2: "Mensagem de voz" else: "")
  if rotulo.len == 0: return
  inc e.saidaSeq
  let s = Saida(chave: "local:" & $e.saidaSeq, chat: f[0], rotulo: limpar(rotulo), payload: payload, cmd: cmd)
  e.saidas.add s
  avisarSaida(s, if e.modo == mConectado and temInternet(): "e" else: "p")

proc executarSaida(e: var Estado, s: Saida): ResEnvio =
  case s.cmd
  of CMD_ENVIAR: cmdEnviar(e, s.payload)
  of CMD_ANEXO: cmdAnexo(e, s.payload)
  of CMD_RESPONDER: cmdResponder(e, s.payload)
  else: cmdEnviarAudio(e, s.payload)

proc chaveSaida(s: Saida): string =
  ## Conteúdo que identifica o envio (a mesma coisa que o servidor devolve em texto da mensagem).
  let n = if s.cmd == CMD_ENVIAR: 3 elif s.cmd == CMD_RESPONDER: 4 else: 5
  let f = campos(s.payload, n)
  case s.cmd
  of CMD_ENVIAR: s.chat & "|T|" & limpar(if f.len > 2: f[2] else: "").strip()
  of CMD_RESPONDER: s.chat & "|T|" & limpar(if f.len > 3: f[3] else: "").strip()
  of CMD_ANEXO: s.chat & "|A|" & limpar(if f.len > 4: f[4] else: "").strip()
  else: s.chat & "|V|"

proc casaComSaida(s: Saida, m: MsgInfo): bool =
  let t = limpar(m.texto).strip()
  case s.cmd
  of CMD_ENVIAR, CMD_RESPONDER: s.chat & "|T|" & t == chaveSaida(s)
  of CMD_ANEXO:
    let leg = chaveSaida(s).split("|A|", 1)[1]
    (t.startsWith("Imagem") or t.startsWith("Vídeo") or t.startsWith("Documento") or t.startsWith("Áudio")) and
      (leg.len == 0 or t.endsWith(": " & leg))
  else: t.startsWith("Mensagem de voz") or t.startsWith("Áudio")

proc jaFoiEnviada(e: var Estado, s: Saida): int =
  ## Conferência no servidor, SÓ depois de uma tentativa sem resposta. 1 = a mensagem já saiu,
  ## 0 = não saiu, -1 = não deu para saber agora (o chamador espera, nunca reenvia às cegas).
  var ok = false
  let msgs = listarMsgs(e, s.chat, ehGrupo(s.chat), (if s.chat == e.chatId: e.chatNome else: ""), ok, 50)
  if not ok: return -1
  let chave = chaveSaida(s)
  var casam = 0
  for m in msgs:
    var t = m.t
    if t > 9999999999'i64: t = t div 1000
    if m.euMesmo and t >= s.tentativaT - 30 and casaComSaida(s, m): inc casam
  # Envios já confirmados nesse mesmo intervalo também aparecem na lista: só conta o que sobra.
  var jaContados = 0
  for (k, q) in e.okRecentes:
    if k == chave and q >= s.tentativaT - 30 and q <= s.tentativaT: inc jaContados
  if casam > jaContados: 1 else: 0

proc saidaConcluida(e: var Estado, s: Saida, enviada: bool) =
  e.saidas.delete(0)
  if enviada:
    e.okRecentes.add((chaveSaida(s), getTime().toUnix()))
    if e.okRecentes.len > 20: e.okRecentes.delete(0)
    e.ultimoMsgs = 0
  avisarSaida(s, if enviada: "x" else: "f")

proc tickSaidas(e: var Estado) {.gcsafe.} =
  if e.saidas.len == 0 or epochTime() < e.saidaProx: return
  let s = e.saidas[0]
  if not temInternet():
    e.saidaProx = epochTime() + 3.0
    return
  if s.incerta:
    # A tentativa anterior ficou sem resposta (queda): se a mensagem já saiu, só atualiza o estado.
    case jaFoiEnviada(e, s)
    of 1:
      enviarEvento(EV_ENVIADO, "Mensagem enviada.")
      saidaConcluida(e, s, true)
      return
    of -1:
      e.saidaProx = epochTime() + 3.0
      return
    else: discard
  e.saidas[0].tentativaT = getTime().toUnix()
  avisarSaida(s, "e")
  let r = executarSaida(e, e.saidas[0])
  case r
  of reOffline:
    e.saidas[0].incerta = true
    avisarSaida(s, "p")
    e.saidaProx = epochTime() + 3.0
  of reSemResposta:
    if jaFoiEnviada(e, e.saidas[0]) == 1: saidaConcluida(e, s, true)
    else:
      enviarEvento(EV_ERRO, "Falha ao enviar mensagem. O servidor demorou demais para responder.")
      saidaConcluida(e, s, false)
  else:
    saidaConcluida(e, s, r == reEnviada)

proc cmdEditar(e: var Estado, payload: string) =
  let f = campos(payload, 3)
  if f.len < 3 or f[2].len == 0: return
  discard chamarAcaoMsg(e, ROTA_EDITAR, %* {"id": f[1], "newText": f[2]},
                        "Mensagem editada.", "Falha ao editar. O WhatsApp só permite editar até 15 minutos depois do envio.")
