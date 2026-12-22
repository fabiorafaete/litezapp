## Menus da tela de conversas: (1) "Mais opções das conversas" (botão que se alcança com Shift+Tab a partir
## da pesquisa) e (2) menu da tecla Aplicação sobre uma conversa da lista.
## Aqui fica só a interface e QUAIS itens aparecem; o estado e a execução estão em chat_menu_actions.nim.
## O popup é o mesmo das mensagens (message_popup.mostrarPopup): Tab/Shift+Tab andam como as setas.
import winim/lean
from std/times import epochTime
import accessibility, winutil, chat_list, chat_batches, message_popup, chat_menu_actions, group_rules, question_dialog, i18n,
  shortcut_names, shortcut_rules

const
  BASE_LISTA = 3000
  BASE_CONV = 3100
  BASE_SILENCIO = 3200
  BASE_MAIS_OPCOES = 3300
  BASE_TEMPORARIAS = 3400
  BASE_MARKED = 3500

proc rotuloLista(a: AcaoLista): string =
  case a
  of alNovoGrupo: t("Novo grupo", "New group", "Nuevo grupo")
  of alNovaComunidade: t("Nova comunidade", "New community", "Nueva comunidad")
  of alAbrirLinkWhatsApp: t("Abrir link do WhatsApp", "Open WhatsApp link", "Abrir enlace de WhatsApp")
  of alMarcarTodasLidas: t("Marcar todas como lidas", "Mark all as read", "Marcar todas como leídas")
  of alFavoritas: t("Mensagens favoritas", "Starred messages", "Mensajes destacados")
  of alNenhuma: ""

