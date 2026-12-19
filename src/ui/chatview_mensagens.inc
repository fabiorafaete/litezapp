## Parte de chatview.nim (incluída com `include`: mesmo módulo, mesmas variáveis e mesma ordem).
## Lista de mensagens: linhas, histórico, transcrição, progresso de mídia e ações sobre mensagens.

proc chaveProgresso(id: string): string =
  ## "local:N" (envio ainda sem mensagem real) ou só o hash do id (o mesmo com _out/_in, @lid ou @c.us).
  if id.startsWith("local:"): id else: idBaseMsg(id)

proc textoProgressoMsg(m: MsgUi): string =
  ## Texto de envio/download em andamento ("" se não há).
  if m.chave.len > 0 and progMidia.hasKey(m.chave): return progMidia[m.chave]
  if m.id.len > 0: return progMidia.getOrDefault(chaveProgresso(m.id))

proc formatarLinhaBase(m: MsgUi): string =
  let sel = if marcada(m.id): t("Selecionada, ", "Selected, ", "Seleccionada, ") else: ""
  if msgEhVoz(m):
    let dur = if m.duracao > 0: " (" & textoDuracao(m.duracao) & ")" else: ""
    let temCit = m.citAutor.len > 0 or m.citEu or m.citTexto.len > 0 or m.citTipo.len > 0
    if not m.euMesmo and not ehGrupoId(chatAbertoId) and not temCit and m.mencionados.len == 0:
      return sel & t("Botão reproduzir mensagem de voz", "Play voice message button", "Botón reproducir mensaje de voz") & dur
    let quemVoz = if m.euMesmo: t("Você", "You", "Tú") elif ehGrupoId(chatAbertoId): m.remetente else: chatAbertoNome
    let rotVoz = if m.euMesmo: t("botão mensagem de voz", "voice message button", "botón mensaje de voz") & dur
                 else: t("botão reproduzir mensagem de voz", "play voice message button", "botón reproducir mensaje de voz") & dur
    return formatarTextoMsgComContexto(
      sel, quemVoz, rotVoz, m.euMesmo, m.mencionados,
      m.citAutor, m.citTexto, m.citTipo, m.citEu, true, "", mapaNomesChatAberto, meusContatos
    )

  let quemBase = if m.euMesmo: t("Você", "You", "Tú") else: m.remetente
  var sufixo = ""
  let cm = classeMidia(m)
  if usaLibMpv(cm):
    # Mensagem de áudio / vídeo: o "botão" da linha alterna Reproduzir <-> Pausar (Enter), e volta no fim.
    let dur = if m.duracao > 0: " (" & textoDuracao(m.duracao) & ")" else: ""
    let tocandoEsta = midiaAguardandoId == m.id or
                      (midiaMsgId == m.id and midiaCarregada() and not midiaPausada())
    return formatarTextoMsgComContexto(
      sel, quemBase, textoExibicaoMidia(cm, m.texto), m.euMesmo, m.mencionados,
      m.citAutor, m.citTexto, m.citTipo, m.citEu, false,
      dur & " [" & rotuloBotaoMidia(cm, tocandoEsta) & "]", mapaNomesChatAberto, meusContatos
    )
  if msgEhReproduzivel(m):
    let dur = if m.duracao > 0: " (" & textoDuracao(m.duracao) & ")" else: ""
    sufixo = dur & t(" [Reproduzir]", " [Play]", " [Reproducir]")
  else:
    let nLinks = qtdLinksMsg(m)
    if nLinks > 0: sufixo = " " & rotuloLinksDoTexto(m.texto, nLinks)
  formatarTextoMsgComContexto(
    sel, quemBase, m.texto, m.euMesmo, m.mencionados,
    m.citAutor, m.citTexto, m.citTipo, m.citEu, false, sufixo, mapaNomesChatAberto, meusContatos
  )

proc formatarLinhaMsg(m: MsgUi): string =
  ## Linha da mensagem + estado (fixada / favoritada / transcrição), para o leitor de tela dizer sem abrir o menu.
  result = formatarLinhaBase(m)
  if m.id.len == 0: return
  var marcas: seq[string]
  if estaFixada(m.id): marcas.add t("fixada", "pinned", "fijada")
  if estaFavoritada(m.id): marcas.add t("favoritada", "starred", "destacada")
  if marcas.len > 0: result &= " (" & marcas.join(", ") & ")"
  if msgEhVoz(m):
    # Transcrevendo (também de novo, com outro modelo) vale sobre o texto antigo; se falhar, o antigo volta.
    if m.transcrevendo:
      result &= t(" - Transcrevendo...", " - Transcribing...", " - Transcribiendo...")
    elif m.transcricao.len > 0:
      result &= t(" | Transcrição: ", " | Transcript: ", " | Transcripción: ") & m.transcricao

proc formatarRodapeMsg(m: MsgUi): string =
  # Em andamento, o rodapé mostra só o progresso; a linha com o nome do arquivo não muda.
  let prog = textoProgressoMsg(m)
  if prog.len > 0: return prog
  if m.euMesmo:
    let h = if m.horaAck.len > 0: m.horaAck else: m.hora
    result = textoStatus(m.ehAudio or msgEhVoz(m), m.ack, h, ehGrupoId(chatAbertoId))
  elif m.hora.len > 0:
    result = m.hora

proc formatarLinhaCompleta(m: MsgUi): string =
  ## Mensagem + reação + estado, numa linha só: "Você: Oi — reação: 👍 2 — entregue às 15:03".
  ## O rótulo "reação" é falado para o leitor de tela não ler o emoji solto como se fosse parte do texto.
  result = formatarLinhaMsg(m)
  if ehApagada(m): return   # como no WhatsApp: apagada não mostra reações, horário nem confirmação de entrega
  let reacTxt = formatarReacoesMsg(m.reacoes)
  if reacTxt.len > 0:
    let rotulo = if ',' in reacTxt: t("reações: ", "reactions: ", "reacciones: ")
                 else: t("reação: ", "reaction: ", "reacción: ")
    result &= " — " & rotulo & reacTxt
  let rodape = formatarRodapeMsg(m)
  if rodape.len > 0: result &= " — " & rodape

proc listaSubstituir(lista: HWND, i: int, texto: string) =
  discard SendMessageW(lista, LB_DELETESTRING, i.WPARAM, 0)
  var w = utf8ToWchar(texto)
  discard SendMessageW(lista, LB_INSERTSTRING, i.WPARAM, cast[LPARAM](w[0].addr))
  if lista == hwndListMsg and i >= 0 and i < linhasTela.len: linhasTela[i] = texto

proc indiceTodas(id: string): int =
  for i in 0 ..< todasMsgs.len:
    if todasMsgs[i].id == id: return i
  -1

proc mesmaMsg(a, b: MsgUi): bool

