## Part of chatview.nim (`include`: same module, same variables and same order).
## The message list: its rows, the pages of older messages and the selection.

proc chaveProgresso(id: string): string =
  ## "local:N" (envio ainda sem mensagem real) ou só o hash do id (o mesmo com _out/_in, @lid ou @c.us).
  if id.startsWith("local:"): id else: idBaseMsg(id)

proc textoProgressoMsg(m: MsgUi): string =
  ## Texto de envio/download em andamento ("" se não há).
  if m.chave.len > 0 and progMidia.hasKey(m.chave): return progMidia[m.chave]
  if m.id.len > 0: return progMidia.getOrDefault(chaveProgresso(m.id))

proc formatarLinhaCompleta(m: MsgUi): string =
  ## Text of the row, with what this screen knows about the message (rules in chat_message.nim).
  let state = RowState(group: ehGrupoId(chatAbertoId), channel: chatAbertoId.endsWith("@newsletter"),
    chatName: chatAbertoNome, selected: marcada(m.id), pinned: estaFixada(m.id), starred: estaFavoritada(m.id),
    playing: m.id.len > 0 and (midiaAguardandoId == m.id or
             (midiaMsgId == m.id and midiaCarregada() and not midiaPausada())),
    progress: textoProgressoMsg(m))
  messageRowText(m, state, mapaNomesChatAberto, meusContatos)

proc listaSubstituir(lista: HWND, i: int, texto: string) =
  discard SendMessageW(lista, LB_DELETESTRING, i.WPARAM, 0)
  var w = utf8ToWchar(texto)
  discard SendMessageW(lista, LB_INSERTSTRING, i.WPARAM, cast[LPARAM](w[0].addr))
  if lista == hwndListMsg and i >= 0 and i < linhasTela.len: linhasTela[i] = texto

var heldRows: seq[string]   ## messages whose row has a newer text, waiting for the selection or the focus to leave it

proc holdRow(r: int): bool =
  ## Windows has no way to change the text of a list row: it is removed and inserted again. On the selected row the
  ## screen reader takes it for a new item and reads the whole message. While the person is on the row of something
  ## that plays or downloads, the row waits; what changed is spoken by announcePlayback().
  if r < 0 or r >= linhaMsg.len or linhaMsg[r] >= msgsAtuais.len: return false
  if GetFocus() != hwndListMsg or SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int != r: return false
  let m = msgsAtuais[linhaMsg[r]]
  if posicaoBotaoVideo(r) < 0 and not msgEhReproduzivel(m) and not msgEhMidiaMpv(m): return false
  if m.id.len == 0: return false
  if m.id notin heldRows: heldRows.add m.id
  true

proc indiceTodas(id: string): int =
  for i in 0 ..< todasMsgs.len:
    if todasMsgs[i].id == id: return i
  -1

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
      if n != linhas[i].len or not sameMessage(msgsAtuais[i], todasMsgs[ini + i]):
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
          if txt != linhasTela[r] and not holdRow(r): listaSubstituir(hwndListMsg, r, txt)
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

proc msgsLocais(): seq[MsgUi] =
  for s in saidas:
    if s.chat == chatAbertoId:
      result.add MsgUi(chave: s.chave, remetente: t("Você", "You", "Tú"), texto: s.rotulo, euMesmo: true,
                       ehAudio: kindFromLabel(s.rotulo) == "ptt", ack: s.ack,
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

  var novas = parseMessages(p[1], mapaNomesChatAberto)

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
        if sameMessage(todasMsgs[i], novas[0]):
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

proc updateMediaRow(r: int, text: string) =
  ## New text for a row that plays or downloads, without making the screen reader read the message again.
  if r < linhasTela.len and linhasTela[r] == text: return
  if not holdRow(r): substituirLinha(r, text)

proc releaseHeldRows() =
  ## The selection or the focus left: the rows that waited get their text.
  if heldRows.len == 0: return
  let ids = heldRows
  heldRows.setLen(0)
  for r in 0 ..< min(linhaMsg.len, linhasTela.len):
    if linhaMsg[r] >= msgsAtuais.len: break
    let m = msgsAtuais[linhaMsg[r]]
    if m.id notin ids: continue
    let k = posicaoBotaoVideo(r)
    let videos = if k >= 0: videosDaMsg(m) else: @[]
    if k < 0: updateMediaRow(r, formatarLinhaCompleta(m))
    elif k < videos.len: updateMediaRow(r, rotuloVideo(m, videos[k]))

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
  for m in parseMessages(p[1], mapaNomesChatAberto):
    var repetida = false
    for i in 0 ..< comparar:
      if sameMessage(todasMsgs[i], m):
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
