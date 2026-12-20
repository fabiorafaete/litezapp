## Header of the open chat: name, presence, who is typing and group members.

import winim/lean
import std/[strutils, tables]
import accessibility, winutil, wppapi, message_popup, call_screen_window, mentions, group_rules, meta_ai_rules,
  community_rules, saved_contacts, i18n, shortcut_names, shortcut_rules
import chat_access, chat_layout, chat_windows, group_state, mention_picker, mention_state, message_rows,
  open_chat_state, message_typing
from calls import TEXTO_PROPRIO_NUMERO
from phone_numbers import formatarFoneLimpo

var
  currentHeaderHint = ""          ## dica que o botão do nome já mostra

proc callFromChat*(video: bool) =
  ## Control L (voz) e Control Shift L (vídeo), ou o menu do botão Ligar.
  if openChatId.len == 0:
    falar(t("Abra uma conversa primeiro.", "Open a chat first.", "Abre un chat primero."))
    return
  if communityNotices:
    falar(t("Comunidades não têm ligação.", "Communities don't have calls.", "Las comunidades no tienen llamadas."))
    return
  if ehRoboWhatsApp(openChatId):
    falar(t("A Meta IA não recebe ligações.", "Meta AI doesn't take calls.", "La IA de Meta no recibe llamadas."))
    return
  if isOwnChat(openChatId):
    openChatIsOwn = true
    falar(TEXTO_PROPRIO_NUMERO)
    return
  solicitarLigacao(openChatId, openChatName, video)

proc openCallMenu*() =
  ## Botão "Ligar" do cabeçalho: menu com chamada de voz e de vídeo (os atalhos Ctrl+L e Ctrl+Shift+L continuam).
  if openChatId.len == 0 or openChatId.endsWith("@newsletter"): return
  let hMenu = CreatePopupMenu()
  discard AppendMenuW(hMenu, MF_STRING, 1, t("Chamada de voz", "Voice call", "Llamada de voz") & menuKeys(saVoiceCall))
  discard AppendMenuW(hMenu, MF_STRING, 2, t("Chamada de vídeo", "Video call", "Videollamada") & menuKeys(saVideoCall))
  falar(t("Ligar.", "Call.", "Llamar."))
  let cmd = mostrarPopup(hwndChatParent, hMenu, hwndBtnCall, semVolta = true)
  discard DestroyMenu(hMenu)
  if cmd == 1 or cmd == 2: callFromChat(cmd == 2)
  elif IsWindowVisible(hwndBtnCall) != 0: discard SetFocus(hwndBtnCall)


proc refreshOpenChatIsOwn*() =
  if openChatId.len == 0: return
  openChatIsOwn = isOwnChat(openChatId)

proc memberForUi*(p: ParticipanteGrupo): ParticipanteGrupoUI =
  ## Participante (como chega do servidor) -> linha da tela: nome salvo, nome público e número formatado.
  let dig = memberDigits(p)
  ParticipanteGrupoUI(jid: p.jid, numero: p.numero, nomeSalvo: p.nome.strip(), nomePush: p.pushname.strip(),
                      numeroFormatado: (if dig.len >= 8: formatarFoneLimpo(dig) else: ""),
                      ehAdmin: p.ehAdmin, ehVoce: isOwnChat(p.jid))

