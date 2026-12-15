## Menus da tela de conversas: (1) "Mais opções das conversas" (botão que se alcança com Shift+Tab a partir
## da pesquisa) e (2) menu da tecla Aplicação sobre uma conversa da lista.
## Aqui fica só a interface e QUAIS itens aparecem; o estado e a execução estão em convregras.nim.
## O popup é o mesmo das mensagens (msgmenu.mostrarPopup): Tab/Shift+Tab andam como as setas.
import winim/lean
import acessibilidade, winutil, msgmenu, convregras, gruporegras, i18n

const
  BASE_LISTA = 3000
  BASE_CONV = 3100
  BASE_SILENCIO = 3200
  BASE_MAIS_OPCOES = 3300
  BASE_TEMPORARIAS = 3400

proc rotuloLista(a: AcaoLista): string =
  case a
  of alNovoGrupo: t("Novo grupo", "New group", "Nuevo grupo")
  of alNovaComunidade: t("Nova comunidade", "New community", "Nueva comunidad")
  of alMarcarTodasLidas: t("Marcar todas como lidas", "Mark all as read", "Marcar todas como leídas")
  of alFavoritas: t("Favoritas", "Favorites", "Favoritas")
  of alNenhuma: ""

proc rotuloConversa(a: AcaoConversa, info: ConversaInfo): string =
  case a
  of acDados: (if info.grupo: t("Dados do grupo", "Group info", "Datos del grupo")
               else: t("Dados do contato", "Contact info", "Datos del contacto"))
  of acBloquear: (if estaBloqueado(info): t("Desbloquear", "Unblock", "Desbloquear")
                  else: t("Bloquear", "Block", "Bloquear"))
  of acAdicionarContato: t("Adicionar aos contatos", "Add to contacts", "Añadir a contactos")
  of acLimparConversa: t("Limpar conversa", "Clear chat", "Vaciar chat")
  of acApagarConversa: t("Apagar conversa", "Delete chat", "Eliminar chat")
  of acArquivar: (if estaArquivada(info): t("Desarquivar", "Unarchive", "Desarchivar")
                  else: t("Arquivar", "Archive", "Archivar"))
  of acFixar: (if estaFixadaConv(info): t("Desafixar conversa", "Unpin chat", "Dejar de fijar el chat")
               else: t("Fixar conversa", "Pin chat", "Fijar chat"))
  of acSilenciar: (if estaSilenciada(info): t("Ativar notificações", "Turn on notifications", "Activar notificaciones")
                   else: t("Silenciar notificações", "Mute notifications", "Silenciar notificaciones"))
  of acAdicionarMembros: t("Adicionar membros", "Add members", "Añadir miembros")
  of acSairGrupo: t("Sair do grupo", "Leave group", "Salir del grupo")
  of acNenhuma: ""

proc rotuloMaisOpcoes(a: AcaoMaisOpcoes, info: ConversaInfo): string =
  ## Nomes do menu ⋮ do WhatsApp; Silenciar e Bloquear trocam de texto conforme o estado.
  case a
  of amoAdicionarMembros: t("Adicionar membros", "Add members", "Añadir miembros")
  of amoEditarNome: t("Editar nome", "Edit name", "Editar nombre")
  of amoEditarDescricao: t("Editar descrição", "Edit description", "Editar descripción")
  of amoMidia: t("Mídia do grupo", "Group media", "Multimedia del grupo")
  of amoTemporarias: t("Mensagens temporárias", "Disappearing messages", "Mensajes temporales")
  of amoPermissoes: t("Permissões do grupo", "Group permissions", "Permisos del grupo")
  of amoAdicionarComunidade: t("Adicionar grupo a uma comunidade", "Add group to a community", "Añadir grupo a una comunidad")
  of amoDenunciar: t("Denunciar", "Report", "Denunciar")
  of amoSairGrupo: t("Sair do grupo", "Leave group", "Salir del grupo")
  of amoAdicionarContato: t("Adicionar aos contatos", "Add to contacts", "Añadir a contactos")
  of amoPesquisar: t("Pesquisar", "Search", "Buscar")
  of amoSilenciar: (if estaSilenciada(info): t("Reativar notificações", "Turn notifications back on", "Volver a activar notificaciones")
                    else: t("Silenciar notificações", "Mute notifications", "Silenciar notificaciones"))
  of amoLimparConversa: t("Limpar conversa", "Clear chat", "Vaciar chat")
  of amoExportar: t("Exportar conversa", "Export chat", "Exportar chat")
  of amoBloquear: (if estaBloqueado(info): t("Desbloquear", "Unblock", "Desbloquear")
                   else: t("Bloquear", "Block", "Bloquear"))
  of amoNenhuma: ""

