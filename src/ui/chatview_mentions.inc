## Part of chatview.nim (used with `include`: same module and same variables).
## Mentions: the list that opens when "@" is typed and the names shown in messages.

proc definirTextoEditSilencioso(texto: string, cursorByte: int = -1) =
  ## Atualiza o texto e o cursor de `hwndEditMsg` sem disparar reabertura acidental do seletor de `@`.
  ignorarMudancaEdit = true
  try:
    setWinText(hwndEditMsg, texto)
    let posU16 = if cursorByte >= 0: byteUtf8ParaUtf16(texto, cursorByte) else: byteUtf8ParaUtf16(texto, texto.len)
    discard SendMessageW(hwndEditMsg, EM_SETSEL, posU16.WPARAM, posU16.LPARAM)
  finally:
    ignorarMudancaEdit = false
  sincronizarBotaoEnviar()

proc fecharSeletorMencoes*(anunciar: bool = false) =
  let estavaAberto = mencoesAberto
  mencoesAberto = false
  mencaoEncadeada = false
  mencaoInicioByte = -1
  mencaoCursorByte = -1
  indiceMencao = 0
  ultimoAnunciadoMencao = ""
  candidatosMencao.setLen(0)
  if hwndListMencoes != 0:
    discard SendMessageW(hwndListMencoes, LB_RESETCONTENT, 0, 0)
    discard ShowWindow(hwndListMencoes, SW_HIDE)
    discard EnableWindow(hwndListMencoes, FALSE)
  if anunciar and estavaAberto:
    falar(t("Menção cancelada.", "Mention canceled.", "Mención cancelada."))

proc atualizarListaMencoesUI(abrirVisivel: bool) =
  if hwndListMencoes == 0: return
  discard SendMessageW(hwndListMencoes, WM_SETREDRAW, 0, 0)
  try:
    discard SendMessageW(hwndListMencoes, LB_RESETCONTENT, 0, 0)
    for c in candidatosMencao:
      let rot = if c.jid == JID_MENTION_ALL: "@" & c.nomeExibicao & t(" (todos do grupo)", " (everyone in the group)", " (todos del grupo)")
                else: c.nomeExibicao
      listaAdicionar(hwndListMencoes, rot)
    if candidatosMencao.len > 0:
      if indiceMencao < 0 or indiceMencao >= candidatosMencao.len: indiceMencao = 0
      discard SendMessageW(hwndListMencoes, LB_SETCURSEL, indiceMencao.WPARAM, 0)
  finally:
    discard SendMessageW(hwndListMencoes, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hwndListMencoes, nil, TRUE)
  mencoesAberto = abrirVisivel and candidatosMencao.len > 0
  if ultimoLayoutW > 0: layoutChat(ultimoLayoutW, ultimoLayoutH)

proc digitosDoParticipante(p: ParticipanteGrupo): string =
  ## Telefone real (só dígitos) do participante: do jid, do número que veio do servidor ou do mapa @lid -> fone.
  ## "" quando não se sabe: os dígitos de um @lid nunca são tratados como telefone.
  let ehLid = p.jid.endsWith("@lid")
  result = if ehLid: "" else: extrairNumeroJid(p.jid)
  if result.len < 8 and not ehLid and p.numero.allCharsInSet(Digits): result = p.numero
  if result.len < 8: result = lidPhones.getOrDefault(normalizarJidContato(p.jid))
  if result.len < 8: result = ""