proc reconstruirLista(inicio: int, selId: string, irParaFim: bool) =
  let ini = max(0, min(inicio, max(todasMsgs.len - 1, 0)))
  # Mesma janela com mensagens novas no fim e/ou linhas alteradas: troca só essas linhas e acrescenta
  # as novas. Sem LB_RESETCONTENT o leitor de tela não perde a posição e a lista não pisca.
  let nAnt = msgsAtuais.len
  # Seleção num botão de vídeo: continua nele (contado a partir da linha da mensagem) depois de refazer a lista.
  let linhaSel = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
  var acimaDaMsg = 0
  if posicaoBotaoVideo(linhaSel) >= 0 and msgsAtuais[linhaMsg[linhaSel]].id == selId:
    acimaDaMsg = linhaDaMsg(linhaMsg[linhaSel]) - linhaSel
  carregarTitulosVideo(todasMsgs.toOpenArray(ini, todasMsgs.high))
  var linhas: seq[seq[string]]      # por mensagem: os botões de vídeo e a própria mensagem
  for i in ini ..< todasMsgs.len: linhas.add linhasDaMsg(todasMsgs[i])
  var incremental = nAnt > 0 and linhas.len >= nAnt and linhaMsg.len >= nAnt and linhasTela.len == linhaMsg.len and
                    SendMessageW(hwndListMsg, LB_GETCOUNT, 0, 0).int == linhaMsg.len
  if incremental:
    var r = 0
    for i in 0 ..< nAnt:
      var n = 0
      while r + n < linhaMsg.len and linhaMsg[r + n] == i: inc n
      r += n
      if n != linhas[i].len or not mesmaMsg(msgsAtuais[i], todasMsgs[ini + i]):
        incremental = false
        break
    if r != linhaMsg.len: incremental = false
  # Lista visível: cada LB_ADDSTRING acorda o NVDA na hora. Num grupo isso segura a interface
  # por vários segundos. Esconde, enche e mostra de novo sem ativar; o leitor vê só o item focado.
  let esconder = not incremental and IsWindowVisible(hwndListMsg) != 0
  let tinhaFoco = esconder and GetFocus() == hwndListMsg
  if esconder: discard ShowWindow(hwndListMsg, SW_HIDE)
  discard SendMessageW(hwndListMsg, WM_SETREDRAW, 0, 0)
  try:
    if incremental:
      msgsAtuais = todasMsgs[ini .. ^1]
      var r = 0
      for i in 0 ..< nAnt:
        for txt in linhas[i]:
          if txt != linhasTela[r]: listaSubstituir(hwndListMsg, r, txt)
          inc r
      for i in nAnt ..< msgsAtuais.len:
        for txt in linhas[i]:
          listaAdicionar(hwndListMsg, txt)
          linhasTela.add txt
          linhaMsg.add(i)
    else:
      discard SendMessageW(hwndListMsg, LB_RESETCONTENT, 0, 0)
      msgsAtuais.setLen(0)
      if todasMsgs.len > 0: msgsAtuais = todasMsgs[ini .. ^1]
      linhaMsg.setLen(0)
      linhasTela.setLen(0)
      for i in 0 ..< msgsAtuais.len:
        for txt in linhas[i]:
          listaAdicionar(hwndListMsg, txt)
          linhasTela.add txt
          linhaMsg.add(i)
      if msgsAtuais.len == 0: listaAviso(t("Carregando...", "Loading...", "Cargando..."))
    idPrimeiraVisivel = if msgsAtuais.len > 0: msgsAtuais[0].id else: ""
    var sel = -1
    if selId.len > 0:
      # Uma seleção explícita (ex.: respondendo a uma mensagem) vale mais que "ir para o fim":
      # só cai para a última linha se a mensagem com esse id realmente não existir mais na janela.
      for i, m in msgsAtuais:
        if m.id == selId:
          sel = linhaDaMsg(i)
          if acimaDaMsg > 0 and acimaDaMsg < linhas[i].len: sel -= acimaDaMsg
          break
      if sel < 0:
        # A mesma mensagem pode voltar com o id escrito de outro jeito (com ou sem _out, @lid ou @c.us).
        let base = idBaseMsg(selId)
        for i, m in msgsAtuais:
          if m.id.len > 0 and idBaseMsg(m.id) == base:
            sel = linhaDaMsg(i)
            break
      # Ela saiu da lista (apagada): fica na vizinha do mesmo lugar, em vez de pular para o fim.
      if sel < 0 and not irParaFim and linhaSel >= 0 and linhaMsg.len > 0: sel = min(linhaSel, linhaMsg.len - 1)
    if sel < 0 and linhaMsg.len > 0: sel = linhaMsg.len - 1
    # Só mexe na seleção se ela realmente mudou: reafirmar o mesmo índice sem necessidade faz o leitor
    # de tela reler a linha em foco toda vez que a lista se refaz (ex.: recibo chegando em segundo plano).
    if sel >= 0 and SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int != sel:
      discard SendMessageW(hwndListMsg, LB_SETCURSEL, sel.WPARAM, 0)
  finally:
    discard SendMessageW(hwndListMsg, WM_SETREDRAW, 1, 0)
    if esconder: discard ShowWindow(hwndListMsg, SW_SHOWNA)
    if tinhaFoco: discard SetFocus(hwndListMsg)
    discard InvalidateRect(hwndListMsg, nil, TRUE)
  atualizarBotaoReproduzir()
  pedirTitulosQueFaltam()

proc msgsDoCorpo(corpo: string): seq[MsgUi] =
  for reg in corpo.split(SEP_REG):
    if reg.len == 0: continue
    let f = reg.split(SEP_CAMPO)
    if f.len < 6: continue
    let txt = f[3]
    let ehAud = not txt.startsWith("Vídeo") and
      ((f[5] == "1") or txt.startsWith("Mensagem de voz") or txt.startsWith("Áudio"))
    var ack = ACK_DESCONHECIDO
    var dur = 0
    if f.len >= 8:
      try:
        ack = parseInt(f[6])
        dur = parseInt(f[7])
      except ValueError: discard
    var mencion: seq[string]
    if f.len >= 10 and f[9].len > 0:
      for j in f[9].split(','):
        let jt = j.strip()
        if jt.len > 0: mencion.add jt
    let menNomes = if f.len >= 11: f[10] else: ""
    if menNomes.len > 0:
      preencherMapaNomesSerializado(mapaNomesChatAberto, menNomes, atual = true)
    result.add MsgUi(
      id: f[0],
      euMesmo: f[1] == "1",
      remetente: f[2],
      texto: txt,
      hora: f[4],
      ehAudio: ehAud,
      ack: ack,
      duracao: dur,
      horaAck: (if f.len >= 9: f[8] else: ""),
      mencionados: mencion,
      mencoesNomes: menNomes,
      citAutor: (if f.len >= 12: f[11] else: ""),
      citTexto: (if f.len >= 13: f[12] else: ""),
      citTipo: (if f.len >= 14: f[13] else: ""),
      citEu: (f.len >= 15 and f[14] == "1"),
      transcricao: (if f.len >= 16: f[15] else: ""),
      reacoes: (if f.len >= 17: f[16] else: ""),
      tipo: (if f.len >= 18: f[17] else: ""),
      mime: (if f.len >= 19: f[18] else: ""),
      remJid: (if f.len >= 20: f[19] else: ""),
      citId: (if f.len >= 21: f[20] else: "")
    )

proc mesmaMsg(a, b: MsgUi): bool =
  if a.id.len > 0 or b.id.len > 0: a.id == b.id
  else: a.hora == b.hora and a.remetente == b.remetente and a.texto == b.texto

proc msgsLocais(): seq[MsgUi] =
  for s in saidas:
    if s.chat == chatAbertoId:
      result.add MsgUi(chave: s.chave, remetente: t("Você", "You", "Tú"), texto: s.rotulo, euMesmo: true,
                       ehAudio: s.rotulo.startsWith("Mensagem de voz"), ack: s.ack,
                       mencionados: s.meta.mencionados, citAutor: s.meta.citAutor,
                       citTexto: s.meta.citTexto, citTipo: s.meta.citTipo, citEu: s.meta.citEu)

proc refrescarLocais() =
  if chatAbertoId.len == 0: return
  let selAntes = indiceMsgSelecionada()
  let selId = if selAntes >= 0 and selAntes < msgsAtuais.len: msgsAtuais[selAntes].id else: ""
  let estavaNoFim = selAntes < 0 or selAntes >= msgsAtuais.len - 1
  var reais: seq[MsgUi]
  for m in todasMsgs:
    if m.chave.len == 0: reais.add m
  todasMsgs = reais & msgsLocais()
  var inicio = if idPrimeiraVisivel.len > 0: indiceTodas(idPrimeiraVisivel) else: -1
  if inicio < 0: inicio = max(0, todasMsgs.len - JANELA_MSGS)
  reconstruirLista(inicio, selId, estavaNoFim)

proc descartarSaidasProntas(chat: string) =
  var restantes: seq[Saida]
  for s in saidas:
    if not (s.pronta and s.chat == chat): restantes.add s
  saidas = restantes