proc rotuloTemporaria(d: DuracaoTemporaria): string =
  case d
  of dtDesativadas: t("Desativadas", "Off", "Desactivadas")
  of dt24Horas: t("24 horas", "24 hours", "24 horas")
  of dt7Dias: t("7 dias", "7 days", "7 días")
  of dt90Dias: t("90 dias", "90 days", "90 días")
  of dtNenhuma: ""

proc rotuloDuracao(d: DuracaoSilencio): string =
  case d
  of ds8Horas: t("8 horas", "8 hours", "8 horas")
  of ds1Semana: t("1 semana", "1 week", "1 semana")
  of dsSempre: t("Sempre", "Always", "Siempre")
  of dsNenhuma: ""

proc adicionarCabecalho(hMenu: HMENU, texto: string) =
  ## Primeira linha do menu, só informativa (desabilitada), seguida de um separador. As setas
  ## começam nela, então o leitor de tela lê o nome da conversa antes das opções.
  discard AppendMenuW(hMenu, MF_STRING or MF_GRAYED, 0, texto)
  discard AppendMenuW(hMenu, MF_SEPARATOR, 0, nil)

proc acoesDaConversa*(info: ConversaInfo): seq[AcaoConversa] =
  ## Contato: Bloquear (e Adicionar aos contatos, se não estiver salvo). Grupo: sem essas duas.
  ## Limpar, Apagar, Arquivar e Silenciar valem para qualquer conversa; Fixar não vale para arquivada (como no WhatsApp).
  ## Apagar um grupo do qual você ainda participa sai dele antes (o WhatsApp só apaga grupo de que já saiu).
  ## Grupo ainda ativo: Sair do grupo e, havendo permissão, Adicionar membros.
  ## Primeiro de todos: Dados do contato / Dados do grupo (a mesma tela do cabeçalho da conversa).
  result.add acDados
  if not info.grupo:
    result.add acBloquear
    if not contatoSalvo(info): result.add acAdicionarContato
  result.add acLimparConversa
  result.add acApagarConversa
  result.add acArquivar
  if not info.arquivada: result.add acFixar
  result.add acSilenciar
  if podeAdicionarMembros(info): result.add acAdicionarMembros
  if podeSairDoGrupo(info): result.add acSairGrupo

proc perguntarLimpar*(pai: HWND, nome: string, apagarMidias: var bool, apagar = false, saiDoGrupo = false): bool =
  ## Diálogo "Limpar conversa" (ou "Apagar conversa", com apagar = true), como no WhatsApp: texto, caixa
  ## "apagar também as mídias" (desmarcada), botões Limpar/Apagar e Cancelar. Tab percorre texto -> caixa ->
  ## botão -> Cancelar. Esc cancela.
  const
    ID_LIMP_TEXTO  = 7001
    ID_LIMP_CHK    = 7002
    ID_LIMP_OK     = 7003
    ID_LIMP_CANCEL = 7004
  apagarMidias = false
  let titulo = if apagar: t("Apagar conversa", "Delete chat", "Eliminar chat")
               else: t("Limpar conversa", "Clear chat", "Vaciar chat")
  let dlg = criarDialogoModal(pai, titulo, 460, 250)
  if dlg == 0: return false
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let font = fontePadraoDialogo()
  let texto = if apagar and saiDoGrupo:
                t("Sair e apagar o grupo ", "Leave and delete the group ", "Salir y eliminar el grupo ") & nome &
                  t("? Você sairá do grupo, ele sai da lista de conversas e todas as mensagens serão apagadas deste aparelho e do WhatsApp.",
                    "? You will leave the group, it leaves the chat list, and all messages will be deleted from this device and from WhatsApp.",
                    "? Saldrás del grupo, desaparece de la lista de chats y todos los mensajes se eliminarán de este dispositivo y de WhatsApp.")
              elif apagar:
                t("Apagar a conversa com ", "Delete the chat with ", "Eliminar el chat con ") & nome &
                  t("? Ela sai da lista de conversas e todas as mensagens serão apagadas deste aparelho e do WhatsApp.",
                    "? It leaves the chat list and all messages will be deleted from this device and from WhatsApp.",
                    "? Desaparece de la lista de chats y todos los mensajes se eliminarán de este dispositivo y de WhatsApp.")
              else:
                t("Limpar a conversa com ", "Clear the chat with ", "Vaciar el chat con ") & nome &
                  t("? Todas as mensagens serão apagadas deste aparelho e do WhatsApp.",
                    "? All messages will be deleted from this device and from WhatsApp.",
                    "? Todos los mensajes se eliminarán de este dispositivo y de WhatsApp.")
  let edTexto = criarControleDlg(dlg, "EDIT", texto,
    WS_TABSTOP or (ES_MULTILINE or ES_READONLY).DWORD, 12, 12, cw - 24, 70, ID_LIMP_TEXTO, font, WS_EX_CLIENTEDGE)
  let chk = mkCheck(dlg, t("Apagar também as mídias desta conversa", "Also delete media from this chat", "Eliminar también los archivos de este chat"),
    12, 96, cw - 24, 26, ID_LIMP_CHK, false, font)
  let btnLimpar = criarControleDlg(dlg, "BUTTON", (if apagar: t("Apagar", "Delete", "Eliminar") else: t("Limpar", "Clear", "Vaciar")),
    WS_TABSTOP or BS_PUSHBUTTON, 12, 150, (cw - 36) div 2, 36, ID_LIMP_OK, font)
  let btnCancelar = criarControleDlg(dlg, "BUTTON", t("Cancelar", "Cancel", "Cancelar"),
    WS_TABSTOP or BS_PUSHBUTTON, 24 + (cw - 36) div 2, 150, (cw - 36) div 2, 36, ID_LIMP_CANCEL, font)

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(edTexto)
  falar(titulo & ". " & texto)

  var resultado = 0          # 0 = aberto, 1 = limpar, 2 = cancelar
  var msg: MSG
  while resultado == 0 and IsWindow(dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    let foco = GetFocus()
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      if msg.wParam == VK_ESCAPE or (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        resultado = 2
        break
      if msg.wParam == VK_RETURN or msg.wParam == VK_SPACE:
        if foco == btnLimpar:
          resultado = 1
          break
        if foco == btnCancelar:
          resultado = 2
          break
        if msg.wParam == VK_RETURN: continue       # Enter fora dos botões não faz nada
    if msg.message == WM_LBUTTONUP:
      if msg.hwnd == btnLimpar:
        resultado = 1
        break
      if msg.hwnd == btnCancelar:
        resultado = 2
        break
    if IsDialogMessage(dlg, msg.addr) != 0: continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)

  apagarMidias = isChecked(chk)
  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)
  resultado == 1