proc reconstruirMapaNomesChatAberto() =
  mapaNomesChatAberto = knownNames
  for p in grupoParticipantesAberto:
    # Menção de quem não está salvo, como o remetente no grupo: "~Perfil número" (nomecontato.nim).
    var pp = p
    let push = if ehNumeroOculto(p.pushname): "" else: p.pushname
    let nm = nomeParaMostrar(identidade(p.nome, push, digitosDoParticipante(p)))
    pp.nomeExibicao = if nm.len > 0: nm else: nomeParaMostrar(p.nomeExibicao)
    registrarParticipanteNoMapa(mapaNomesChatAberto, pp)
  for m in todasMsgs:
    preencherMapaNomesSerializado(mapaNomesChatAberto, m.mencoesNomes, atual = true)
  # @lid com telefone conhecido: menção "@<lid>" (também em mensagens antigas) mostra o nome salvo ou, como no
  # WhatsApp, o telefone real formatado; nunca os dígitos do @lid, o nome público ou o número mascarado gravados.
  for lid, fone in lidPhones:
    if fone.len < 8: continue
    var nome = findName(savedNames, fone & "@c.us")
    if nome.len == 0: nome = findName(savedNames, lid)
    let foneFmt = formatarFoneLimpo(fone)
    # "~perfil telefone" já conhecido vale (o WhatsApp mostra os dois), pelo @lid ou pelo telefone: o
    # participante fica no mapa pelo telefone, e gravar só o número no @lid apagava o perfil da menção.
    if nome.len == 0:
      for chave in [lid, fone & "@c.us"]:
        let atual = findName(mapaNomesChatAberto, chave)
        let id = lerNome(atual)
        if id.salvo.len == 0 and id.perfil.len > 0 and id.fone == foneFmt:
          nome = atual
          break
    if nome.len == 0 and lerNome(findName(mapaNomesChatAberto, lid)).fone == foneFmt: continue
    adicionarMapaNomes(mapaNomesChatAberto, lid, if nome.len > 0: nome else: foneFmt)

proc confirmarMencaoSelecionada(encadear: bool) =
  if not mencoesAberto or indiceMencao < 0 or indiceMencao >= candidatosMencao.len: return
  let escolhido = candidatosMencao[indiceMencao]
  let textoAtual = getWinText(hwndEditMsg)
  var iniByte = mencaoInicioByte
  var fimByte = mencaoCursorByte
  if iniByte < 0 or fimByte < iniByte or fimByte > textoAtual.len:
    var selIni, selFim: DWORD
    discard SendMessageW(hwndEditMsg, EM_GETSEL, cast[WPARAM](selIni.addr), cast[LPARAM](selFim.addr))
    let cur = utf16ParaByteUtf8(textoAtual, selFim.int)
    iniByte = cur
    fimByte = cur
  let rotComEspaco = registrarMencao(mencoesAtivas, escolhido)
  let resSub = substituirTrechoMencao(textoAtual, iniByte, fimByte, rotComEspaco)
  definirTextoEditSilencioso(resSub.novoTexto, resSub.novoCursor)

  if encadear and escolhido.jid != JID_MENTION_ALL:
    let restantes = filtrarCandidatos(
      grupoParticipantesAberto, "", mencoesAtivas, meusContatos, grupoSouAdminAberto
    )
    if restantes.len > 0:
      candidatosMencao = restantes
      indiceMencao = 0
      mencaoEncadeada = true
      mencaoInicioByte = resSub.novoCursor
      mencaoCursorByte = resSub.novoCursor
      atualizarListaMencoesUI(true)
      ultimoAnunciadoMencao = candidatosMencao[0].nomeExibicao
      falar(ultimoAnunciadoMencao)
      return
  fecharSeletorMencoes(false)
  if encadear and escolhido.jid != JID_MENTION_ALL:
    falar(t("Todos mencionados.", "Everyone mentioned.", "Todos mencionados."))
  else:
    falar(escolhido.nomeExibicao)

proc navegarSeletorMencoes(delta: int) =
  if not mencoesAberto or candidatosMencao.len == 0: return
  let n = candidatosMencao.len
  indiceMencao = (indiceMencao + delta + n) mod n
  discard SendMessageW(hwndListMencoes, LB_SETCURSEL, indiceMencao.WPARAM, 0)
  falar(candidatosMencao[indiceMencao].nomeExibicao & ", " & $(indiceMencao + 1) & t(" de ", " of ", " de ") & $n)
