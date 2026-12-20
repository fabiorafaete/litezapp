## List of suggestions that opens with `@` in the message field.

import winim/lean
import std/[strutils, tables]
import accessibility, winutil, mentions, saved_contacts, i18n
import composer_preview, chat_layout, chat_windows, group_state, mention_state, open_chat_state
from phone_numbers import formatarFoneLimpo

proc setEditTextSilently*(texto: string, cursorByte: int = -1) =
  ## Atualiza o texto e o cursor de `hwndEditMessage` sem disparar reabertura acidental do seletor de `@`.
  ignoreEditChange = true
  let texto = comQuebras(texto)   # without CR LF the field shows the whole text in one line
  try:
    setWinText(hwndEditMessage, texto)
    let posU16 = if cursorByte >= 0: byteUtf8ParaUtf16(texto, cursorByte) else: byteUtf8ParaUtf16(texto, texto.len)
    discard SendMessageW(hwndEditMessage, EM_SETSEL, posU16.WPARAM, posU16.LPARAM)
  finally:
    ignoreEditChange = false
  syncSendButton()
  scheduleLinkPreview()      # a draft may have a link, and the chat before may have left its preview

proc refreshMentionList*(abrirVisivel: bool) =
  if hwndMentionList == 0: return
  discard SendMessageW(hwndMentionList, WM_SETREDRAW, 0, 0)
  try:
    discard SendMessageW(hwndMentionList, LB_RESETCONTENT, 0, 0)
    for c in mentionCandidates:
      let rot = if c.jid == JID_MENTION_ALL: "@" & c.nomeExibicao & t(" (todos do grupo)", " (everyone in the group)", " (todos del grupo)")
                else: c.nomeExibicao
      listaAdicionar(hwndMentionList, rot)
    if mentionCandidates.len > 0:
      if mentionIndex < 0 or mentionIndex >= mentionCandidates.len: mentionIndex = 0
      discard SendMessageW(hwndMentionList, LB_SETCURSEL, mentionIndex.WPARAM, 0)
  finally:
    discard SendMessageW(hwndMentionList, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hwndMentionList, nil, TRUE)
  mentionPickerOpen = abrirVisivel and mentionCandidates.len > 0
  if lastLayoutW > 0: layoutChatScreen(lastLayoutW, lastLayoutH)

proc memberDigits*(p: ParticipanteGrupo): string =
  ## Telefone real (só dígitos) do participante: do jid, do número que veio do servidor ou do mapa @lid -> fone.
  ## "" quando não se sabe: os dígitos de um @lid nunca são tratados como telefone.
  let ehLid = p.jid.endsWith("@lid")
  result = if ehLid: "" else: extrairNumeroJid(p.jid)
  if result.len < 8 and not ehLid and p.numero.allCharsInSet(Digits): result = p.numero
  if result.len < 8: result = lidPhones.getOrDefault(normalizarJidContato(p.jid))
  if result.len < 8: result = ""

proc rebuildOpenChatNames*() =
  openChatNames = knownNames
  for p in openGroupMembers:
    # Menção de quem não está salvo, como o remetente no grupo: "~Perfil número" (contact_display.nim).
    var pp = p
    let push = if ehNumeroOculto(p.pushname): "" else: p.pushname
    let nm = nomeParaMostrar(identidade(p.nome, push, memberDigits(p)))
    pp.nomeExibicao = if nm.len > 0: nm else: nomeParaMostrar(p.nomeExibicao)
    registrarParticipanteNoMapa(openChatNames, pp)
  for m in loadedMessages:
    preencherMapaNomesSerializado(openChatNames, m.mencoesNomes, atual = true)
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
        let atual = findName(openChatNames, chave)
        let id = lerNome(atual)
        if id.salvo.len == 0 and id.perfil.len > 0 and id.fone == foneFmt:
          nome = atual
          break
    if nome.len == 0 and lerNome(findName(openChatNames, lid)).fone == foneFmt: continue
    adicionarMapaNomes(openChatNames, lid, if nome.len > 0: nome else: foneFmt)

proc confirmSelectedMention*(encadear: bool) =
  if not mentionPickerOpen or mentionIndex < 0 or mentionIndex >= mentionCandidates.len: return
  let escolhido = mentionCandidates[mentionIndex]
  let textoAtual = getWinText(hwndEditMessage)
  var iniByte = mentionStartByte
  var fimByte = mentionCursorByte
  if iniByte < 0 or fimByte < iniByte or fimByte > textoAtual.len:
    var selIni, selFim: DWORD
    discard SendMessageW(hwndEditMessage, EM_GETSEL, cast[WPARAM](selIni.addr), cast[LPARAM](selFim.addr))
    let cur = utf16ParaByteUtf8(textoAtual, selFim.int)
    iniByte = cur
    fimByte = cur
  let rotComEspaco = registrarMencao(activeMentions, escolhido)
  let resSub = substituirTrechoMencao(textoAtual, iniByte, fimByte, rotComEspaco)
  setEditTextSilently(resSub.novoTexto, resSub.novoCursor)

  if encadear and escolhido.jid != JID_MENTION_ALL:
    let restantes = filtrarCandidatos(
      openGroupMembers, "", activeMentions, myContacts, openGroupIAmAdmin
    )
    if restantes.len > 0:
      mentionCandidates = restantes
      mentionIndex = 0
      chainedMention = true
      mentionStartByte = resSub.novoCursor
      mentionCursorByte = resSub.novoCursor
      refreshMentionList(true)
      lastAnnouncedMention = mentionCandidates[0].nomeExibicao
      falar(lastAnnouncedMention)
      return
  closeMentionPicker(false)
  if encadear and escolhido.jid != JID_MENTION_ALL:
    falar(t("Todos mencionados.", "Everyone mentioned.", "Todos mencionados."))
  else:
    falar(escolhido.nomeExibicao)

proc moveInMentionPicker*(delta: int) =
  if not mentionPickerOpen or mentionCandidates.len == 0: return
  let n = mentionCandidates.len
  mentionIndex = (mentionIndex + delta + n) mod n
  discard SendMessageW(hwndMentionList, LB_SETCURSEL, mentionIndex.WPARAM, 0)
  falar(mentionCandidates[mentionIndex].nomeExibicao & ", " & $(mentionIndex + 1) & t(" de ", " of ", " de ") & $n)
