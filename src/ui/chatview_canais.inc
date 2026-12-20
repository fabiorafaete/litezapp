# LiteZapp — guia Canais: os canais que você segue na lista principal (no lugar das conversas) e a tela de um
# canal, com as atualizações. Parte do chatview.nim: é incluído por ele (include) e não compila sozinho.
# Os dados vêm do thread do WPP (wpp_canais.inc) pelos eventos EV_CANAIS, EV_CANAL_ATUALIZACOES e EV_CANAL_ACAO.

from std/unicode import runeOffset

type
  CanalUi = object
    id, nome, descricao, convite: string
    seguidores: int64
    verificado, silenciado: bool
    papel: int                      ## 3 admin, 4 dono
    ultTipo, ultTexto, ultArquivo: string   ## a atualização mais recente (prévia da lista)

  AtualizacaoCanalUi = object
    serverId: int64
    tipo, texto, arquivo: string
    visualizacoes: int64
    reacoes: seq[tuple[emoji: string, quantos: int64]]

const LINHA_SEGUIR_LINK = -1        ## em canaisVisiveis: a linha "Seguir um canal pelo link"

var
  canaisLista: seq[CanalUi]
  canaisVisiveis: seq[int]          ## linha da lista -> índice em canaisLista (ou LINHA_SEGUIR_LINK)
  carregandoCanais, canaisCarregados: bool
  erroCanais: string
  canaisVersao: int                 ## sobe a cada EV_CANAIS (a tela do canal aberta se atualiza)
  atualizacoesCanal = initTable[string, seq[AtualizacaoCanalUi]]()
  erroAtualizacoesCanal = initTable[string, string]()
  versaoAtualizacoesCanal = initTable[string, int]()

proc abaCanaisAtiva*(): bool =
  hwndTabs != 0 and SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == TAB_CHANNELS

proc numeroFalado(n: int64): string =
  ## 12345 -> "12.345" (o leitor de tela lê o número inteiro).
  let s = $n
  var grupos: seq[string]
  var i = s.len
  while i > 3:
    grupos.insert(s[i - 3 ..< i], 0)
    i -= 3
  grupos.insert(s[0 ..< i], 0)
  grupos.join(".")

proc textoSeguidores(n: int64): string =
  if n == 1: t("1 seguidor", "1 follower", "1 seguidor")
  else: numeroFalado(n) & t(" seguidores", " followers", " seguidores")

proc textoAtualizacaoCurta(tipo, texto, arquivo: string): string
proc previaCanal(c: CanalUi): string =
  if c.ultTipo.len == 0 and c.ultTexto.len == 0: return ""
  result = textoAtualizacaoCurta(c.ultTipo, c.ultTexto, c.ultArquivo)
  let corte = result.runeOffset(110)   # prévia curta: o resto se lê abrindo o canal
  if corte > 0: result = result[0 ..< corte] & "…"

proc textoLinhaCanal(c: CanalUi): string =
  result = c.nome
  if c.verificado: result &= t(", verificado", ", verified", ", verificado")
  if c.seguidores > 0: result &= ", " & textoSeguidores(c.seguidores)   # 0: the server did not send the count
  if c.silenciado: result &= t(", silenciado", ", muted", ", silenciado")
  if c.papel == 4: result &= t(", você é o dono", ", you are the owner", ", eres el dueño")
  elif c.papel == 3: result &= t(", você é admin", ", you are an admin", ", eres admin")
  let p = previaCanal(c)
  if p.len > 0: result &= ". " & p

proc textoContagemCanais(): string =
  var n = 0
  for ix in canaisVisiveis:
    if ix >= 0: inc n
  if n == 0:
    if carregandoCanais: t("Carregando canais...", "Loading channels...", "Cargando canales...")
    elif erroCanais.len > 0: t("Não foi possível carregar os canais.", "Could not load the channels.", "No se pudieron cargar los canales.")
    else: t("Você não segue nenhum canal.", "You do not follow any channel.", "No sigues ningún canal.")
  elif n == 1: t("1 canal.", "1 channel.", "1 canal.")
  else: $n & t(" canais.", " channels.", " canales.")

