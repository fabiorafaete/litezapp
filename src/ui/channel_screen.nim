## Channel details, its menu, and following a channel by its link.

import winim/lean
import std/[strutils, tables]
import accessibility, wppapi, message_tools, message_popup, contact_details, group_details, i18n
import channels_tab, chat_tab_info, chat_windows

const CHANNEL_MENU_BASE = 47100

type ChannelRowAction = enum
  alcInfo, alcSeguir, alcNotificacoes, alcCopiarLink, alcAtualizar

var
  channelPostList* = initTable[string, seq[ChannelPostUi]]()
  channelPostsError* = initTable[string, string]()
  channelPostsVersion* = initTable[string, int]()

proc followChannelByLink*() =
  var link = ""
  if not pedirTextoCurto(hwndChatParent, t("Seguir canal pelo link", "Follow channel by link", "Seguir canal por enlace"),
                         t("Link do canal (whatsapp.com/channel/...)", "Channel link (whatsapp.com/channel/...)", "Enlace del canal (whatsapp.com/channel/...)"),
                         "", 300, link):
    return
  if link.strip().len == 0: return
  falar(t("Procurando o canal.", "Looking for the channel.", "Buscando el canal."))
  enviarComando(CMD_SEGUIR_CANAL_LINK, link.strip())

proc openChannelScreen*(ix: int) =
  ## Enter num canal: os dados num campo só de leitura, a lista de atualizações (a mais recente primeiro) e as
  ## opções em botões.
  ## Enter numa atualização: reagir. A tela se completa quando o servidor responde.
  if ix < 0 or ix >= channelList.len: return
  let canal = channelList[ix].id
  var c = channelList[ix]
  var seguindo = true
  var acoes: seq[ChannelRowAction]
  var serverIds: seq[int64]
  var versaoVista = -1
  var listaVista = channelsVersion
  enviarComando(CMD_CANAL_ATUALIZACOES, canal)

  proc montar(): seq[SecaoLista] =
    let k = channelById(canal)
    if k >= 0: c = channelList[k]
    acoes.setLen(0)
    var dados: seq[string]
    let infos: seq[Informacao] = @[
      (rotulo: t("Nome do canal", "Channel name", "Nombre del canal"),
                   texto: c.nome & (if c.verificado: t(", verificado", ", verified", ", verificado") else: "")),
      (rotulo: t("Seguidores", "Followers", "Seguidores"), texto: (if c.seguidores > 0: followersText(c.seguidores)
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
    if channelPostList.hasKey(canal):
      for a in channelPostList[canal]:
        linhas.add postText(a)
        serverIds.add a.serverId
    if linhas.len == 0:
      linhas.add (if not channelPostsVersion.hasKey(canal): t("Carregando as atualizações...", "Loading the updates...", "Cargando las actualizaciones...")
                  elif channelPostsError.getOrDefault(canal).len > 0: t("Não foi possível carregar as atualizações.", "Could not load the updates.", "No se pudieron cargar las actualizaciones.")
                  else: t("Nenhuma atualização.", "No updates.", "Ninguna actualización."))
    @[SecaoLista(nome: t("Informações", "Information", "Información"), informacoes: infos),
      SecaoLista(nome: t("Atualizações", "Updates", "Actualizaciones"), textos: linhas),
      SecaoLista(nome: t("Opções", "Options", "Opciones"), textos: dados, botoes: true)]

  let iniciais = montar()
  mostrarSecoesAcionaveis(hwndChatParent, c.nome, iniciais,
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
      let v = channelPostsVersion.getOrDefault(canal, 0)
      if v != versaoVista or channelsVersion != listaVista:
        versaoVista = v
        listaVista = channelsVersion
        result = montar())
  if channelsTabActive():
    renderChannels()
    if hwndChatList != 0: discard SetFocus(hwndChatList)

proc channelMenu*(ix: int, ancora: HWND = 0) =
  ## Menu próprio do canal: Mais opções (⋮) do canal aberto e tecla Aplicação na guia Canais.
  ## Seguir, silenciar e deixar de seguir vão para o WhatsApp, então ficam iguais no celular.
  if ix < 0 or ix >= channelList.len: return
  let c = channelList[ix]
  var acoes: seq[ChannelRowAction]
  let hMenu = CreatePopupMenu()
  proc item(a: ChannelRowAction, texto: string) =
    acoes.add a
    discard AppendMenuW(hMenu, MF_STRING, (CHANNEL_MENU_BASE + acoes.len).UINT_PTR, texto)
  item(alcInfo, t("Dados do canal e atualizações", "Channel info and updates", "Datos del canal y actualizaciones"))
  item(alcNotificacoes, (if c.silenciado: t("Reativar notificações", "Turn notifications back on", "Volver a activar notificaciones")
                         else: t("Silenciar notificações", "Mute notifications", "Silenciar notificaciones")))
  if c.convite.len > 0: item(alcCopiarLink, t("Copiar o link do canal", "Copy the channel link", "Copiar el enlace del canal"))
  item(alcAtualizar, t("Atualizar", "Refresh", "Actualizar"))
  item(alcSeguir, t("Deixar de seguir", "Unfollow", "Dejar de seguir"))
  falar(t("Opções do canal ", "Channel options ", "Opciones del canal ") & c.nome & ".")
  let cmd = mostrarPopup(hwndChatParent, hMenu, ancora, semVolta = true)
  discard DestroyMenu(hMenu)
  let k = cmd - CHANNEL_MENU_BASE - 1
  if k < 0 or k >= acoes.len: return
  case acoes[k]
  of alcInfo: openChannelScreen(ix)
  of alcNotificacoes:
    enviarComando(CMD_CANAL_ACAO, c.id & SEP_CAMPO & (if c.silenciado: "ativar" else: "silenciar"))
  of alcCopiarLink:
    if paraAreaDeTransferencia(hwndChatParent, "https://whatsapp.com/channel/" & c.convite):
      falar(t("Link do canal copiado.", "Channel link copied.", "Enlace del canal copiado."))
  of alcAtualizar:
    falar(t("Atualizando.", "Refreshing.", "Actualizando."))
    requestChannels(forcar = true)
    enviarComando(CMD_CANAL_ATUALIZACOES, c.id)
  of alcSeguir:
    if MessageBoxW(hwndChatParent, t("Deixar de seguir o canal ", "Unfollow the channel ", "¿Dejar de seguir el canal ") & c.nome & "?",
                   t("Deixar de seguir", "Unfollow", "Dejar de seguir"), MB_YESNO or MB_ICONQUESTION) != IDYES:
      falar(t("Cancelado.", "Canceled.", "Cancelado."))
      return
    enviarComando(CMD_CANAL_ACAO, c.id & SEP_CAMPO & "deixar")

proc selectedChannelMenu*() =
  ## Tecla Aplicação na guia Canais.
  let linha = SendMessageW(hwndChatList, LB_GETCURSEL, 0, 0).int
  if linha < 0 or linha >= visibleChannels.len: return
  let ix = visibleChannels[linha]
  if ix >= 0: channelMenu(ix)
