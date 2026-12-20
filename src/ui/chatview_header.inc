## Part of chatview.nim (`include`: same module, same variables and same order).
## Top of the open chat: its name, who is in it, calls, presence and typing notices.

proc ligarDaConversa(video: bool) =
  ## Control L (voz) e Control Shift L (vídeo), ou o menu do botão Ligar.
  if chatAbertoId.len == 0:
    falar(t("Abra uma conversa primeiro.", "Open a chat first.", "Abre un chat primero."))
    return
  if comAvisos:
    falar(t("Comunidades não têm ligação.", "Communities don't have calls.", "Las comunidades no tienen llamadas."))
    return
  if ehRoboWhatsApp(chatAbertoId):
    falar(t("A Meta IA não recebe ligações.", "Meta AI doesn't take calls.", "La IA de Meta no recibe llamadas."))
    return
  if ehConversaPropria(chatAbertoId):
    chatAbertoProprio = true
    falar(TEXTO_PROPRIO_NUMERO)
    return
  solicitarLigacao(chatAbertoId, chatAbertoNome, video)

proc abrirMenuLigar() =
  ## Botão "Ligar" do cabeçalho: menu com chamada de voz e de vídeo (os atalhos Ctrl+L e Ctrl+Shift+L continuam).
  if chatAbertoId.len == 0 or chatAbertoId.endsWith("@newsletter"): return
  let hMenu = CreatePopupMenu()
  discard AppendMenuW(hMenu, MF_STRING, 1, t("Chamada de voz", "Voice call", "Llamada de voz") & "\tCtrl+L")
  discard AppendMenuW(hMenu, MF_STRING, 2, t("Chamada de vídeo", "Video call", "Videollamada") & "\tCtrl+Shift+L")
  falar(t("Ligar.", "Call.", "Llamar."))
  let cmd = mostrarPopup(hwndPai, hMenu, hwndBtnLigar, semVolta = true)
  discard DestroyMenu(hMenu)
  if cmd == 1 or cmd == 2: ligarDaConversa(cmd == 2)
  elif IsWindowVisible(hwndBtnLigar) != 0: discard SetFocus(hwndBtnLigar)

proc focarNomeDoContato() =
  ## Leva o foco ao botão com o nome, no alto da conversa.
  discard SetFocus(hwndBtnDados)

proc atualizarEstadoProprioAberto() =
  if chatAbertoId.len == 0: return
  chatAbertoProprio = ehConversaPropria(chatAbertoId)

proc definirMeusContatos*(payload: string) =
  meusContatos.clear()
  for parte in payload.split(SEP_CAMPO):
    let n = normalizarIdContato(parte)
    if n.len > 0: meusContatos.incl n
  atualizarEstadoProprioAberto()
  if msgsAtuais.len > 0: redesenharMarcas(-1)
  if chats.len > 0: atualizarConversasComMeusContatos()

proc participanteUI(p: ParticipanteGrupo): ParticipanteGrupoUI =
  ## Participante (como chega do servidor) -> linha da tela: nome salvo, nome público e número formatado.
  let dig = digitosDoParticipante(p)
  ParticipanteGrupoUI(jid: p.jid, numero: p.numero, nomeSalvo: p.nome.strip(), nomePush: p.pushname.strip(),
                      numeroFormatado: (if dig.len >= 8: formatarFoneLimpo(dig) else: ""),
                      ehAdmin: p.ehAdmin, ehVoce: ehConversaPropria(p.jid))

proc dicaCabecalho(): string =
  ## Dica do botão do nome: o que ele abre e, em grupo, os primeiros participantes (nome salvo ou número
  ## formatado; "Você" no fim).
  result = if chatAbertoId.endsWith("@g.us"): t("Dados do grupo", "Group info", "Datos del grupo")
           elif chatAbertoId.endsWith("@newsletter"): t("Dados do canal", "Channel info", "Datos del canal")
           else: t("Dados do contato", "Contact info", "Datos del contacto")
  if not ehGrupoId(chatAbertoId) or comAvisos or grupoParticipantesAberto.len == 0: return
  var ps: seq[ParticipanteGrupoUI]
  for p in grupoParticipantesAberto: ps.add participanteUI(p)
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

proc textoCabecalho(): string =
  ## Texto do botão do nome: nome da conversa, quantidade de membros (em grupo) e status (digitando, visto...).
  var titulo = if comAvisos: chatAbertoNome & t(" — comunidade", " — community", " — comunidad")
               elif comNomeAberta.len > 0: chatAbertoNome & t(" — grupo da comunidade ", " — community group ", " — grupo de la comunidad ") & comNomeAberta
               else: chatAbertoNome
  let grupo = ehGrupoId(chatAbertoId)
  textoBotaoDados(titulo, (if grupo and not comAvisos: grupoParticipantesAberto.len else: 0),
                  (if digitandoAberto.len > 0: digitandoAberto else: statusContatoAberto))

proc atualizarTextoCabecalho() =
  ## Só mexe no botão quando algo mudou: com o foco nele, cada troca é lida pelo leitor de tela.
  let texto = textoCabecalho()
  if getWinText(hwndBtnDados) != texto: setWinText(hwndBtnDados, escaparTecla(texto))   # "&" do nome é texto
  let dica = dicaCabecalho()
  if dica != dicaCabecalhoAtual:
    dicaCabecalhoAtual = dica
    definirDica(hwndBtnDados, dica)