proc renderizarCanaisNaListaConv() =
  ## Mostra os canais na lista principal quando a guia Canais está ativa. A última linha segue um canal pelo link.
  if hwndLblConv != 0: setWinText(hwndLblConv, nomesGuias()[TAB_CHANNELS])
  definirRotuloBusca(t("Pesquisar canais", "Search channels", "Buscar canales"))
  if hwndListConv == 0: return
  let q = normalizarBusca(getWinText(hwndEditBusca).strip())
  let selAntes = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  let idAntes =
    if selAntes >= 0 and selAntes < canaisVisiveis.len and canaisVisiveis[selAntes] >= 0: canaisLista[canaisVisiveis[selAntes]].id
    else: ""
  chatVisiveis.setLen(0)
  statusGruposVisiveis.setLen(0)
  listaConvIds.setLen(0)
  listaConvLinhas.setLen(0)
  canaisVisiveis.setLen(0)
  var linhas: seq[string]
  var pos = 0
  for ix, c in canaisLista:
    if q.len > 0 and q notin normalizarBusca(c.nome): continue
    if c.id == idAntes: pos = linhas.len
    canaisVisiveis.add ix
    linhas.add textoLinhaCanal(c)
  if linhas.len == 0: linhas.add textoContagemCanais()   # linha informativa (não abre nada)
  linhas.add t("Seguir um canal pelo link", "Follow a channel by link", "Seguir un canal por enlace")
  if canaisVisiveis.len < linhas.len - 1: canaisVisiveis.add -2   # a linha informativa
  canaisVisiveis.add LINHA_SEGUIR_LINK
  discard SendMessageW(hwndListConv, WM_SETREDRAW, 0, 0)
  try:
    replaceListRows(hwndListConv, linhas, pos)
    discard SendMessageW(hwndListConv, LB_SETCARETINDEX, pos.WPARAM, 0)
  finally:
    discard SendMessageW(hwndListConv, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hwndListConv, nil, TRUE)
  if GetFocus() == hwndListConv:
    notifyWinEvent(EVENT_OBJECT_NAMECHANGE, hwndListConv, OBJID_CLIENT, int32(pos + 1))

proc pedirCanais*(forcar = false) =
  ## Primeira vez que a guia abre (ou F5): pede a lista ao servidor.
  if carregandoCanais and not forcar: return
  if canaisCarregados and not forcar: return
  carregandoCanais = true
  enviarComando(CMD_LISTAR_CANAIS)