proc preencherMsgs*(payload: string) =
  if payload == ultimoPayloadMsgs: return
  # "+chat": só o trecho final da conversa (a 1ª mensagem já está em tela); o resto é mantido.
  let cauda = payload.len > 0 and payload[0] == '+'
  let p = (if cauda: payload[1 .. ^1] else: payload).split(SEP_GRUPO, 1)
  if p.len < 2 or p[0] != chatAbertoId: return
  ultimoPayloadMsgs = payload

  var novas = msgsDoCorpo(p[1])

  descartarSaidasProntas(p[0])
  if cauda and novas.len == 0: return
  if novas.len == 0:
    var haReais = false
    for m in todasMsgs:
      if m.chave.len == 0:
        haReais = true
        break
    if haReais:
      # A conversa foi apagada/esvaziada no WhatsApp: a tela acompanha.
      resetarHistorico()
      msgsAtuais.setLen(0)
      linhaMsg.setLen(0)
      if msgsLocais().len > 0: refrescarLocais()
      else: listaAviso(t("Nenhuma mensagem nesta conversa.", "No messages in this chat.", "Ningún mensaje en este chat."))
    elif msgsLocais().len > 0: refrescarLocais()
    elif linhaMsg.len == 0 and todasMsgs.len == 0:
      listaAviso(t("Nenhuma mensagem nesta conversa.", "No messages in this chat.", "Ningún mensaje en este chat."))   # troca o "Carregando..."
    return

  # O 1º payload do thread depois de abrir traz só as 300 mais novas. Se o usuário já rolou além
  # disso lendo páginas locais, não deixa o histórico encolher (nem a lista pular).
  if aguardaPrimeiroPayload or cauda:
    if not cauda: aguardaPrimeiroPayload = false
    if todasMsgs.len > 0:
      for i in countdown(todasMsgs.high, 0):   # no trecho final a âncora está perto do fim
        if mesmaMsg(todasMsgs[i], novas[0]):
          if i > 0: novas = todasMsgs[0 ..< i] & novas
          break

  let selAntes = indiceMsgSelecionada()
  let selId = if selAntes >= 0 and selAntes < msgsAtuais.len: msgsAtuais[selAntes].id else: ""
  let estavaNoFim = selAntes < 0 or selAntes >= msgsAtuais.len - 1
  let primeiroAntes = idPrimeiraVisivel
  var idUltimaAntes = ""
  for i in countdown(todasMsgs.high, 0):
    if todasMsgs[i].chave.len == 0:
      idUltimaAntes = todasMsgs[i].id
      break
  var transAntigas = initTable[string, tuple[txt: string, emCurso: bool]]()
  for m in todasMsgs:
    if m.id.len > 0 and (m.transcricao.len > 0 or m.transcrevendo):
      transAntigas[m.id] = (m.transcricao, m.transcrevendo)
  for m in novas.mitems:
    if m.id.len == 0: continue
    if aguardandoAudioTranscricao.hasKey(m.id) or transcricaoEmAndamento(m.id):
      m.transcrevendo = true
    elif transAntigas.hasKey(m.id):
      if m.transcricao.len == 0 and transAntigas[m.id].txt.len > 0:
        m.transcricao = transAntigas[m.id].txt
      if transAntigas[m.id].emCurso and m.transcricao.len == 0:
        m.transcrevendo = true
  todasMsgs = novas
  # Mensagem nova de outra pessoa na conversa aberta, com a janela em uso: new-message-1.
  # (idUltimaAntes vazio = conversa recém-aberta ou histórico carregando: não toca.)
  if idUltimaAntes.len > 0 and novas[^1].id.len > 0 and novas[^1].id != idUltimaAntes and
     not novas[^1].euMesmo and GetForegroundWindow() == hwndPai:
    tocarSom(sNovaNaConversa)

  todasMsgs.add msgsLocais()
  var inicio = if primeiroAntes.len > 0: indiceTodas(primeiroAntes) else: -1
  if inicio < 0: inicio = max(0, todasMsgs.len - JANELA_MSGS)
  var alvo = selId
  var irFim = estavaNoFim and not aguardandoMais

  if aguardandoMais and inicio > 0:
    aguardandoMais = false
    irFim = false
    if modoCarga == 2:
      inicio = 0
      alvo = todasMsgs[0].id
    else:
      alvo = todasMsgs[inicio - 1].id
      inicio = max(0, inicio - JANELA_MSGS)
    modoCarga = 0

  reconstruirLista(inicio, alvo, irFim)
  msgPrimeiraCarga = false

proc substituirLinha(r: int, texto: string) =
  ## Troca o texto de uma linha da lista de mensagens mantendo a seleção.
  let atual = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
  discard SendMessageW(hwndListMsg, WM_SETREDRAW, 0, 0)
  listaSubstituir(hwndListMsg, r, texto)
  # Só se a troca mexeu nela: selecionar de novo faz o leitor de tela reler a linha atual.
  if atual >= 0 and SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int != atual:
    discard SendMessageW(hwndListMsg, LB_SETCURSEL, atual.WPARAM, 0)
  discard SendMessageW(hwndListMsg, WM_SETREDRAW, 1, 0)
  discard InvalidateRect(hwndListMsg, nil, TRUE)

proc atualizarEstadoTranscricaoUi(msgId, texto: string, emCurso: bool,
                                  anunciarConclusao: bool = false, erroTexto: string = "") =
  var achouNaLista = false
  for m in todasMsgs.mitems:
    if m.id == msgId:
      m.transcrevendo = emCurso
      if texto.len > 0: m.transcricao = texto
  for i in 0 ..< msgsAtuais.len:
    if msgsAtuais[i].id != msgId: continue
    achouNaLista = true
    msgsAtuais[i].transcrevendo = emCurso
    if texto.len > 0: msgsAtuais[i].transcricao = texto
    let r = linhaDaMsg(i)
    if r >= 0:
      let novaLinha = formatarLinhaCompleta(msgsAtuais[i])
      substituirLinha(r, novaLinha)
      if anunciarConclusao:
        if GetFocus() == hwndListMsg and indiceMsgSelecionada() == i:
          notifyWinEvent(EVENT_OBJECT_NAMECHANGE, hwndListMsg, OBJID_CLIENT, int32(r + 1))
          notifyWinEvent(EVENT_OBJECT_FOCUS, hwndListMsg, OBJID_CLIENT, int32(r + 1))
          if texto.len > 0 and not leitorDeTelaAtivo():
            falar(novaLinha, false)
        elif texto.len > 0:
          falar(t("Transcrição concluída: ", "Transcript ready: ", "Transcripción lista: ") & texto, false)
    break
  if anunciarConclusao:
    if erroTexto.len > 0:
      falar(erroTexto, false)
    elif not achouNaLista and texto.len > 0:
      falar(t("Transcrição concluída: ", "Transcript ready: ", "Transcripción lista: ") & texto, false)

proc transcreverMensagemSelecionada*() =
  ## Ctrl+T ou menu: transcreve sob demanda; se já houver transcrição, transcreve de novo com o
  ## modelo escolhido agora (útil depois de trocar a qualidade nas Configurações).
  if not transcricaoDisponivel():
    if not transcricaoAtivaNasConfigs():
      falar(t("Ative a transcrição em Configurações do aplicativo, aba Transcrições.", "Turn on transcription in App settings, Transcripts tab.", "Activa la transcripción en Ajustes de la aplicación, pestaña Transcripciones."))
    elif transcricaoOnlineEscolhida():
      falar(t("Falta a chave de API do serviço de transcrição. Coloque nas configurações de transcrição.",
              "The transcription service API key is missing. Add it in transcription settings.",
              "Falta la clave de API del servicio de transcripción. Agrégala en los ajustes de transcripción."))
    else:
      falar(t("O modelo de transcrição ainda não está disponível.", "The transcription model is not available yet.", "El modelo de transcripción todavía no está disponible."))
    return

  let idx = indiceMsgSelecionada()
  if idx < 0 or idx >= msgsAtuais.len: return
  let m = msgsAtuais[idx]
  if m.chave.len != 0 or m.id.len == 0 or not msgEhVoz(m) or ehApagada(m):
    falar(t("Selecione uma mensagem de voz para transcrever.", "Select a voice message to transcribe.", "Selecciona un mensaje de voz para transcribir."))
    return

  if m.transcrevendo or transcricaoEmAndamento(m.id) or aguardandoAudioTranscricao.hasKey(m.id):
    falar(t("Transcrevendo...", "Transcribing...", "Transcribiendo..."))
    return

  atualizarEstadoTranscricaoUi(m.id, "", true)
  falar(t("Transcrevendo...", "Transcribing...", "Transcribiendo..."))

  let arq = caminhoCacheParaId(m.id)
  if arq.len > 0:
    if not solicitarTranscricao(m.id, chatAbertoId, arq, hwndPai):
      atualizarEstadoTranscricaoUi(m.id, "", false, true, t("Não foi possível iniciar a transcrição.", "Could not start transcription.", "No se pudo iniciar la transcripción."))
  else:
    aguardandoAudioTranscricao[m.id] = chatAbertoId
    enviarComando(CMD_PREFETCH_AUDIO, m.id)