proc rotuloConversa(a: AcaoConversa, info: ConversaInfo): string =
  case a
  of acDados: (if info.comunidade: t("Dados da comunidade", "Community info", "Datos de la comunidad")
               elif info.grupo: t("Dados do grupo", "Group info", "Datos del grupo")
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
  of acMarkRead: (if info.unread: t("Marcar como lida", "Mark as read", "Marcar como leído")
                  else: t("Marcar como não lida", "Mark as unread", "Marcar como no leído"))
  of acAdicionarMembros: t("Adicionar membros", "Add members", "Añadir miembros")
  of acSairGrupo: t("Sair do grupo", "Leave group", "Salir del grupo")
  of acTranscreverSozinha: t("Transcrever mensagens de voz automaticamente", "Transcribe voice messages automatically", "Transcribir mensajes de voz automáticamente")
  of acTrancar: (if info.trancada: t("Destrancar conversa", "Unlock chat", "Desbloquear chat")
                 else: t("Trancar conversa", "Lock chat", "Bloquear chat"))
  of acNenhuma: ""

proc rotuloMaisOpcoes(a: AcaoMaisOpcoes, info: ConversaInfo): string =
  ## Nomes do menu ⋮ do WhatsApp; Silenciar e Bloquear trocam de texto conforme o estado.
  case a
  of amoAdicionarMembros: t("Adicionar membros", "Add members", "Añadir miembros")
  of amoEditarNome: t("Editar nome", "Edit name", "Editar nombre")
  of amoEditarDescricao: t("Editar descrição", "Edit description", "Editar descripción")
  of amoMidia: t("Mídia, links e documentos", "Media, links and documents", "Multimedia, enlaces y documentos")
  of amoTemporarias: t("Mensagens temporárias", "Disappearing messages", "Mensajes temporales")
  of amoPermissoes: t("Permissões do grupo", "Group permissions", "Permisos del grupo")
  of amoAdicionarComunidade: t("Adicionar grupo a uma comunidade", "Add group to a community", "Añadir grupo a una comunidad")
  of amoSairGrupo: t("Sair do grupo", "Leave group", "Salir del grupo") & menuKeys(saLeave)
  of amoTranscreverSozinha: t("Transcrever mensagens de voz automaticamente", "Transcribe voice messages automatically", "Transcribir mensajes de voz automáticamente")
  of amoAdicionarContato: t("Adicionar aos contatos", "Add to contacts", "Añadir a contactos")
  of amoPesquisar: t("Pesquisar", "Search", "Buscar")
  of amoSilenciar: (if estaSilenciada(info): t("Reativar notificações", "Turn notifications back on", "Volver a activar notificaciones")
                    else: t("Silenciar notificações", "Mute notifications", "Silenciar notificaciones"))
  of amoLimparConversa: t("Limpar conversa", "Clear chat", "Vaciar chat") & menuKeys(saClearChat)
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
  discard AppendMenuW(hMenu, MF_STRING or MF_GRAYED, 0, escaparTecla(texto))
  discard AppendMenuW(hMenu, MF_SEPARATOR, 0, nil)

proc keysOfAction(a: AcaoConversa): string =
  case a
  of acLimparConversa: menuKeys(saClearChat)
  of acApagarConversa: menuKeys(saDeleteChat)
  of acSairGrupo: menuKeys(saLeave)
  else: ""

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
  result.add acMarkRead
  if mostraTranscreverSozinha(info): result.add acTranscreverSozinha
  result.add acTrancar
  if podeAdicionarMembros(info): result.add acAdicionarMembros
  if podeSairDoGrupo(info): result.add acSairGrupo

proc perguntarLimpar*(pai: HWND, nome: string, apagarMidias: var bool, apagar = false, saiDoGrupo = false,
                      count = 1, gruposMantidos = 0): bool =
  ## Diálogo "Limpar conversa" (ou "Apagar conversa", com apagar = true), como no WhatsApp: pergunta, campo
  ## "Informação", caixa "apagar também as mídias" (desmarcada), botões Limpar/Apagar e Cancelar. Tab percorre
  ## campo -> caixa -> botão -> Cancelar. Esc cancela. `count` > 1: as conversas marcadas na lista.
  let several = count > 1 or nome.len == 0
  const
    ID_LIMP_CHK    = 7002
    ID_LIMP_OK     = 7003
    ID_LIMP_CANCEL = 7004
  apagarMidias = false
  let titulo = if several and apagar: t("Apagar conversas", "Delete chats", "Eliminar chats")
               elif several: t("Limpar conversas", "Clear chats", "Vaciar chats")
               elif apagar: t("Apagar conversa", "Delete chat", "Eliminar chat")
               else: t("Limpar conversa", "Clear chat", "Vaciar chat")
  let dlg = criarDialogoModal(pai, titulo, 460, 290)
  if dlg == 0: return false
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let font = fontePadraoDialogo()
  let pergunta = if several:
                   (if apagar: t("Apagar ", "Delete ", "¿Eliminar ") else: t("Limpar ", "Clear ", "¿Vaciar ")) & chatsText(count) & "?"
                 elif apagar and saiDoGrupo:
                   t("Sair e apagar o grupo ", "Leave and delete the group ", "¿Salir y eliminar el grupo ") & nome & "?"
                 elif apagar:
                   t("Apagar a conversa com ", "Delete the chat with ", "¿Eliminar el chat con ") & nome & "?"
                 else:
                   t("Limpar a conversa com ", "Clear the chat with ", "¿Vaciar el chat con ") & nome & "?"
  let informacao = if several and apagar:
                     t("Elas saem da lista de conversas e todas as mensagens serão apagadas deste aparelho e do WhatsApp.",
                       "They leave the chat list and all messages will be deleted from this device and from WhatsApp.",
                       "Desaparecen de la lista de chats y todos los mensajes se eliminarán de este dispositivo y de WhatsApp.") &
                     (if gruposMantidos > 0:
                        t(" Os grupos de que você participa ficam como estão: para apagar um grupo, saia dele primeiro.",
                          " The groups you're in stay as they are: to delete a group, leave it first.",
                          " Los grupos de los que formas parte quedan como están: para eliminar un grupo, sal de él primero.")
                      else: "")
                   elif apagar and saiDoGrupo:
                     t("Você sairá do grupo, ele sai da lista de conversas e todas as mensagens serão apagadas deste aparelho e do WhatsApp.",
                       "You will leave the group, it leaves the chat list, and all messages will be deleted from this device and from WhatsApp.",
                       "Saldrás del grupo, desaparece de la lista de chats y todos los mensajes se eliminarán de este dispositivo y de WhatsApp.")
                   elif apagar:
                     t("Ela sai da lista de conversas e todas as mensagens serão apagadas deste aparelho e do WhatsApp.",
                       "It leaves the chat list and all messages will be deleted from this device and from WhatsApp.",
                       "Desaparece de la lista de chats y todos los mensajes se eliminarán de este dispositivo y de WhatsApp.")
                   else:
                     t("Todas as mensagens serão apagadas deste aparelho e do WhatsApp.",
                       "All messages will be deleted from this device and from WhatsApp.",
                       "Todos los mensajes se eliminarán de este dispositivo y de WhatsApp.")
  let campo = addQuestionText(dlg, pergunta, informacao, cw - 24, 64, font)
  let chk = mkCheck(dlg, (if several: t("Apagar também as mídias destas conversas", "Also delete media from these chats", "Eliminar también los archivos de estos chats")
                          else: t("Apagar também as mídias desta conversa", "Also delete media from this chat", "Eliminar también los archivos de este chat")),
    12, 148, cw - 24, 26, ID_LIMP_CHK, false, font)
  let btnLimpar = criarControleDlg(dlg, "BUTTON", (if apagar: t("Apagar", "Delete", "Eliminar") else: t("Limpar", "Clear", "Vaciar")),
    WS_TABSTOP or BS_PUSHBUTTON, 12, 188, (cw - 36) div 2, 36, ID_LIMP_OK, font)
  let btnCancelar = criarControleDlg(dlg, "BUTTON", t("Cancelar", "Cancel", "Cancelar"),
    WS_TABSTOP or BS_PUSHBUTTON, 24 + (cw - 36) div 2, 188, (cw - 36) div 2, 36, ID_LIMP_CANCEL, font)

  result = runQuestion(pai, dlg, campo, btnLimpar, btnCancelar)
  apagarMidias = isChecked(chk)
  closeQuestion(pai, dlg)

type EscolhaLimparTodas* = object
  noWhatsapp*: bool        ## também nos outros aparelhos
  apagarConversas*: bool   ## as conversas saem da lista (senão só as mensagens saem)
  apagarMidias*: bool      ## apaga as mídias baixadas neste computador

proc perguntarLimparTodas*(pai: HWND, tamanhoMidias: string, escolha: var EscolhaLimparTodas): bool =
  ## Diálogo "Limpar todas as conversas" (Configurações, aba Mídia). Dois quadros de caixas de seleção,
  ## cada um com uma parada de Tab e as setas dentro dele; o Espaço marca. "Onde limpar": uma das duas, como em
  ## "Fixar mensagem" (marcar uma desmarca a outra; "Só neste computador" vem marcada). "Apagar também": as
  ## conversas da lista e as mídias, com o espaço que ocupam. Depois, Limpar/Cancelar. Esc cancela.
  const
    ID_TODAS_QUADRO    = 7012
    ID_TODAS_AQUI      = 7013
    ID_TODAS_TUDO      = 7014
    ID_TODAS_OK        = 7015
    ID_TODAS_CANCEL    = 7016
    ID_TODAS_CONVERSAS = 7017
    ID_TODAS_MIDIAS    = 7018
    ID_TODAS_QUADRO2   = 7019
  escolha = EscolhaLimparTodas()
  let titulo = t("Limpar todas as conversas", "Clear all chats", "Vaciar todos los chats")
  let dlg = criarDialogoModal(pai, titulo, 500, 310)
  if dlg == 0: return false
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let font = fontePadraoDialogo()
  # Cada quadro: só a primeira caixa tem Tab e as setas passam para a outra (o Windows pula o quadro, que não
  # recebe foco). WS_GROUP no quadro seguinte e no Limpar fecha o grupo de cima.
  discard criarControleDlg(dlg, "BUTTON", t("Onde limpar", "Where to clear", "Dónde vaciar"),
    BS_GROUPBOX, 12, 8, cw - 24, 88, ID_TODAS_QUADRO, font)
  let chkAqui = criarControleDlg(dlg, "BUTTON",
    t("Só neste computador", "On this computer only", "Solo en este equipo"),
    WS_GROUP or WS_TABSTOP or BS_AUTOCHECKBOX, 24, 30, cw - 48, 26, ID_TODAS_AQUI, font)
  let chkTudo = criarControleDlg(dlg, "BUTTON",
    t("Neste computador e nos outros aparelhos", "On this computer and other devices",
      "En este equipo y en los otros dispositivos"),
    BS_AUTOCHECKBOX, 24, 60, cw - 48, 26, ID_TODAS_TUDO, font)
  setChecked(chkAqui, true)
  discard criarControleDlg(dlg, "BUTTON", t("Apagar também", "Also delete", "Eliminar también"),
    WS_GROUP or BS_GROUPBOX, 12, 104, cw - 24, 88, ID_TODAS_QUADRO2, font)
  let chkConversas = criarControleDlg(dlg, "BUTTON",
    t("As conversas da lista de conversas", "The chats in the chat list", "Los chats de la lista de chats"),
    WS_TABSTOP or BS_AUTOCHECKBOX, 24, 126, cw - 48, 26, ID_TODAS_CONVERSAS, font)
  let chkMidias = criarControleDlg(dlg, "BUTTON",
    t("Todas as mídias baixadas neste computador", "All media downloaded to this computer",
      "Todos los archivos descargados en este equipo") &
      (if tamanhoMidias.len > 0: " (" & tamanhoMidias & ")" else: ""),
    BS_AUTOCHECKBOX, 24, 156, cw - 48, 26, ID_TODAS_MIDIAS, font)
  # WS_GROUP no Limpar fecha o grupo das caixas.
  let btnLimpar = criarControleDlg(dlg, "BUTTON", t("Limpar", "Clear", "Vaciar"),
    WS_GROUP or WS_TABSTOP or BS_PUSHBUTTON, 12, 206, (cw - 36) div 2, 36, ID_TODAS_OK, font)
  let btnCancelar = criarControleDlg(dlg, "BUTTON", t("Cancelar", "Cancel", "Cancelar"),
    WS_TABSTOP or BS_PUSHBUTTON, 24 + (cw - 36) div 2, 206, (cw - 36) div 2, 36, ID_TODAS_CANCEL, font)

  proc soUmaOpcao(h: HWND) =
    ## Como em "Fixar mensagem": marcar uma opção de "Onde limpar" desmarca a outra.
    if h == chkAqui and isChecked(chkAqui): setChecked(chkTudo, false)
    elif h == chkTudo and isChecked(chkTudo): setChecked(chkAqui, false)
  proc temOndeLimpar(): bool =
    result = isChecked(chkAqui) or isChecked(chkTudo)
    if not result:
      falar(t("Marque onde limpar com a barra de espaço.", "Check where to clear with the space bar.",
        "Marca dónde vaciar con la barra espaciadora."))

  result = runQuestion(pai, dlg, chkAqui, btnLimpar, btnCancelar,
                       onToggle = soUmaOpcao, mayConfirm = temOndeLimpar)
  escolha.noWhatsapp = isChecked(chkTudo)
  escolha.apagarConversas = isChecked(chkConversas)
  escolha.apagarMidias = isChecked(chkMidias)
  closeQuestion(pai, dlg)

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

proc escolherAcaoConversa*(pai: HWND, info: ConversaInfo, duracao: var DuracaoSilencio, showKeys = true): AcaoConversa =
  ## Menu da tecla Aplicação. Silenciar abre um submenu de duração; com a conversa já silenciada o item
  ## vira "Ativar notificações" (volta acSilenciar com duracao = dsNenhuma). `showKeys` = false in the Calls tab, where
  ## the same keys act on the call.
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
    elif a == acTranscreverSozinha:
      # Marcado quando a conversa já transcreve sozinha: o leitor de tela diz "marcado".
      let marca = if transcreveSozinhaMarcada(info): MF_CHECKED else: MF_UNCHECKED
      discard AppendMenuW(hMenu, (MF_STRING or marca).UINT, (BASE_CONV + ord(a)).UINT_PTR, rotuloConversa(a, info))
    else:
      discard AppendMenuW(hMenu, MF_STRING, (BASE_CONV + ord(a)).UINT_PTR,
                          rotuloConversa(a, info) & (if showKeys: keysOfAction(a) else: ""))
  falar(t("Opções. ", "Options. ", "Opciones. ") & titulo & ".")
  let cmd = mostrarPopup(pai, hMenu)
  if cmd > BASE_SILENCIO and cmd <= BASE_SILENCIO + ord(high(DuracaoSilencio)):
    duracao = DuracaoSilencio(cmd - BASE_SILENCIO)
    return acSilenciar
  if cmd > BASE_CONV and cmd <= BASE_CONV + ord(high(AcaoConversa)):
    return AcaoConversa(cmd - BASE_CONV)
  acNenhuma

proc markedLabel(a: ChatsAction): string =
  case a
  of caArchive: t("Arquivar", "Archive", "Archivar")
  of caUnarchive: t("Desarquivar", "Unarchive", "Desarchivar")
  of caPin: t("Fixar conversas", "Pin chats", "Fijar chats")
  of caUnpin: t("Desafixar conversas", "Unpin chats", "Dejar de fijar los chats")
  of caMute: t("Silenciar notificações", "Mute notifications", "Silenciar notificaciones")
  of caUnmute: t("Ativar notificações", "Turn on notifications", "Activar notificaciones")
  of caRead: t("Marcar como lidas", "Mark as read", "Marcar como leídos")
  of caUnread: t("Marcar como não lidas", "Mark as unread", "Marcar como no leídos")
  of caLock: t("Trancar conversas", "Lock chats", "Bloquear chats")
  of caUnlock: t("Destrancar conversas", "Unlock chats", "Desbloquear chats")
  of caClear: t("Limpar conversas", "Clear chats", "Vaciar chats") & menuKeys(saClearChat)
  of caDelete: t("Apagar conversas", "Delete chats", "Eliminar chats") & menuKeys(saDeleteChat)
  of caNone: ""

proc chooseMarkedAction*(pai: HWND, marked: openArray[Chat], duracao: var DuracaoSilencio): ChatsAction =
  ## Menu of the chats marked in the list. Only what changes at least one of them; Esc = caNone.
  duracao = dsNenhuma
  let hMenu = CreatePopupMenu()
  let title = if marked.len == 1: t("1 conversa selecionada", "1 chat selected", "1 chat seleccionado")
              else: $marked.len & t(" conversas selecionadas", " chats selected", " chats seleccionados")
  adicionarCabecalho(hMenu, title)
  for a in actionsFor(marked, int64(epochTime())):
    if a == caMute:
      let hSub = CreatePopupMenu()
      for d in [ds8Horas, ds1Semana, dsSempre]:
        discard AppendMenuW(hSub, MF_STRING, (BASE_SILENCIO + ord(d)).UINT_PTR, rotuloDuracao(d))
      discard AppendMenuW(hMenu, MF_POPUP, cast[UINT_PTR](hSub), markedLabel(a))
    else:
      discard AppendMenuW(hMenu, MF_STRING, (BASE_MARKED + ord(a)).UINT_PTR, markedLabel(a))
  falar(t("Opções. ", "Options. ", "Opciones. ") & title & ".")
  let cmd = mostrarPopup(pai, hMenu)
  if cmd > BASE_SILENCIO and cmd <= BASE_SILENCIO + ord(high(DuracaoSilencio)):
    duracao = DuracaoSilencio(cmd - BASE_SILENCIO)
    return caMute
  if cmd > BASE_MARKED and cmd <= BASE_MARKED + ord(high(ChatsAction)): return ChatsAction(cmd - BASE_MARKED)
  caNone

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
    elif a == amoTranscreverSozinha:
      let marca = if transcreveSozinhaMarcada(info): MF_CHECKED else: MF_UNCHECKED
      discard AppendMenuW(hMenu, (MF_STRING or marca).UINT, (BASE_MAIS_OPCOES + ord(a)).UINT_PTR, rotuloMaisOpcoes(a, info))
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