proc headerHint(): string =
  ## Dica do botão do nome: o que ele abre e, em grupo, os primeiros participantes (nome salvo ou número
  ## formatado; "Você" no fim).
  result = if communityNotices: t("Dados da comunidade", "Community info", "Datos de la comunidad")
           elif openChatId.endsWith("@g.us"): t("Dados do grupo", "Group info", "Datos del grupo")
           elif openChatId.endsWith("@newsletter"): t("Dados do canal", "Channel info", "Datos del canal")
           else: t("Dados do contato", "Contact info", "Datos del contacto")
  if not isGroupId(openChatId) or openGroupMembers.len == 0: return
  var ps: seq[ParticipanteGrupoUI]
  for p in openGroupMembers: ps.add memberForUi(p)
  ordenarParticipantes(ps, adminsPrimeiro = false)
  var nomes: seq[string]
  var euNoGrupo = false
  for p in ps:
    if p.ehVoce: euNoGrupo = true
    else:
      # Salvo ou "~perfil"; o número só de quem não tem perfil; nunca os dígitos de um @lid.
      let push = if ehNumeroOculto(p.nomePush): "" else: p.nomePush
      let n = nomeParaMostrar(identidade(p.nomeSalvo, push, p.numeroFormatado))
      if n.len > 0: nomes.add n
      elif not p.jid.endsWith("@lid") and p.numero.len > 0: nomes.add p.numero
  if euNoGrupo: nomes.add t("Você", "You", "Tú")
  let sub = subtituloCabecalhoGrupo(nomes)
  if sub.len > 0: result.add ". " & sub

proc headerText(): string =
  ## Texto do botão do nome: nome da conversa, quantidade de membros (em grupo) e status (digitando, visto...).
  var titulo = if communityNotices: openChatName & t(" — comunidade", " — community", " — comunidad")
               elif openCommunityName.len > 0: openChatName & t(" — grupo da comunidade ", " — community group ", " — grupo de la comunidad ") & openCommunityName
               else: openChatName
  let grupo = isGroupId(openChatId)
  textoBotaoDados(titulo, (if grupo: openGroupMembers.len else: 0),   # announcements: everyone in the community
                  (if typingInOpenChat.len > 0: typingInOpenChat else: openContactStatus))

proc refreshHeaderText*() =
  ## Só mexe no botão quando algo mudou: com o foco nele, cada troca é lida pelo leitor de tela.
  let texto = headerText()
  if getWinText(hwndBtnInfo) != texto: setWinText(hwndBtnInfo, escaparTecla(texto))   # "&" do nome é texto
  refreshMessageLabel()
  let dica = headerHint()
  if dica != currentHeaderHint:
    currentHeaderHint = dica
    definirDica(hwndBtnInfo, dica)

proc onGroupMembers*(payload: string) =
  ## EV_PARTICIPANTES_GRUPO: groupId SEP_GRUPO souAdmin(1/0) SEP_GRUPO regs SEP_GRUPO meta (parsearMetaGrupo)
  let p = payload.split(SEP_GRUPO, 3)
  if p.len < 3 or p[0].len == 0: return
  let gid = p[0]
  let admin = p[1] == "1"
  var lista: seq[ParticipanteGrupo]
  for reg in p[2].split(SEP_REG):
    if reg.len == 0: continue
    let f = reg.split(SEP_CAMPO)
    if f.len < 6 or f[0].len == 0: continue
    lista.add ParticipanteGrupo(
      jid: f[0], numero: f[1], nome: f[2], pushname: f[3],
      nomeExibicao: f[4], ehAdmin: f[5] == "1"
    )
  groupMembersCache[gid] = lista
  groupAdminCache[gid] = admin
  groupUiVersion[gid] = groupUiVersion.getOrDefault(gid, 0) + 1
  let meta = if p.len > 3: parsearMetaGrupo(p[3]) else: MetaGrupoUI()
  if meta.conhecida: groupMetaCache[gid] = meta
  if gid == openChatId:
    openGroupMembers = lista
    openGroupIAmAdmin = admin
    if meta.conhecida: openGroupMeta = meta
    if meta.conhecida and not communityNotices:
      # O servidor diz se só admins enviam neste grupo (vale também para mudanças com a conversa aberta).
      chatAdminsOnly = meta.soAdminsEnviam
      communityAdmin = if not meta.soAdminsEnviam: "" elif admin: "1" else: "0"
      refreshComposerVisibility()
      if isReadOnlyChat(): announceReadOnly()
      else: communityReadAnnounced = false
    rebuildOpenChatNames()
    if shownMessages.len > 0: redrawMarks(-1)
    if mentionPickerOpen: onMessageTyped()
    refreshHeaderText()
  if onGroupLoaded != nil: onGroupLoaded(gid)   # "Dados do grupo" pedido pela lista