proc aoVozRecebida*(payload: string) =
  ## EV_VOZ_RECEBIDA: mensagem de voz que acabou de chegar. Com "Transcrever automaticamente" marcado para esse
  ## tipo de conversa (Configurações, aba Transcrições), transcreve sem pedir; o texto fica salvo com a mensagem.
  let f = payload.split(SEP_CAMPO, 2)
  if f.len < 3 or f[0].len == 0: return
  let msgId = f[0]
  let chatId = f[1]
  if not transcreverSozinhoNasConfigs(chatId, grupo = f[2] == "1") or not transcricaoDisponivel(): return
  if transcricaoEmAndamento(msgId) or aguardandoAudioTranscricao.hasKey(msgId): return
  transcricoesAutomaticas.incl msgId
  atualizarEstadoTranscricaoUi(msgId, "", true)   # na conversa aberta, a linha mostra "transcrevendo"
  let arq = caminhoCacheParaId(msgId)
  if arq.len > 0:
    if not solicitarTranscricao(msgId, chatId, arq, hwndPai):
      transcricoesAutomaticas.excl msgId
      atualizarEstadoTranscricaoUi(msgId, "", false)
  else:
    aguardandoAudioTranscricao[msgId] = chatId
    enviarComando(CMD_PREFETCH_AUDIO, msgId)

proc aoAudioParaTranscricao*(msgId, caminho: string) =
  if not aguardandoAudioTranscricao.hasKey(msgId): return
  let chatOrig = aguardandoAudioTranscricao[msgId]
  aguardandoAudioTranscricao.del(msgId)
  let auto = msgId in transcricoesAutomaticas    # automática: o erro não é falado, só registrado
  if caminho.len > 0 and fileExists(caminho):
    if not solicitarTranscricao(msgId, chatOrig, caminho, hwndPai):
      transcricoesAutomaticas.excl msgId
      atualizarEstadoTranscricaoUi(msgId, "", false, not auto, t("Não foi possível iniciar a transcrição.", "Could not start transcription.", "No se pudo iniciar la transcripción."))
  else:
    transcricoesAutomaticas.excl msgId
    if auto: escreverLog("TRANSCRICAO AUTO: áudio não baixou " & msgId)
    atualizarEstadoTranscricaoUi(msgId, "", false, not auto, t("Não foi possível baixar este áudio para transcrever.", "Could not download this audio to transcribe.", "No se pudo descargar este audio para transcribir."))

proc tratarResultadosTranscricao*() =
  var res: ResultadoTranscricao
  while proximoResultadoTranscricao(res):
    # Automática: o texto só é falado se a mensagem está na conversa aberta; fora dela fica salvo, em silêncio.
    let auto = res.msgId in transcricoesAutomaticas
    transcricoesAutomaticas.excl res.msgId
    var naTela = false
    for m in msgsAtuais:
      if m.id == res.msgId: naTela = true
    if res.ok and res.texto.len > 0:
      atualizarEstadoTranscricaoUi(res.msgId, res.texto, false, not auto or naTela)
    else:
      let msgErro = if res.erro.len > 0: res.erro else: t("Não foi possível transcrever o áudio.", "Could not transcribe the audio.", "No se pudo transcribir el audio.")
      if auto: escreverLog("TRANSCRICAO AUTO: " & res.msgId & " " & msgErro)
      atualizarEstadoTranscricaoUi(res.msgId, "", false, not auto, msgErro)

proc aoSaida*(payload: string) =
  ## EV_SAIDA: estado de um envio. Só atualiza a linha na tela; nada é falado.
  ## Formato: chave SEP chat SEP estado SEP cmd SEP rotulo SEP payload (payload por último: pode
  ## conter SEP_CAMPO internamente, por isso é o restante bruto e não um campo contado).
  let f = payload.split(SEP_CAMPO, 5)
  if f.len < 6: return
  let chave = f[0]
  let cmdOrig = try: parseInt(f[3]) except ValueError: 0
  let rotulo = f[4]
  let payloadOrig = f[5]
  var k = -1
  for i in 0 ..< saidas.len:
    if saidas[i].chave == chave:
      k = i
      break
  if f[2] == "f":
    # Falha definitiva (depois dos retries automáticos): a linha fica na tela como "falha no envio",
    # com o comando/payload originais guardados para a ação de reenviar.
    if k < 0:
      saidas.add Saida(chave: chave, chat: f[1], rotulo: rotulo, ack: ACK_FALHA, cmd: cmdOrig, payload: payloadOrig)
    else:
      saidas[k].ack = ACK_FALHA
      saidas[k].pronta = false
      saidas[k].cmd = cmdOrig
      saidas[k].payload = payloadOrig
    if f[1] == chatAbertoId: refrescarLocais()
    return
  let ack = case f[2]
    of "p": ACK_PENDENTE
    of "e": ACK_RELOGIO
    else: ACK_ENVIADA
  if k < 0:
    var mMeta = SaidaMeta()
    for idxMeta in 0 ..< proxSaidasMeta.len:
      if proxSaidasMeta[idxMeta].rotuloMatch.strip() == rotulo.strip():
        mMeta = proxSaidasMeta[idxMeta]
        proxSaidasMeta.delete(idxMeta)
        break
    saidas.add Saida(chave: chave, chat: f[1], rotulo: rotulo, ack: ack, pronta: f[2] == "x", meta: mMeta,
                      cmd: cmdOrig, payload: payloadOrig)
    if f[1] == chatAbertoId: refrescarLocais()
    return
  saidas[k].ack = ack
  saidas[k].pronta = f[2] == "x"
  saidas[k].cmd = cmdOrig
  saidas[k].payload = payloadOrig
  if f[1] != chatAbertoId: return
  if saidas[k].pronta:
    # A mensagem real já chegou antes deste aviso (mesma fila de eventos): tira a cópia local agora.
    descartarSaidasProntas(f[1])
    refrescarLocais()
    return
  for m in todasMsgs.mitems:
    if m.chave == chave: m.ack = ack
  for i in 0 ..< msgsAtuais.len:
    if msgsAtuais[i].chave != chave: continue
    msgsAtuais[i].ack = ack
    let r = linhaDaMsg(i)
    if r >= 0: substituirLinha(r, formatarLinhaCompleta(msgsAtuais[i]))
    return

proc atualizarRodapeProgresso(i: int) =
  ## Atualiza a linha da mensagem i (texto + estado, numa linha só) mantendo a seleção.
  let r = linhaDaMsg(i)
  if r >= 0: substituirLinha(r, formatarLinhaCompleta(msgsAtuais[i]))

proc aoProgressoMidia*(payload: string) =
  ## EV_MIDIA_PROG: alvo, pct (-1 = terminou), texto pronto e (envio) o id real da mensagem.
  ## Só muda o rodapé; nada é falado. No envio, a linha local ("local:N") e a mensagem real recebem o mesmo texto.
  let f = payload.split(SEP_CAMPO, 3)
  if f.len < 3 or f[0].len == 0: return
  var chaves = @[chaveProgresso(f[0])]
  if f.len > 3 and f[3].len > 0: chaves.add chaveProgresso(f[3])
  let pct = try: parseInt(f[1]) except ValueError: -1
  var mudou = false
  for k in chaves:
    if pct < 0:
      if progMidia.hasKey(k):
        progMidia.del(k)
        mudou = true
    elif progMidia.getOrDefault(k) != f[2]:
      progMidia[k] = f[2]
      mudou = true
  if not mudou: return
  for i in 0 ..< msgsAtuais.len:
    let m = msgsAtuais[i]
    if (m.chave.len > 0 and m.chave in chaves) or (m.id.len > 0 and chaveProgresso(m.id) in chaves):
      atualizarRodapeProgresso(i)