proc escolherAcaoLista*(pai: HWND): AcaoLista =
  ## Devolve a opção escolhida (alNenhuma = menu fechado com Esc).
  let hMenu = CreatePopupMenu()
  for a in AcaoLista:
    if a == alNenhuma: continue
    discard AppendMenuW(hMenu, MF_STRING, (BASE_LISTA + ord(a)).UINT_PTR, rotuloLista(a))
  falar(t("Menu de opções das conversas.", "Chat options menu.", "Menú de opciones de los chats."))
  let cmd = mostrarPopup(pai, hMenu)
  if cmd > BASE_LISTA and cmd <= BASE_LISTA + ord(high(AcaoLista)):
    return AcaoLista(cmd - BASE_LISTA)
  alNenhuma

proc escolherAcaoConversa*(pai: HWND, info: ConversaInfo, duracao: var DuracaoSilencio): AcaoConversa =
  ## Menu da tecla Aplicação. Silenciar abre um submenu de duração; com a conversa já silenciada o item
  ## vira "Ativar notificações" (volta acSilenciar com duracao = dsNenhuma).
  duracao = dsNenhuma
  let hMenu = CreatePopupMenu()
  let titulo = tituloMenuConversa(info)
  adicionarCabecalho(hMenu, titulo)
  for a in acoesDaConversa(info):
    if a == acSilenciar and not estaSilenciada(info):
      let hSub = CreatePopupMenu()
      for d in [ds8Horas, ds1Semana, dsSempre]:
        discard AppendMenuW(hSub, MF_STRING, (BASE_SILENCIO + ord(d)).UINT_PTR, rotuloDuracao(d))
      discard AppendMenuW(hMenu, MF_POPUP, cast[UINT_PTR](hSub), rotuloConversa(a, info))
    else:
      discard AppendMenuW(hMenu, MF_STRING, (BASE_CONV + ord(a)).UINT_PTR, rotuloConversa(a, info))
  falar(t("Opções. ", "Options. ", "Opciones. ") & titulo & ".")
  let cmd = mostrarPopup(pai, hMenu)
  if cmd > BASE_SILENCIO and cmd <= BASE_SILENCIO + ord(high(DuracaoSilencio)):
    duracao = DuracaoSilencio(cmd - BASE_SILENCIO)
    return acSilenciar
  if cmd > BASE_CONV and cmd <= BASE_CONV + ord(high(AcaoConversa)):
    return AcaoConversa(cmd - BASE_CONV)
  acNenhuma