var versaoGrupoUi: Table[string, int]   ## sobe a cada EV_PARTICIPANTES_GRUPO: a tela Dados do grupo aberta se refaz
var aoGrupoCarregado: proc (gid: string) = nil   ## definido em chatview_acoes.inc (abrirDadosGrupoPendente)

proc aoParticipantesGrupo*(payload: string) =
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
  grupoParticipantesCache[gid] = lista
  grupoAdminCache[gid] = admin
  versaoGrupoUi[gid] = versaoGrupoUi.getOrDefault(gid, 0) + 1
  let meta = if p.len > 3: parsearMetaGrupo(p[3]) else: MetaGrupoUI()
  if meta.conhecida: grupoMetaCache[gid] = meta
  if gid == chatAbertoId:
    grupoParticipantesAberto = lista
    grupoSouAdminAberto = admin
    if meta.conhecida: grupoMetaAberto = meta
    if meta.conhecida and not comAvisos:
      # O servidor diz se só admins enviam neste grupo (vale também para mudanças com a conversa aberta).
      chatSoAdmin = meta.soAdminsEnviam
      comAdmin = if not meta.soAdminsEnviam: "" elif admin: "1" else: "0"
      atualizarVisibilidadeComposicao()
      if somenteLeituraCom(): avisarSomenteLeitura()
      else: comAvisouLeitura = false
    reconstruirMapaNomesChatAberto()
    if msgsAtuais.len > 0: redesenharMarcas(-1)
    if mencoesAberto: aoDigitarMsg()
    atualizarTextoCabecalho()
  if aoGrupoCarregado != nil: aoGrupoCarregado(gid)   # "Dados do grupo" pedido pela lista

proc aoFonesDosLids*(payload: string) =
  ## EV_LID_FONES: telefone dos @lid mencionados na conversa aberta (mensagens antigas sem o nome guardado).
  var mudou = false
  for reg in payload.split(SEP_REG):
    let f = reg.split(SEP_CAMPO, 1)
    if f.len < 2: continue
    let lid = normalizarJidContato(f[0])
    let dig = extrairNumeroJid(f[1])
    if lid.len == 0 or dig.len < 8 or mapaLidFoneUi.getOrDefault(lid) == dig: continue
    mapaLidFoneUi[lid] = dig
    mudou = true
  if mudou and chatAbertoId.len > 0:
    reconstruirMapaNomesChatAberto()
    if msgsAtuais.len > 0: redesenharMarcas(-1)

proc atualizarStatusContato*(payload: string) =
  let f = payload.split(SEP_CAMPO, 1)
  if f.len < 2 or chatAbertoId.len == 0 or f[0] != chatAbertoId: return
  statusContatoAberto = f[1].strip()
  atualizarTextoCabecalho()

proc carregarComunidade(payload, avisos: string) =
  ## payload = COM SEP_GRUPO idAvisos SEP_GRUPO admin SEP_GRUPO regs (reg = id SEP_CAMPO nome SEP_CAMPO p|d)
  let c = lerComunidade(payload)
  if not c.carregada or c.avisos != avisos: return
  comAdmin = c.admin
  comIds.setLen(0)
  comNomes.setLen(0)
  comPart.setLen(0)
  comPedido.setLen(0)
  for g in c.grupos:
    comIds.add g.id
    comNomes.add g.nome
    comPart.add(g.estado == egcParticipa)
    comPedido.add(g.estado == egcPedido)

proc limparDigitando() =
  discard KillTimer(hwndPai, TIMER_DIGITANDO_ID)
  if digitandoAberto.len == 0: return
  digitandoAberto = ""
  atualizarTextoCabecalho()

proc aoDigitando*(payload: string) =
  ## Alguém escrevendo ou gravando áudio na conversa aberta: fala uma vez e mostra no cabeçalho.
  ## No grupo, diz quem. Sem o aviso de "parou", some sozinho em 20 s (como no WhatsApp).
  let f = payload.split(SEP_CAMPO)
  if f.len < 4 or chatAbertoId.len == 0 or f[0] != chatAbertoId: return
  if f[2] != "1":
    limparDigitando()
    return
  let audio = f[3] == "2"
  var texto: string
  if ehGrupoId(chatAbertoId):
    # Nome que o backend já resolveu (salvo; senão "~perfil"; senão o número). O mapa da conversa é a reserva.
    var nome = if f.len > 4: f[4].strip() else: ""
    if nome.len == 0: nome = nomeParaMostrar(buscarEmMapaPorId(mapaNomesChatAberto, f[1]))
    if nome.len == 0: nome = t("Alguém", "Someone", "Alguien")
    texto = nome & (if audio: t(" está gravando áudio", " is recording audio", " está grabando audio")
                    else: t(" está digitando", " is typing", " está escribiendo"))
  else:
    texto = if audio: t("gravando áudio", "recording audio", "grabando audio")
            else: t("digitando", "typing", "escribiendo")
  discard SetTimer(hwndPai, TIMER_DIGITANDO_ID, 20000, nil)
  if texto == digitandoAberto: return
  digitandoAberto = texto
  atualizarTextoCabecalho()
  # Com o LiteZapp em outra janela, só o topo da conversa muda: não fala por cima do que a pessoa está fazendo.
  if GetForegroundWindow() == hwndPai:
    falar(if ehGrupoId(chatAbertoId): texto else: chatAbertoNome & " " & texto, false)