proc pedirMaisAntigas(modo: int) =
  if chatAbertoId.len == 0: return
  if fimHistorico:
    falar(t("Início da conversa.", "Start of the chat.", "Inicio del chat."), false)
    return
  let agora = int64(GetTickCount64())
  if aguardandoMais and agora - aguardandoDesde < 20000: return
  aguardandoMais = true
  aguardandoDesde = agora
  modoCarga = modo
  enviarComando(CMD_MAIS_ANTIGAS, chatAbertoId)
  falar(t("Carregando mensagens mais antigas.", "Loading older messages.", "Cargando mensajes más antiguos."), false)

proc aoFimHistorico*(idChat: string) =
  if idChat != chatAbertoId: return
  fimHistorico = true
  if aguardandoMais:
    aguardandoMais = false
    modoCarga = 0
    falar(t("Início da conversa.", "Start of the chat.", "Inicio del chat."), false)

proc anunciarMsgSelecionada() =
  ## Depois de refazer a lista para mostrar mensagens anteriores: anuncia a mensagem selecionada.
  ## Sem leitor de tela, fala o texto. Com leitor, avisa o foco na linha: a lista foi refeita sem a tecla mover
  ## a seleção, e o leitor ficava calado (era preciso descer e subir de novo para ouvir a mensagem de cima).
  let r = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
  if r < 0: return
  if not leitorDeTelaAtivo(): falar(listaTexto(hwndListMsg, r))
  elif GetFocus() == hwndListMsg:
    notifyWinEvent(EVENT_OBJECT_FOCUS, hwndListMsg, OBJID_CLIENT, int32(r + 1))

proc paginarLocal(): bool =
  ## Topo da lista em memória: lê do SQLite a página anterior (30) e injeta no topo, sem rede e
  ## sem falar nada. A seleção fica na mensagem logo acima da que era a primeira, então a leitura
  ## continua de onde parou, sem salto.
  if chatAbertoId.len == 0 or todasMsgs.len == 0 or todasMsgs[0].id.len == 0: return false
  let corpo = payloadMsgsLocal(chatAbertoId, MSGS_POR_PAGINA, todasMsgs[0].id)
  let p = corpo.split(SEP_GRUPO, 1)
  if p.len < 2: return false
  var velhas: seq[MsgUi]
  let comparar = min(todasMsgs.len, 100)   # repetidas só existem na borda (mesmo horário)
  for m in msgsDoCorpo(p[1]):
    var repetida = false
    for i in 0 ..< comparar:
      if mesmaMsg(todasMsgs[i], m):
        repetida = true
        break
    if not repetida: velhas.add m
  if velhas.len == 0 or velhas[^1].id.len == 0: return false
  let ancora = velhas[^1].id
  todasMsgs = velhas & todasMsgs
  reconstruirLista(0, ancora, false)
  anunciarMsgSelecionada()
  true

proc subirMensagens(): bool =
  let row = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
  if row > 0 or todasMsgs.len == 0: return false
  let ini = indiceTodas(idPrimeiraVisivel)
  if ini > 0:
    reconstruirLista(max(0, ini - JANELA_MSGS), todasMsgs[ini - 1].id, false)
    anunciarMsgSelecionada()
    return true
  if paginarLocal(): return true      # 1º: SQLite local (instantâneo)
  pedirMaisAntigas(1)                 # 2º: só se o banco local acabou, busca no servidor
  true

proc irParaMaisAntiga() =
  if todasMsgs.len == 0: return
  reconstruirLista(0, todasMsgs[0].id, false)
  anunciarMsgSelecionada()
  if not fimHistorico: pedirMaisAntigas(2)

proc irParaMaisRecente() =
  if linhaMsg.len == 0: return
  let r = linhaMsg.len - 1
  discard SendMessageW(hwndListMsg, LB_SETCURSEL, r.WPARAM, 0)
  atualizarBotaoReproduzir()
  if not leitorDeTelaAtivo(): falar(listaTexto(hwndListMsg, r))

proc limparEstadoChat*() =
  liberarLeituraLocal()    # chamado no fim do logout (EV_DESCONECTADO): o banco novo já existe
  ligacoesLidas = false
  msgIdAguardandoDownload = ""
  pararReproducao()
  pararMidiaChat()
  descartarVoz(false, false)
  sairModoEnvio(false)
  fecharSeletorMencoes(false)
  chatAbertoId = ""
  chatAbertoProprio = false
  meusContatos.clear()
  grupoParticipantesCache.clear()
  grupoAdminCache.clear()
  grupoParticipantesAberto.setLen(0)
  grupoSouAdminAberto = false
  grupoMetaAberto = MetaGrupoUI()
  grupoMetaCache.clear()
  mencoesAtivas.setLen(0)
  rascunhoMencoesPreEdicao.setLen(0)
  rascunhosMencoes.clear()
  mapaNomesContatosGlobal.clear()
  mapaNomesSalvos.clear()
  mapaLidFoneUi.clear()
  contatosSalvosLista.setLen(0)
  mapaNomesChatAberto.clear()
  comAvisos = false
  chatSoAdmin = false
  comPaiAberta = ""
  comAdmin = ""
  comCache.clear()
  limparFila()
  resetarHistorico()
  painelMsgAberto = false
  saidas.setLen(0)
  proxSaidasMeta.setLen(0)
  alvoCitMeta = ("", "", "", false)
  progMidia.clear()
  aguardandoAudioTranscricao.clear()
  transcricoesAutomaticas.clear()
  fecharJanelaStatus()
  statusVistos.clear()
  statusVistosCarregado = false
  itensStatus.setLen(0)
  gruposStatus.setLen(0)
  statusGruposVisiveis.setLen(0)
  ultimoErroStatusLista = ""
  statusSincronizadoUmaVez = false
  if hwndLblConv != 0: setWinText(hwndLblConv, nomesGuias()[ABA_CONVERSAS])
  definirRotuloBusca(rotuloBuscaAtual())
  ultimoPayloadMsgs = ""
  chatIds.setLen(0)
  chatNomes.setLen(0)
  chatLinhas.setLen(0)
  chatNaoLidas.setLen(0)
  chatProprio.setLen(0)
  chatUltimaMsg.setLen(0)
  chatUltimaDeMim.setLen(0)
  chatUltimoAck.setLen(0)
  chatUltimoAutor.setLen(0)
  chatUltimoT.setLen(0)
  chatUltimaDuracao.setLen(0)
  chatNomesNorm.setLen(0)
  chatTelefones.setLen(0)
  chatPerfis.setLen(0)
  chatVisiveis.setLen(0)
  listaConvIds.setLen(0)
  listaConvLinhas.setLen(0)
  buscaIds.setLen(0)
  discard SendMessageW(hwndTabs, TABM_DEF_SEL, 0, 0)
  marcarFiltro(FILTRO_TODAS)
  ultimaChaveLista = -1
  setWinText(hwndEditBusca, "")
  msgsAtuais.setLen(0)
  linhaMsg.setLen(0)
  linhasTela.setLen(0)
  esquecerTitulosVideo()
  discard SendMessageW(hwndListConv, LB_RESETCONTENT, 0, 0)
  listaAdicionar(hwndListConv, t("Carregando...", "Loading...", "Cargando..."))
  listaAviso(t("Carregando...", "Loading...", "Cargando..."))
  fixadasChat.setLen(0)
  atualizarFixadasUI()

proc alvosMsgs(): seq[MsgUi] =
  if selIds.len > 0:
    for m in todasMsgs:
      if marcada(m.id): result.add m
  else:
    let i = indiceMsgSelecionada()
    if i >= 0 and i < msgsAtuais.len and msgsAtuais[i].chave.len == 0: result.add msgsAtuais[i]