proc onLidPhones*(payload: string) =
  ## EV_LID_FONES: telefone dos @lid mencionados na conversa aberta (mensagens antigas sem o nome guardado).
  var mudou = false
  for reg in payload.split(SEP_REG):
    let f = reg.split(SEP_CAMPO, 1)
    if f.len < 2: continue
    let lid = normalizarJidContato(f[0])
    let dig = extrairNumeroJid(f[1])
    if lid.len == 0 or dig.len < 8 or lidPhones.getOrDefault(lid) == dig: continue
    lidPhones[lid] = dig
    mudou = true
  if mudou and openChatId.len > 0:
    rebuildOpenChatNames()
    if shownMessages.len > 0: redrawMarks(-1)

proc refreshContactStatus*(payload: string) =
  let f = payload.split(SEP_CAMPO, 1)
  if f.len < 2 or openChatId.len == 0 or f[0] != openChatId: return
  openContactStatus = f[1].strip()
  refreshHeaderText()

proc loadCommunity*(payload, avisos: string) =
  ## payload = COM SEP_GRUPO idAvisos SEP_GRUPO admin SEP_GRUPO regs (reg = id SEP_CAMPO nome SEP_CAMPO p|d)
  let c = lerComunidade(payload)
  if not c.carregada or c.avisos != avisos: return
  communityAdmin = c.admin
  communityGroupIds.setLen(0)
  communityGroupNames.setLen(0)
  communityJoined.setLen(0)
  communityRequested.setLen(0)
  for g in c.grupos:
    communityGroupIds.add g.id
    communityGroupNames.add g.nome
    communityJoined.add(g.estado == egcParticipa)
    communityRequested.add(g.estado == egcPedido)

proc clearTyping*() =
  discard KillTimer(hwndChatParent, TIMER_TYPING_ID)
  if typingInOpenChat.len == 0: return
  typingInOpenChat = ""
  refreshHeaderText()

proc onTyping*(payload: string) =
  ## Alguém escrevendo ou gravando áudio na conversa aberta: fala uma vez e mostra no cabeçalho.
  ## No grupo, diz quem. Sem o aviso de "parou", some sozinho em 20 s (como no WhatsApp).
  let f = payload.split(SEP_CAMPO)
  if f.len < 4 or openChatId.len == 0 or f[0] != openChatId: return
  if f[2] != "1":
    clearTyping()
    return
  let audio = f[3] == "2"
  var texto: string
  if isGroupId(openChatId):
    # Nome que o backend já resolveu (salvo; senão "~perfil"; senão o número). O mapa da conversa é a reserva.
    var nome = if f.len > 4: f[4].strip() else: ""
    if nome.len == 0: nome = nomeParaMostrar(findName(openChatNames, f[1]))
    if nome.len == 0: nome = t("Alguém", "Someone", "Alguien")
    texto = nome & (if audio: t(" está gravando áudio", " is recording audio", " está grabando audio")
                    else: t(" está digitando", " is typing", " está escribiendo"))
  else:
    texto = if audio: t("gravando áudio", "recording audio", "grabando audio")
            else: t("digitando", "typing", "escribiendo")
  discard SetTimer(hwndChatParent, TIMER_TYPING_ID, 20000, nil)
  if texto == typingInOpenChat: return
  typingInOpenChat = texto
  refreshHeaderText()
  # Com o LiteZapp em outra janela, só o topo da conversa muda: não fala por cima do que a pessoa está fazendo.
  if GetForegroundWindow() == hwndChatParent:
    falar(if isGroupId(openChatId): texto else: openChatName & " " & texto, false)