proc escolherAcaoMaisOpcoes*(pai, ancora: HWND, info: ConversaInfo, propria: bool, grupo: GrupoPerfilUI,
                             duracao: var DuracaoSilencio, temporaria: var DuracaoTemporaria): AcaoMaisOpcoes =
  ## Botão "Mais opções" (⋮) do cabeçalho da conversa aberta. Abre logo abaixo do botão, com o 1º item
  ## selecionado; setas (ou Tab) andam sem dar a volta nas pontas, Enter escolhe, Esc fecha (amoNenhuma).
  ## Submenus: Silenciar (duração; com a conversa silenciada vira "Reativar notificações", duracao = dsNenhuma)
  ## e, em grupo, Mensagens temporárias (temporaria).
  duracao = dsNenhuma
  temporaria = dtNenhuma
  let acoes = acoesMaisOpcoes(info, propria, grupo)
  if acoes.len == 0: return amoNenhuma
  let hMenu = CreatePopupMenu()
  for a in acoes:
    if a == amoSilenciar and not estaSilenciada(info):
      let hSub = CreatePopupMenu()
      for d in [ds8Horas, ds1Semana, dsSempre]:
        discard AppendMenuW(hSub, MF_STRING, (BASE_SILENCIO + ord(d)).UINT_PTR, rotuloDuracao(d))
      discard AppendMenuW(hMenu, MF_POPUP, cast[UINT_PTR](hSub), rotuloMaisOpcoes(a, info))
    elif a == amoTemporarias:
      let hSub = CreatePopupMenu()
      for d in [dtDesativadas, dt24Horas, dt7Dias, dt90Dias]:
        # A opção em vigor vem marcada (o leitor de tela diz "marcado"), como o botão de opção do WhatsApp.
        let marca = if d == grupo.temporaria: MF_CHECKED else: MF_UNCHECKED
        discard AppendMenuW(hSub, (MF_STRING or marca).UINT, (BASE_TEMPORARIAS + ord(d)).UINT_PTR, rotuloTemporaria(d))
      discard AppendMenuW(hMenu, MF_POPUP, cast[UINT_PTR](hSub), rotuloMaisOpcoes(a, info))
    else:
      discard AppendMenuW(hMenu, MF_STRING, (BASE_MAIS_OPCOES + ord(a)).UINT_PTR, rotuloMaisOpcoes(a, info))
  falar(t("Mais opções. ", "More options. ", "Más opciones. ") & tituloMenuConversa(info) & ".")
  let cmd = mostrarPopup(pai, hMenu, ancora, semVolta = true)
  if cmd > BASE_SILENCIO and cmd <= BASE_SILENCIO + ord(high(DuracaoSilencio)):
    duracao = DuracaoSilencio(cmd - BASE_SILENCIO)
    return amoSilenciar
  if cmd > BASE_TEMPORARIAS and cmd <= BASE_TEMPORARIAS + ord(high(DuracaoTemporaria)):
    temporaria = DuracaoTemporaria(cmd - BASE_TEMPORARIAS)
    return amoTemporarias
  if cmd > BASE_MAIS_OPCOES and cmd <= BASE_MAIS_OPCOES + ord(high(AcaoMaisOpcoes)):
    return AcaoMaisOpcoes(cmd - BASE_MAIS_OPCOES)
  amoNenhuma

proc escolherDuracaoTemporaria*(pai, ancora: HWND, atual = dtNenhuma): DuracaoTemporaria =
  ## "Mensagens temporárias" fora do Mais opções (Dados do contato e Dados do grupo): Desativadas, 24 horas,
  ## 7 dias, 90 dias; a opção em vigor vem marcada. Esc = dtNenhuma.
  let hMenu = CreatePopupMenu()
  adicionarCabecalho(hMenu, t("Mensagens temporárias", "Disappearing messages", "Mensajes temporales") &
                     (if atual != dtNenhuma: ": " & textoTemporaria(atual) else: ""))
  for d in [dtDesativadas, dt24Horas, dt7Dias, dt90Dias]:
    let marca = if d == atual: MF_CHECKED else: MF_UNCHECKED
    discard AppendMenuW(hMenu, (MF_STRING or marca).UINT, (BASE_TEMPORARIAS + ord(d)).UINT_PTR, rotuloTemporaria(d))
  falar(t("Mensagens temporárias.", "Disappearing messages.", "Mensajes temporales."))
  let cmd = mostrarPopup(pai, hMenu, ancora, semVolta = true)
  if cmd > BASE_TEMPORARIAS and cmd <= BASE_TEMPORARIAS + ord(high(DuracaoTemporaria)):
    DuracaoTemporaria(cmd - BASE_TEMPORARIAS)
  else: dtNenhuma