proc redesenharMarcas(i: int = -1) =
  ## Reescreve só as linhas cujo texto mudou: reescrever a linha selecionada faz o leitor de tela
  ## ler a mensagem de novo (ex.: ao tocar um áudio), então linha igual fica como está.
  let atual = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
  var mudou = false
  for k in 0 ..< msgsAtuais.len:
    if i < 0 or i == k:
      let r = linhaDaMsg(k)
      if r < 0: continue
      let novo = formatarLinhaCompleta(msgsAtuais[k])
      if r < linhasTela.len and linhasTela[r] == novo: continue
      if not mudou:
        mudou = true
        discard SendMessageW(hwndListMsg, WM_SETREDRAW, 0, 0)
      listaSubstituir(hwndListMsg, r, novo)
  if not mudou: return
  if atual >= 0: discard SendMessageW(hwndListMsg, LB_SETCURSEL, atual.WPARAM, 0)
  discard SendMessageW(hwndListMsg, WM_SETREDRAW, 1, 0)
  discard InvalidateRect(hwndListMsg, nil, TRUE)

proc redesenharMsgsPorId(ids: seq[string]) =
  ## Reescreve só as linhas das mensagens cujo estado (fixada/favoritada) mudou. Aceita o id da tela ou a
  ## chave (chaveMsg): o servidor pode mandar o id da fixada sem o sufixo _out/_in.
  for k in 0 ..< msgsAtuais.len:
    if msgsAtuais[k].id in ids or chaveMsg(msgsAtuais[k].id) in ids: redesenharMarcas(k)

proc aoComunidade*(payload: string) =
  ## Resposta do CMD_COMUNIDADE (chega pelo EV_FIXADAS com o prefixo "COM").
  let p = payload.split(SEP_GRUPO)
  if p.len < 4: return
  comCache[p[1]] = payload                                   # também para a tela Comunidade, se aberta
  versaoComunidade[p[1]] = versaoComunidade.getOrDefault(p[1], 0) + 1
  if p[1] != chatAbertoId or not chatSoAdmin: return
  carregarComunidade(payload, chatAbertoId)
  atualizarComunidadeUI()
  if comAdmin == "0": avisarSomenteLeitura()

proc aoFixadas*(payload: string) =
  ## EV_FIXADAS: lista real de fixadas da conversa (confirma ou corrige o estado otimista).
  if payload.startsWith("COM" & SEP_GRUPO):
    aoComunidade(payload)
    return
  var chat = ""
  let lista = lerFixadas(payload, chat)
  if chat.len == 0 or chat != chatAbertoId: return
  inc fixadasEventos
  var antes, depois, mudou: seq[string]   # chaves (chaveMsg): o mesmo id pode vir com ou sem _out/_in
  var novas: seq[MsgFixada]
  for f in fixadasChat: antes.add chaveMsg(f.id)
  for f in lista:
    let k = chaveMsg(f.id)
    depois.add k
    if k notin antes:
      novas.add f
      mudou.add k
  fixadasChat = lista
  atualizarFixadasUI()
  for k in antes:
    if k notin depois: mudou.add k
  if mudou.len > 0: redesenharMsgsPorId(mudou)
  # Fixada por outro aparelho (o celular) com a conversa aberta: avisa. Fixar aqui já entra na lista antes do evento.
  if fixadasEventos > 2 and novas.len > 0:
    falar(if novas.len == 1: t("Mensagem fixada. ", "Pinned message. ", "Mensaje fijado. ") & linhaFixada(novas[0])
          else: $novas.len & t(" mensagens fixadas.", " pinned messages.", " mensajes fijados."))

proc aoFavoritas*(payload: string) =
  ## EV_FAVORITAS: ids que falharam; desfaz o estado otimista e atualiza as linhas.
  aplicarResultadoFavoritar(payload)
  let f = payload.split(SEP_CAMPO, 1)
  if f.len == 2: redesenharMsgsPorId(f[1].split(','))

proc alternarModoSel() =
  if chatAbertoId.len == 0: return
  if modoSel:
    limparSel()
    redesenharMarcas()
    falar(t("Seleção cancelada.", "Selection canceled.", "Selección cancelada."))
  else:
    modoSel = true
    falar(t("Modo de seleção ativado. Pressione Espaço nas mensagens para selecionar.", "Selection mode on. Press Space on messages to select them.", "Modo de selección activado. Pulsa Espacio en los mensajes para seleccionar."))

proc marcarMsgFocada() =
  let i = indiceMsgSelecionada()
  if i < 0 or i >= msgsAtuais.len or msgsAtuais[i].id.len == 0: return
  modoSel = true
  let ficou = alternarMarca(msgsAtuais[i].id)
  redesenharMarcas(i)
  let n = selIds.len
  falar((if ficou: t("Selecionada, ", "Selected, ", "Seleccionada, ") else: t("Desmarcada, ", "Unselected, ", "Desmarcada, ")) & $n & (if n == 1: t(" item na fila", " item in the queue", " elemento en la cola") else: t(" itens na fila", " items in the queue", " elementos en la cola")))

proc apagarAlvos() =
  ## Delete: mostra "Apagar para mim" / "Apagar para todos" (só se todas forem suas) e executa na hora.
  let ms = alvosMsgs()
  if ms.len == 0: return
  # Conversa comigo mesmo: "para mim" já apaga de vez; "para todos" não faz sentido.
  let op = perguntarApagar(hwndPai, podeApagarParaTodos(ms) and not ehConversaPropria(chatAbertoId))
  if op == oaNenhuma:
    falar(t("Cancelado.", "Canceled.", "Cancelado."))
  elif apagarMsgs(hwndPai, chatAbertoId, ms, op == oaParaTodos):
    limparSel()
    atualizarFixadasUI()   # apagar a mensagem fixada tira a fixação (apagarMsgs já a tirou da lista)
    redesenharMarcas()
  discard SetFocus(hwndListMsg)

proc encaminharAlvos() =
  let ms = alvosMsgs()
  if ms.len > 0 and encaminharMsgs(hwndPai, hFonteChat, chatAbertoId, ms, chatIds, chatNomes):
    limparSel()
    redesenharMarcas()
  discard SetFocus(hwndListMsg)

proc trechoMsg(m: MsgUi): string =
  let t = m.texto.replace("\n", " ").strip()
  if t.len <= 40: return t
  var n = 40
  while n > 0 and (ord(t[n]) and 0xC0) == 0x80: dec n   # não corta no meio de um caractere UTF-8
  t[0 ..< n] & "..."

proc iniciarResposta(m: MsgUi) =
  if m.id.len == 0: return
  modoEnvio = meResponder
  alvoEnvioId = m.id
  # Conversa individual: o mesmo nome da lista de conversas (número formatado se não estiver salvo).
  let autorNome = if m.euMesmo: t("Você", "You", "Tú")
                  elif not ehGrupoId(chatAbertoId) and chatAbertoNome.len > 0: chatAbertoNome
                  else: formatarSeFone(m.remetente)
  let quem = if m.euMesmo: t("você", "you", "tú") else: semNumeroOculto(autorNome)
  alvoCitMeta = (
    autor: autorNome,
    texto: limparMencoesNoTexto(m.texto, mapaNomesChatAberto, meusContatos),
    tipo: (if msgEhVoz(m): "ptt" else: "chat"),
    eu: m.euMesmo
  )
  setWinText(hwndLblEdit, t("Respondendo a ", "Replying to ", "Respondiendo a ") & escaparTecla(quem & ": " & trechoMsg(m)))
  discard SetFocus(hwndEditMsg)
  falar(t("Respondendo a ", "Replying to ", "Respondiendo a ") & quem & t(". Digite a resposta e pressione Enter. Esc cancela.", ". Type the reply and press Enter. Esc cancels.", ". Escribe la respuesta y pulsa Enter. Esc cancela."))