proc aoCanais*(payload: string) =
  ## EV_CANAIS: erro SEP_GRUPO regs.
  let p = payload.split(SEP_GRUPO, 1)
  let eraPrimeira = not canaisCarregados
  carregandoCanais = false
  canaisCarregados = true
  erroCanais = if p.len > 0: p[0] else: ""
  canaisLista.setLen(0)
  if p.len > 1 and p[1].len > 0:
    for reg in p[1].split(SEP_REG):
      let f = reg.split(SEP_CAMPO)
      if f.len < 11 or f[0].len == 0: continue
      canaisLista.add CanalUi(id: f[0], nome: (if f[1].len > 0: f[1] else: t("Canal sem nome", "Unnamed channel", "Canal sin nombre")),
                              descricao: f[2], seguidores: (try: parseBiggestInt(f[3]) except ValueError: 0'i64),
                              verificado: f[4] == "1", silenciado: f[5] == "1",
                              papel: (try: parseInt(f[6]) except ValueError: 0), convite: f[7],
                              ultTipo: f[8], ultTexto: f[9], ultArquivo: f[10])
  canaisLista.sort(proc (a, b: CanalUi): int = cmp(normalizarBusca(a.nome), normalizarBusca(b.nome)))
  inc canaisVersao
  if abaCanaisAtiva():
    renderizarCanaisNaListaConv()
    if eraPrimeira: falar(textoContagemCanais(), false)

proc canalPorId(id: string): int =
  for i, c in canaisLista:
    if c.id == id: return i
  -1

# ---------------------------------------------------------------------------------------------
# Tela do canal
# ---------------------------------------------------------------------------------------------

proc textoAtualizacaoCurta(tipo, texto, arquivo: string): string =
  ## O conteúdo da atualização em palavras: o texto, ou o tipo (foto, vídeo...) e a legenda.
  case tipo
  of "image": t("Foto", "Photo", "Foto") & (if texto.len > 0: ". " & texto else: "")
  of "video": t("Vídeo", "Video", "Video") & (if texto.len > 0: ". " & texto else: "")
  of "ptt", "audio": t("Áudio", "Audio", "Audio") & (if texto.len > 0: ". " & texto else: "")
  of "document": t("Documento", "Document", "Documento") & (if arquivo.len > 0: " " & arquivo else: "") &
                 (if texto.len > 0: ". " & texto else: "")
  of "sticker": t("Figurinha", "Sticker", "Sticker")
  of "poll": t("Enquete", "Poll", "Encuesta") & (if texto.len > 0: ": " & texto else: "")
  else: (if texto.len > 0: texto else: t("Atualização sem texto", "Update with no text", "Actualización sin texto"))

proc textoAtualizacao(a: AtualizacaoCanalUi): string =
  result = textoAtualizacaoCurta(a.tipo, a.texto, a.arquivo)
  if a.visualizacoes > 0:
    result &= ". " & (if a.visualizacoes == 1: t("1 visualização", "1 view", "1 visualización")
                      else: numeroFalado(a.visualizacoes) & t(" visualizações", " views", " visualizaciones"))
  if a.reacoes.len > 0:
    var rs: seq[string]
    for r in a.reacoes: rs.add r.emoji & " " & numeroFalado(r.quantos)
    result &= ". " & t("Reações: ", "Reactions: ", "Reacciones: ") & rs.join(", ")

proc mostrarAtualizacoesDoCanalAberto()   # in chatview_channel_posts.inc
proc abrirCanalComoConversa(ix: int)        # in chatview_channel_posts.inc

proc aoCanalAtualizacoes*(payload: string) =
  ## EV_CANAL_ATUALIZACOES: idCanal SEP_GRUPO erro SEP_GRUPO regs. A mais recente fica em cima.
  let p = payload.split(SEP_GRUPO, 2)
  if p.len < 3 or p[0].len == 0: return
  var itens: seq[AtualizacaoCanalUi]
  if p[2].len > 0:
    for reg in p[2].split(SEP_REG):
      let f = reg.split(SEP_CAMPO)
      if f.len < 6: continue
      var a = AtualizacaoCanalUi(serverId: (try: parseBiggestInt(f[0]) except ValueError: 0'i64), tipo: f[1], texto: f[2],
                                 arquivo: f[3], visualizacoes: (try: parseBiggestInt(f[4]) except ValueError: 0'i64))
      if f[5].len > 0:
        for par in f[5].split(','):
          let k = par.rfind(':')
          if k > 0: a.reacoes.add (emoji: par[0 ..< k], quantos: (try: parseBiggestInt(par[k + 1 .. ^1]) except ValueError: 0'i64))
      itens.add a
  itens.sort(proc (a, b: AtualizacaoCanalUi): int = cmp(b.serverId, a.serverId))
  atualizacoesCanal[p[0]] = itens
  erroAtualizacoesCanal[p[0]] = p[1]
  versaoAtualizacoesCanal[p[0]] = versaoAtualizacoesCanal.getOrDefault(p[0], 0) + 1
  if p[0] == chatAbertoId: mostrarAtualizacoesDoCanalAberto()

proc aoCanalAcao*(payload: string) =
  ## EV_CANAL_ACAO: idCanal SEP_CAMPO acao SEP_CAMPO ok SEP_CAMPO detalhe.
  let f = payload.split(SEP_CAMPO, 3)
  if f.len < 3: return
  let canal = f[0]
  let ok = f[2] == "1"
  let detalhe = if f.len > 3: f[3] else: ""
  if not ok:
    case f[1]
    of "link": falar(t("Não foi possível seguir o canal. Confira o link.", "Could not follow the channel. Check the link.", "No se pudo seguir el canal. Revisa el enlace."))
    of "reagir": falar(t("Não foi possível enviar a reação.", "Could not send the reaction.", "No se pudo enviar la reacción."))
    else: falar(t("Não foi possível concluir. Tente de novo.", "Could not complete it. Try again.", "No se pudo completar. Inténtalo de nuevo."))
    return
  case f[1]
  of "seguir": falar(t("Seguindo o canal.", "Following the channel.", "Siguiendo el canal."))
  of "deixar": falar(t("Você deixou de seguir o canal.", "You unfollowed the channel.", "Dejaste de seguir el canal."))
  of "silenciar": falar(t("Canal silenciado.", "Channel muted.", "Canal silenciado."))
  of "ativar": falar(t("Notificações do canal ativadas.", "Channel notifications on.", "Notificaciones del canal activadas."))
  of "link": falar(t("Seguindo o canal ", "Following the channel ", "Siguiendo el canal ") & detalhe & ".")
  of "reagir":
    falar(if detalhe.len > 0: t("Reação enviada.", "Reaction sent.", "Reacción enviada.")
          else: t("Reação removida.", "Reaction removed.", "Reacción quitada."))
    if canal.len > 0: enviarComando(CMD_CANAL_ATUALIZACOES, canal)
  else: discard

proc seguirCanalPeloLink() =
  var link = ""
  if not pedirTextoCurto(hwndPai, t("Seguir canal pelo link", "Follow channel by link", "Seguir canal por enlace"),
                         t("Link do canal (whatsapp.com/channel/...)", "Channel link (whatsapp.com/channel/...)", "Enlace del canal (whatsapp.com/channel/...)"),
                         "", 300, link):
    return
  if link.strip().len == 0: return
  falar(t("Procurando o canal.", "Looking for the channel.", "Buscando el canal."))
  enviarComando(CMD_SEGUIR_CANAL_LINK, link.strip())

type AcaoLinhaCanal = enum
  alcInfo, alcSeguir, alcNotificacoes, alcCopiarLink, alcAtualizar

proc abrirTelaCanal(ix: int) =
  ## Enter num canal: os dados num campo só de leitura, a lista de atualizações (a mais recente primeiro) e as
  ## opções em botões.
  ## Enter numa atualização: reagir. A tela se completa quando o servidor responde.
  if ix < 0 or ix >= canaisLista.len: return
  let canal = canaisLista[ix].id
  var c = canaisLista[ix]
  var seguindo = true
  var acoes: seq[AcaoLinhaCanal]
  var serverIds: seq[int64]
  var versaoVista = -1
  var listaVista = canaisVersao
  enviarComando(CMD_CANAL_ATUALIZACOES, canal)

  proc montar(): seq[SecaoLista] =
    let k = canalPorId(canal)
    if k >= 0: c = canaisLista[k]
    acoes.setLen(0)
    var dados: seq[string]
    let infos: seq[Informacao] = @[
      (rotulo: t("Nome do canal", "Channel name", "Nombre del canal"),
                   texto: c.nome & (if c.verificado: t(", verificado", ", verified", ", verificado") else: "")),
      (rotulo: t("Seguidores", "Followers", "Seguidores"), texto: (if c.seguidores > 0: textoSeguidores(c.seguidores)
                                                                           else: t("Não informado", "Not available", "No disponible"))),
      (rotulo: t("Descrição do canal", "Channel description", "Descripción del canal"),
                   texto: (if c.descricao.strip().len > 0: c.descricao else: t("Sem descrição", "No description", "Sin descripción")))]
    dados.add (if seguindo: t("Deixar de seguir", "Unfollow", "Dejar de seguir") else: t("Seguir o canal", "Follow the channel", "Seguir el canal"))
    acoes.add alcSeguir
    if seguindo:
      dados.add (if c.silenciado: t("Ativar notificações", "Turn on notifications", "Activar notificaciones")
                 else: t("Silenciar notificações", "Mute notifications", "Silenciar notificaciones"))
      acoes.add alcNotificacoes
    if c.convite.len > 0:
      dados.add t("Copiar o link do canal", "Copy the channel link", "Copiar el enlace del canal")
      acoes.add alcCopiarLink
    dados.add t("Recarregar atualizações", "Reload updates", "Recargar actualizaciones")
    acoes.add alcAtualizar
    var linhas: seq[string]
    serverIds.setLen(0)
    if atualizacoesCanal.hasKey(canal):
      for a in atualizacoesCanal[canal]:
        linhas.add textoAtualizacao(a)
        serverIds.add a.serverId
    if linhas.len == 0:
      linhas.add (if not versaoAtualizacoesCanal.hasKey(canal): t("Carregando as atualizações...", "Loading the updates...", "Cargando las actualizaciones...")
                  elif erroAtualizacoesCanal.getOrDefault(canal).len > 0: t("Não foi possível carregar as atualizações.", "Could not load the updates.", "No se pudieron cargar las actualizaciones.")
                  else: t("Nenhuma atualização.", "No updates.", "Ninguna actualización."))
    @[SecaoLista(nome: t("Informações", "Information", "Información"), informacoes: infos),
      SecaoLista(nome: t("Atualizações", "Updates", "Actualizaciones"), textos: linhas),
      SecaoLista(nome: t("Opções", "Options", "Opciones"), textos: dados, botoes: true)]

  let iniciais = montar()
  mostrarSecoesAcionaveis(hwndPai, c.nome, iniciais,
    proc (dlg: HWND, secao, i: int): tuple[fechar: bool, novoTexto: string] =
      if secao == 2:
        if i < 0 or i >= acoes.len: return
        case acoes[i]
        of alcInfo: discard        # só no menu do canal
        of alcNotificacoes:
          enviarComando(CMD_CANAL_ACAO, canal & SEP_CAMPO & (if c.silenciado: "ativar" else: "silenciar"))
        of alcSeguir:
          if seguindo:
            if MessageBoxW(dlg, t("Deixar de seguir o canal ", "Unfollow the channel ", "¿Dejar de seguir el canal ") & c.nome & "?",
                           t("Deixar de seguir", "Unfollow", "Dejar de seguir"), MB_YESNO or MB_ICONQUESTION) != IDYES:
              falar(t("Cancelado.", "Canceled.", "Cancelado."))
              return
            enviarComando(CMD_CANAL_ACAO, canal & SEP_CAMPO & "deixar")
            seguindo = false
          else:
            enviarComando(CMD_CANAL_ACAO, canal & SEP_CAMPO & "seguir")
            seguindo = true
          listaVista = -1   # redesenha a parte de cima com a opção nova
        of alcCopiarLink:
          if paraAreaDeTransferencia(dlg, "https://whatsapp.com/channel/" & c.convite):
            falar(t("Link do canal copiado.", "Channel link copied.", "Enlace del canal copiado."))
        of alcAtualizar:
          falar(t("Atualizando.", "Refreshing.", "Actualizando."))
          enviarComando(CMD_CANAL_ATUALIZACOES, canal)
      else:
        if i < 0 or i >= serverIds.len: return
        var emoji = ""
        if not escolherReacaoRapida(dlg, false, emoji): return
        enviarComando(CMD_CANAL_ACAO, canal & SEP_CAMPO & "reagir" & SEP_CAMPO & $serverIds[i] & SEP_CAMPO & emoji),
    proc (): seq[SecaoLista] =
      let v = versaoAtualizacoesCanal.getOrDefault(canal, 0)
      if v != versaoVista or canaisVersao != listaVista:
        versaoVista = v
        listaVista = canaisVersao
        result = montar())
  if abaCanaisAtiva():
    renderizarCanaisNaListaConv()
    if hwndListConv != 0: discard SetFocus(hwndListConv)

proc abrirCanalSelecionado*() =
  let linha = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  if linha < 0 or linha >= canaisVisiveis.len:
    falar(textoContagemCanais())
    return
  let ix = canaisVisiveis[linha]
  if ix == LINHA_SEGUIR_LINK: seguirCanalPeloLink()
  elif ix >= 0: abrirCanalComoConversa(ix)
  else: falar(textoContagemCanais())

const BASE_MENU_CANAL = 47100

proc menuDoCanal*(ix: int, ancora: HWND = 0) =
  ## Menu próprio do canal: Mais opções (⋮) do canal aberto e tecla Aplicação na guia Canais.
  ## Seguir, silenciar e deixar de seguir vão para o WhatsApp, então ficam iguais no celular.
  if ix < 0 or ix >= canaisLista.len: return
  let c = canaisLista[ix]
  var acoes: seq[AcaoLinhaCanal]
  let hMenu = CreatePopupMenu()
  proc item(a: AcaoLinhaCanal, texto: string) =
    acoes.add a
    discard AppendMenuW(hMenu, MF_STRING, (BASE_MENU_CANAL + acoes.len).UINT_PTR, texto)
  item(alcInfo, t("Dados do canal e atualizações", "Channel info and updates", "Datos del canal y actualizaciones"))
  item(alcNotificacoes, (if c.silenciado: t("Reativar notificações", "Turn notifications back on", "Volver a activar notificaciones")
                         else: t("Silenciar notificações", "Mute notifications", "Silenciar notificaciones")))
  if c.convite.len > 0: item(alcCopiarLink, t("Copiar o link do canal", "Copy the channel link", "Copiar el enlace del canal"))
  item(alcAtualizar, t("Atualizar", "Refresh", "Actualizar"))
  item(alcSeguir, t("Deixar de seguir", "Unfollow", "Dejar de seguir"))
  falar(t("Opções do canal ", "Channel options ", "Opciones del canal ") & c.nome & ".")
  let cmd = mostrarPopup(hwndPai, hMenu, ancora, semVolta = true)
  discard DestroyMenu(hMenu)
  let k = cmd - BASE_MENU_CANAL - 1
  if k < 0 or k >= acoes.len: return
  case acoes[k]
  of alcInfo: abrirTelaCanal(ix)
  of alcNotificacoes:
    enviarComando(CMD_CANAL_ACAO, c.id & SEP_CAMPO & (if c.silenciado: "ativar" else: "silenciar"))
  of alcCopiarLink:
    if paraAreaDeTransferencia(hwndPai, "https://whatsapp.com/channel/" & c.convite):
      falar(t("Link do canal copiado.", "Channel link copied.", "Enlace del canal copiado."))
  of alcAtualizar:
    falar(t("Atualizando.", "Refreshing.", "Actualizando."))
    pedirCanais(forcar = true)
    enviarComando(CMD_CANAL_ATUALIZACOES, c.id)
  of alcSeguir:
    if MessageBoxW(hwndPai, t("Deixar de seguir o canal ", "Unfollow the channel ", "¿Dejar de seguir el canal ") & c.nome & "?",
                   t("Deixar de seguir", "Unfollow", "Dejar de seguir"), MB_YESNO or MB_ICONQUESTION) != IDYES:
      falar(t("Cancelado.", "Canceled.", "Cancelado."))
      return
    enviarComando(CMD_CANAL_ACAO, c.id & SEP_CAMPO & "deixar")

proc menuDoCanalSelecionado*() =
  ## Tecla Aplicação na guia Canais.
  let linha = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  if linha < 0 or linha >= canaisVisiveis.len: return
  let ix = canaisVisiveis[linha]
  if ix >= 0: menuDoCanal(ix)