proc iniciarEdicao(m: MsgUi) =
  if m.id.len == 0: return
  fecharSeletorMencoes(false)
  if modoEnvio != meEditar:
    rascunhoPreEdicao = getWinText(hwndEditMsg)
    rascunhoMencoesPreEdicao = mencoesAtivas
  mencoesAtivas.setLen(0)
  modoEnvio = meEditar
  alvoEnvioId = m.id
  setWinText(hwndLblEdit, t("Editando mensagem", "Editing message", "Editando mensaje"))
  definirTextoEditSilencioso(m.texto)
  discard SetFocus(hwndEditMsg)
  discard SendMessageW(hwndEditMsg, EM_SETSEL, 0, -1)
  falar(t("Editando mensagem. Altere o texto e pressione Enter. Esc cancela.", "Editing message. Change the text and press Enter. Esc cancels.", "Editando mensaje. Cambia el texto y pulsa Enter. Esc cancela."))

proc responderEmParticular(m: MsgUi) =
  ## Abre a conversa particular com o autor já respondendo à mensagem do grupo, como no celular:
  ## a resposta sai com a mensagem do grupo citada.
  let grupo = chatAbertoId
  let quem = semNumeroOculto(formatarSeFone(m.remetente))
  let meta = (autor: formatarSeFone(m.remetente),
              texto: limparMencoesNoTexto(m.texto, mapaNomesChatAberto, meusContatos),
              tipo: (if msgEhVoz(m): "ptt" else: "chat"), eu: false)
  if not abrirConversaDoAutor(m): return
  modoEnvio = meResponder
  alvoEnvioId = m.id
  alvoOrigemChat = grupo
  alvoCitMeta = meta
  setWinText(hwndLblEdit, t("Respondendo em particular a ", "Replying privately to ", "Respondiendo en privado a ") & escaparTecla(quem & ": " & trechoMsg(m)))
  discard SetFocus(hwndEditMsg)
  falar(t("Respondendo em particular a ", "Replying privately to ", "Respondiendo en privado a ") & quem &
        t(". Digite a resposta e pressione Enter. Esc cancela.", ". Type the reply and press Enter. Esc cancels.", ". Escribe la respuesta y pulsa Enter. Esc cancela."))

proc abrirLinkDaMensagem(m: MsgUi, forcarPergunta: bool = false) =
  ## Enter, duplo clique ou menu: abre o link da mensagem no navegador padrão do Windows. A lista de mensagens é
  ## a mesma em qualquer conversa (particular, grupo, comunidade, avisos), então isto vale para todas.
  ## Regras em linkregras.nim; aviso, botões e escolha entre vários links em msgmenu.abrirLinksDaMensagem.
  if qtdLinksMsg(m) == 0: return
  discard abrirLinksDaMensagem(hwndPai, m.texto, forcarPergunta)
  discard SetFocus(hwndListMsg)   # o diálogo devolve o foco à janela; a lista de mensagens segue de onde estava

proc visualizarMidia(m: MsgUi) =
  if not msgEhImagemVideo(m) or m.id.len == 0: return
  falar(t("Preparando a prévia da mídia.", "Preparing the media preview.", "Preparando la vista previa del archivo."), false)
  enviarComando(CMD_SALVAR_MIDIA, m.id & SEP_CAMPO & "\x02PREVIEW\x02")

proc atualizarReacaoNaListaUi(msgId, reacoesNovas: string, anunciarLista: bool = false) =
  for m in todasMsgs.mitems:
    if m.id == msgId:
      m.reacoes = reacoesNovas
      break
  for i in 0 ..< msgsAtuais.len:
    if msgsAtuais[i].id != msgId: continue
    if msgsAtuais[i].reacoes == reacoesNovas: return
    msgsAtuais[i].reacoes = reacoesNovas
    let r = linhaDaMsg(i)
    if r >= 0:
      substituirLinha(r, formatarLinhaCompleta(msgsAtuais[i]))
      if anunciarLista and GetFocus() == hwndListMsg and indiceMsgSelecionada() == i:
        notifyWinEvent(EVENT_OBJECT_NAMECHANGE, hwndListMsg, OBJID_CLIENT, int32(r + 1))
    break

proc aoReacaoMsgAtualizada*(payload: string) =
  let f = payload.split(SEP_CAMPO, 2)
  if f.len < 3 or f[0] != chatAbertoId or f[1].len == 0: return
  atualizarReacaoNaListaUi(f[1], f[2], anunciarLista = true)

proc reagirMsgSelecionadaCom(emoji: string) =
  let idx = indiceMsgSelecionada()
  if idx < 0 or idx >= msgsAtuais.len:
    falar(t("Selecione uma mensagem para reagir.", "Select a message to react.", "Selecciona un mensaje para reaccionar."))
    return
  let m = msgsAtuais[idx]
  if ehApagada(m) or m.id.startsWith("lzstreact_"):
    falar(t("Não é possível reagir a esta mensagem.", "You can't react to this message.", "No puedes reaccionar a este mensaje."))
    return
  if m.id.len == 0:
    falar(t("Aguarde o envio da mensagem antes de reagir.", "Wait until the message is sent before reacting.", "Espera a que se envíe el mensaje antes de reaccionar."))
    return
  let alt = alternarReacaoMsg(m.reacoes, emoji)
  atualizarReacaoNaListaUi(m.id, alt.nova, anunciarLista = false)
  reagirMsg(chatAbertoId, m.id, alt.emojiFinal, anunciarPadrao = false)
  falar(if alt.removida: t("Reação removida.", "Reaction removed.", "Reacción quitada.") else: alt.emojiFinal)

proc lerTextoCompleto(m: MsgUi) =
  ## Enter numa mensagem de texto (ou "Ler texto completo" no menu): abre o texto só de leitura para ler
  ## com calma, selecionar e copiar. Na mensagem de voz transcrita, abre a transcrição.
  let texto = textoCopiavel(m)
  if texto.len == 0: return
  let autor = if m.euMesmo: t("Você", "You", "Tú") elif m.remetente.len > 0: m.remetente else: chatAbertoNome
  let tipo = if msgEhVoz(m): t("Transcrição da mensagem de ", "Transcript of the message from ", "Transcripción del mensaje de ")
             else: t("Mensagem de ", "Message from ", "Mensaje de ")
  mostrarTextoMensagem(hwndPai, tipo & autor & (if m.hora.len > 0: ", " & m.hora else: ""), texto)
  discard SetFocus(hwndListMsg)

proc conversarComContatoDaMsg(m: MsgUi): bool   # em chatview_acoes.inc
proc adicionarContatoDaMsg(m: MsgUi)            # em chatview_acoes.inc
proc contatosDaMsgSalvos(m: MsgUi): bool        # em chatview_acoes.inc
proc irParaMsgRespondida(m: MsgUi)              # em chatview_acoes.inc

proc tentarReenviarFalha(m: MsgUi) =
  ## "Tentar novamente": refaz o envio que falhou de vez (chave local, ack ACK_FALHA).
  var k = -1
  for i in 0 ..< saidas.len:
    if saidas[i].chave == m.chave:
      k = i
      break
  if k < 0 or saidas[k].ack != ACK_FALHA: return
  let cmd = saidas[k].cmd
  let payload = saidas[k].payload
  saidas.delete(k)
  refrescarLocais()
  enviarComando(cmd, payload)

proc abrirMenuMensagem() =
  ## Tecla Aplicação: opções iguais ao WhatsApp (regras em msgmenu.acoesDisponiveis).
  let alvos = alvosMsgs()
  if alvos.len == 0: return
  let grupo = ehGrupoId(chatAbertoId)
  var emoji = ""
  soAcoesDeCanal = chatAbertoId.endsWith("@newsletter")
  let acao = escolherAcaoMsg(hwndPai, alvos, grupo, emoji,
                             contatoSalvo = alvos.len == 1 and msgEhContato(alvos[0]) and contatosDaMsgSalvos(alvos[0]))
  case acao
  of amDados: mostrarDadosMsg(hwndPai, alvos[0], grupo, meusContatos, mapaNomesChatAberto)
  of amResponder: iniciarResposta(alvos[0])
  of amResponderPrivado: responderEmParticular(alvos[0])
  of amIrRespondida:
    discard SetFocus(hwndListMsg)
    irParaMsgRespondida(alvos[0])
  of amAbrirConversa: discard abrirConversaDoAutor(alvos[0])
  of amAbrirLink: abrirLinkDaMensagem(alvos[0])
  of amConfirmarLinks:
    discard definirConfirmarAbertura(true)
    falar(t("Vou voltar a perguntar antes de abrir links.", "I'll ask again before opening links.", "Volveré a preguntar antes de abrir enlaces."))
  of amLerTexto: lerTextoCompleto(alvos[0])
  of amCopiar:
    if copiarMsgs(hwndPai, alvos) and selIds.len > 0:
      limparSel()
      redesenharMarcas()
  of amReagir:
    if emoji.len == 0:
      let cur = minhaReacaoNaMsg(alvos[0].reacoes)
      if cur.len > 0: reagirMsgSelecionadaCom("")
      else: reagirMsg(chatAbertoId, alvos[0].id, "")
    else:
      reagirMsgSelecionadaCom(emoji)
  of amEncaminhar: encaminharAlvos()
  of amFixar:
    fixarMsg(hwndPai, chatAbertoId, alvos[0])
    atualizarFixadasUI()
    redesenharMsgsPorId(@[alvos[0].id])
  of amFavoritar:
    favoritarMsgs(chatAbertoId, alvos)
    if selIds.len > 0:
      limparSel()
      redesenharMarcas()
    else:
      redesenharMsgsPorId(@[alvos[0].id])
  of amEditar: iniciarEdicao(alvos[0])
  of amVisualizar: visualizarMidia(alvos[0])
  of amConversarContato:
    if not conversarComContatoDaMsg(alvos[0]): discard SetFocus(hwndListMsg)
  of amAdicionarContato: adicionarContatoDaMsg(alvos[0])
  of amAbrirEnquete: abrirEnquete(alvos[0].id, chatAbertoId)
  of amTranscrever: transcreverMensagemSelecionada()
  of amSalvar: salvarMidia(alvos[0])
  of amDenunciar: discard denunciarMsg(hwndPai, chatAbertoId, alvos[0])
  of amApagar: apagarAlvos()
  of amTentarNovamente: tentarReenviarFalha(alvos[0])
  of amNenhuma: discard
  if acao in {amAdicionarContato, amDados, amConfirmarLinks, amCopiar, amLerTexto, amReagir, amFixar, amFavoritar, amVisualizar, amTranscrever, amSalvar, amDenunciar, amNenhuma}:
    discard SetFocus(hwndListMsg)

# --- Enquetes: a janela fica em ui/enquete.nim; aqui só se liga aos eventos do núcleo ---------------

proc aoEnquete*(json: string) =
  ## EV_ENQUETE: abre a janela pedida ou atualiza a que está aberta (falando o que mudou).
  receberEnquete(hwndPai, json)

proc aoVotoEnquete*(msgId: string) =
  ## EV_ENQUETE_VOTO: chegou um voto; só a enquete aberta na janela pede os dados de novo.
  votoNaEnquete(msgId)

# --- Canal aberto como conversa: as postagens na lista de mensagens, como num contato ---------------

var canalPrimeiraCarga = false

proc limparCampoCanal(s: string): string =
  s.multiReplace(($SEP_GRUPO, " "), ($SEP_REG, " "), ($SEP_CAMPO, " "))

proc payloadDoCanal(canal: string): string =
  ## Mesmo formato que o núcleo manda em EV_MSGS: a mais antiga primeiro.
  let k = canalPorId(canal)
  let nome = if k >= 0: canaisLista[k].nome else: t("Canal", "Channel", "Canal")
  let itens = atualizacoesCanal.getOrDefault(canal, @[])
  var regs: seq[string]
  for i in countdown(itens.high, 0):
    let a = itens[i]
    var texto = textoAtualizacaoCurta(a.tipo, a.texto, a.arquivo)
    if a.visualizacoes > 0:
      texto &= ". " & (if a.visualizacoes == 1: t("1 visualização", "1 view", "1 visualización")
                       else: numeroFalado(a.visualizacoes) & t(" visualizações", " views", " visualizaciones"))
    var reac: seq[string]
    let meu = minhaReacaoCanal.getOrDefault(canal & "/" & $a.serverId, "")
    for r in a.reacoes: reac.add r.emoji & ":" & $r.quantos & ":" & (if r.emoji == meu: "1" else: "0")
    let f = @[$a.serverId, "0", limparCampoCanal(nome), limparCampoCanal(texto), "", "0", "", "", "",
              "", "", "", "", "", "", "", reac.join("|")]
    regs.add f.join($SEP_CAMPO)
  canal & $SEP_GRUPO & regs.join($SEP_REG)

proc mostrarAtualizacoesDoCanalAberto() =
  ## EV_CANAL_ATUALIZACOES do canal aberto: preenche a lista de mensagens.
  let canal = chatAbertoId
  if not canal.endsWith("@newsletter"): return
  let erro = erroAtualizacoesCanal.getOrDefault(canal, "")
  if atualizacoesCanal.getOrDefault(canal, @[]).len == 0:
    listaAviso(if erro.len > 0: t("Não foi possível carregar as postagens. ", "Could not load the posts. ",
                                  "No se pudieron cargar las publicaciones. ") & erro
               else: t("Nenhuma postagem neste canal.", "No posts in this channel.", "Ninguna publicación en este canal."))
    return
  preencherMsgs(payloadDoCanal(canal))
  if canalPrimeiraCarga:
    canalPrimeiraCarga = false
    irParaUltimaMensagem()

proc abrirCanalComoConversa(ix: int) =
  ## Enter num canal: abre como uma conversa (postagens na lista, a mais nova embaixo). Sem campo de
  ## escrever. Tecla Aplicação numa postagem: copiar, abrir link e reagir. Mais opções: dados do canal.
  if ix < 0 or ix >= canaisLista.len: return
  let c = canaisLista[ix]
  if chatAbertoId.len > 0 and not chatAbertoId.endsWith("@newsletter"):
    enviarComando(CMD_FECHAR_CHAT)   # o núcleo deixa de marcar como lidas as mensagens da conversa anterior
  sairModoEnvio(false)
  fecharSeletorMencoes(false)
  if chatAbertoId.len > 0 and not chatAbertoId.endsWith("@newsletter"):
    rascunhos[chatAbertoId] = getWinText(hwndEditMsg)
  mencoesAtivas.setLen(0)
  msgIdAguardandoDownload = ""
  pararReproducao()
  pararMidiaChat()
  descartarVoz(false, false)
  resetarHistorico()
  chatAbertoId = c.id
  chatAbertoNome = c.nome
  chatAbertoPerfil = ""
  comNomeAberta = ""
  comAvisos = false
  comPaiAberta = ""
  chatSoAdmin = true          # canal: só leitura aqui
  comAdmin = "0"
  comAvisouLeitura = true     # sem o aviso de "só admins enviam"
  comMapa.setLen(0)
  comIds.setLen(0)
  comNomes.setLen(0)
  comPart.setLen(0)
  comPedido.setLen(0)
  fixadasChat.setLen(0)
  fixadasEventos = 0
  atualizarFixadasUI()
  msgsAtuais.setLen(0)
  linhaMsg.setLen(0)
  ultimoPayloadMsgs = ""
  msgPrimeiraCarga = true
  aguardaPrimeiroPayload = true
  definirTextoEditSilencioso("")
  grupoParticipantesAberto.setLen(0)
  grupoSouAdminAberto = false
  grupoMetaAberto = MetaGrupoUI()
  canalPrimeiraCarga = true
  if atualizacoesCanal.getOrDefault(c.id, @[]).len > 0: mostrarAtualizacoesDoCanalAberto()
  else: listaAviso(t("Carregando...", "Loading...", "Cargando..."))
  mostrarPainelMsg(true)
  atualizarBotaoReproduzir()
  itemLigacao = 0
  chatAbertoProprio = false
  statusContatoAberto = ""
  digitandoAberto = ""
  atualizarTextoCabecalho()
  atualizarComunidadeUI()
  enviarComando(CMD_CANAL_ATUALIZACOES, c.id)
  irParaUltimaMensagem()
