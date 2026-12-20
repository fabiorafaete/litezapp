## Janela acessível "Nova conversa" (pesquisa de contatos salvos, botão Novo contato, editar e remover).
import winim/lean
import std/strutils
import accessibility, winutil, wppapi, message_popup, contact_rules, chat_menu_actions, i18n

const
  ID_NC_LBL_BUSCA    = 9601
  ID_NC_BUSCA        = 9602
  ID_NC_LISTA        = 9603
  ID_NC_BTN_NOVO     = 9604
  ID_NC_LBL_CONTAGEM = 9605
  ID_NC_FORM_TIT     = 9610
  ID_NC_LBL_NUM    = 9611
  ID_NC_ED_NUM     = 9612
  ID_NC_LBL_NOME   = 9613
  ID_NC_ED_NOME    = 9614
  ID_NC_LBL_SOBRE  = 9615
  ID_NC_ED_SOBRE   = 9616
  ID_NC_BTN_ADD    = 9617

  MENU_CONTATO_EDITAR     = 3301
  MENU_CONTATO_REMOVER    = 3302
  MENU_CONTATO_BLOQUEAR   = 3303
  MSG_LB_ITEMFROMPOINT    = 0x01A9.UINT
  TIMER_BUSCA_NC          = 1.UINT_PTR
  ATRASO_ANUNCIO_BUSCA_MS = 450.UINT

type
  CbAbrirChat* = proc(jid, nome: string) {.closure.}
  CbSalvarLocal* = proc(idAnterior, jid, nomeCompleto: string) {.closure.}
  CbRemoverLocal* = proc(jid: string) {.closure.}

  EntradaVisivel = object
    item: ItemContatoUi
    sintetico: bool

  ValidatedContact = typeof(validarCamposContato("", "", ""))

  ## Everything one open "New chat" window needs. Created per call, so nothing leaks to the next one.
  NewChatDialog = ref object
    parent, dlg: HWND
    countryCode: string
    directAdd: bool                 ## opened only to add one contact (no search list)
    onOpenChat: CbAbrirChat
    onSaveLocal: CbSalvarLocal
    onRemoveLocal: CbRemoverLocal
    lblSearch, edSearch, lblCount, lstContacts, btnNewContact: HWND
    lblFormTitle, lblNumber, edNumber, lblFirstName, edFirstName, lblLastName, edLastName, btnSave: HWND
    searchControls, formControls, formTabOrder: seq[HWND]
    inForm, editing, finished: bool
    editedId, chosenJid, chosenName: string
    directConfirmation: string      ## spoken after the window closes, when `directAdd`
    previousFocus: HWND
    visible: seq[EntradaVisivel]    ## same order as the rows of lstContacts
    lastAnnouncedTotal: int
    lastFilter: string

var
  dlgAtual: HWND = 0
  fechouPeloX = false
  procDlgAnt: LONG_PTR = 0
  itensAtuais: seq[ItemContatoUi]
  preparados: seq[ContatoPreparado]   ## itensAtuais ordenados/deduplicados para a busca
  preparadosSujos = true
  precisaRecarregar = false

proc wndProcNovaConv(hwnd: HWND, msg: UINT, wp: WPARAM, lp: LPARAM): LRESULT {.stdcall.} =
  if msg == WM_CLOSE:
    fechouPeloX = true
    return 0
  CallWindowProcW(cast[WNDPROC](procDlgAnt), hwnd, msg, wp, lp)

proc atualizarContatosNovaConversa*(novos: seq[ItemContatoUi]) =
  if dlgAtual == 0 or IsWindow(dlgAtual) == 0: return
  if novos == itensAtuais: return     # a agenda chegou igual: não refaz a lista nem anuncia de novo
  itensAtuais = novos
  preparadosSujos = true
  precisaRecarregar = true

proc notificarResultadoContato*(ok: bool, acao, jid, nome, msgErro: string) =
  if not ok and msgErro.len > 0:
    falar(msgErro)

# ---------------------------------------------------------------------------------------------
# Controls
# ---------------------------------------------------------------------------------------------

proc createSearchControls(d: NewChatDialog, cw, ch: int, font: HFONT) =
  d.lblSearch = criarControleDlg(d.dlg, "STATIC", t("Pesquisar contatos", "Search contacts", "Buscar contactos"), SS_LEFT,
    14, 12, cw - 28, 22, ID_NC_LBL_BUSCA, font)
  d.edSearch = criarControleDlg(d.dlg, "EDIT", "",
    WS_TABSTOP or ES_AUTOHSCROLL, 14, 36, cw - 28, 28, ID_NC_BUSCA, font, WS_EX_CLIENTEDGE)
  d.lblCount = criarControleDlg(d.dlg, "STATIC", "", SS_LEFT,
    14, 68, cw - 28, 20, ID_NC_LBL_CONTAGEM, font)
  d.lstContacts = criarControleDlg(d.dlg, "LISTBOX", "",
    WS_TABSTOP or WS_VSCROLL or LBS_NOINTEGRALHEIGHT,
    14, 92, cw - 28, ch - 146, ID_NC_LISTA, font, WS_EX_CLIENTEDGE)
  definirNomeAcessivel(d.lstContacts, t("Contatos", "Contacts", "Contactos"))
  d.btnNewContact = criarControleDlg(d.dlg, "BUTTON", t("Novo contato", "New contact", "Nuevo contacto"),
    WS_TABSTOP or BS_PUSHBUTTON, 14, ch - 44, 160, 32, ID_NC_BTN_NOVO, font)
  d.searchControls = @[d.lblSearch, d.edSearch, d.lblCount, d.lstContacts, d.btnNewContact]
  d.previousFocus = d.edSearch

proc createFormControls(d: NewChatDialog, cw: int, font: HFONT) =
  d.lblFormTitle = criarControleDlg(d.dlg, "STATIC", t("Novo contato", "New contact", "Nuevo contacto"), SS_LEFT,
    14, 14, cw - 28, 24, ID_NC_FORM_TIT, font)
  d.lblNumber = criarControleDlg(d.dlg, "STATIC", t("Número (", "Number (", "Número (") & d.countryCode &
    t(" ou código do país e número)", " or country code and number)", " o código del país y número)"), SS_LEFT,
    14, 48, cw - 28, 22, ID_NC_LBL_NUM, font)
  d.edNumber = criarControleDlg(d.dlg, "EDIT", "",
    WS_TABSTOP or ES_AUTOHSCROLL, 14, 72, cw - 28, 28, ID_NC_ED_NUM, font, WS_EX_CLIENTEDGE)
  d.lblFirstName = criarControleDlg(d.dlg, "STATIC", t("Nome", "First name", "Nombre"), SS_LEFT,
    14, 112, cw - 28, 22, ID_NC_LBL_NOME, font)
  d.edFirstName = criarControleDlg(d.dlg, "EDIT", "",
    WS_TABSTOP or ES_AUTOHSCROLL, 14, 136, cw - 28, 28, ID_NC_ED_NOME, font, WS_EX_CLIENTEDGE)
  d.lblLastName = criarControleDlg(d.dlg, "STATIC", t("Sobrenome", "Last name", "Apellido"), SS_LEFT,
    14, 176, cw - 28, 22, ID_NC_LBL_SOBRE, font)
  d.edLastName = criarControleDlg(d.dlg, "EDIT", "",
    WS_TABSTOP or ES_AUTOHSCROLL, 14, 200, cw - 28, 28, ID_NC_ED_SOBRE, font, WS_EX_CLIENTEDGE)
  d.btnSave = criarControleDlg(d.dlg, "BUTTON", t("Adicionar", "Add", "Añadir"),
    WS_TABSTOP or BS_DEFPUSHBUTTON, 14, 246, 150, 34, ID_NC_BTN_ADD, font)
  d.formControls = @[d.lblFormTitle, d.lblNumber, d.edNumber, d.lblFirstName, d.edFirstName,
                     d.lblLastName, d.edLastName, d.btnSave]
  d.formTabOrder = @[d.edNumber, d.edFirstName, d.edLastName, d.btnSave]

proc toggleGroup(d: NewChatDialog, hs: openArray[HWND], ativo: bool) =
  let cmd = (if ativo: SW_SHOW else: SW_HIDE).int32
  let en: WINBOOL = if ativo: TRUE else: FALSE
  for h in hs:
    discard EnableWindow(h, en)
    discard ShowWindow(h, cmd)
  darTeclas(d.dlg)

# ---------------------------------------------------------------------------------------------
# Contact list
# ---------------------------------------------------------------------------------------------

proc announceListItem(d: NewChatDialog) =
  if leitorDeTelaAtivo(): return
  let i = SendMessageW(d.lstContacts, LB_GETCURSEL, 0, 0).int
  if i >= 0: falar(listaTexto(d.lstContacts, i))

proc targetKey(d: NewChatDialog, jidPreferido: string): string =
  ## Key of the contact that must stay selected: the preferred one, or the row selected now.
  let selAntes = SendMessageW(d.lstContacts, LB_GETCURSEL, 0, 0).int
  let jidAlvo = if jidPreferido.len > 0: jidPreferido
                elif selAntes >= 0 and selAntes < d.visible.len: d.visible[selAntes].item.jid
                else: ""
  chaveCanonicaContato(jidAlvo)

proc addTypedNumber(d: NewChatDialog, qDig: string) =
  ## A complete number that is not a saved contact becomes the last row of the list.
  if qDig.len < 8: return
  let chNum = chaveCanonicaContato(qDig & "@c.us")
  var jaTem = false
  for v in d.visible:
    if chaveCanonicaContato(v.item.jid) == chNum:
      jaTem = true
      break
  if not jaTem:
    let rotNum = "+" & qDig
    listaAdicionar(d.lstContacts, rotNum)
    d.visible.add EntradaVisivel(
      item: ItemContatoUi(jid: qDig & "@c.us", digitos: qDig, nomeCompleto: rotNum),
      sintetico: true)

proc fillContactList(d: NewChatDialog, jidPreferido: string = "") =
  let qRaw = getWinText(d.edSearch).strip()
  var qDig = ""
  for ch in qRaw:
    if ch in Digits: qDig.add ch

  let chAlvo = d.targetKey(jidPreferido)

  if preparadosSujos:
    preparados = prepararContatosSalvos(itensAtuais)
    preparadosSujos = false
  let filtrados = filtrarPreparados(preparados, qRaw)
  discard SendMessageW(d.lstContacts, WM_SETREDRAW, 0, 0)
  discard SendMessageW(d.lstContacts, LB_RESETCONTENT, 0, 0)
  discard SendMessageW(d.lstContacts, LB_INITSTORAGE, WPARAM(filtrados.len + 1), LPARAM((filtrados.len + 1) * 64))
  d.visible.setLen(0)
  var selNova = 0
  for it in filtrados:
    let ch = chaveCanonicaContato(it.jid)
    if chAlvo.len > 0 and ch == chAlvo: selNova = d.visible.len
    listaAdicionar(d.lstContacts, it.nomeCompleto)
    d.visible.add EntradaVisivel(item: it, sintetico: false)

  d.addTypedNumber(qDig)

  if d.visible.len > 0:
    discard SendMessageW(d.lstContacts, LB_SETCURSEL, selNova.WPARAM, 0)
  setWinText(d.lblCount, textoContagemContatos(d.visible.len))
  discard SendMessageW(d.lstContacts, WM_SETREDRAW, 1, 0)
  discard InvalidateRect(d.lstContacts, nil, TRUE)

proc syncFilter(d: NewChatDialog) =
  if d.inForm: return
  let atual = getWinText(d.edSearch)
  if atual != d.lastFilter:
    d.lastFilter = atual
    d.fillContactList()
    d.lastAnnouncedTotal = d.visible.len
    discard SetTimer(d.dlg, TIMER_BUSCA_NC, ATRASO_ANUNCIO_BUSCA_MS, nil)

proc currentContact(d: NewChatDialog, ent: var EntradaVisivel): bool =
  let idx = SendMessageW(d.lstContacts, LB_GETCURSEL, 0, 0).int
  if idx < 0 or idx >= d.visible.len: return false
  ent = d.visible[idx]
  true

proc confirmContact(d: NewChatDialog) =
  var ent: EntradaVisivel
  if d.currentContact(ent):
    d.chosenJid = ent.item.jid
    d.chosenName = ent.item.nomeCompleto
    d.finished = true
  else:
    falar(t("Nenhum contato selecionado.", "No contact selected.", "Ningún contacto seleccionado."))

# ---------------------------------------------------------------------------------------------
# Contact form (add and edit)
# ---------------------------------------------------------------------------------------------

proc formFocusText(d: NewChatDialog, h: HWND): string =
  if h == d.edNumber: t("Número: ", "Number: ", "Número: ") & getWinText(d.edNumber)
  elif h == d.edFirstName: t("Nome: ", "First name: ", "Nombre: ") & getWinText(d.edFirstName)
  elif h == d.edLastName: t("Sobrenome: ", "Last name: ", "Apellido: ") & getWinText(d.edLastName)
  elif h == d.btnSave: getWinText(d.btnSave)
  else: ""

proc openForm(d: NewChatDialog, modoEdicao: bool, alvo: ItemContatoUi = ItemContatoUi()) =
  let f = GetFocus()
  if f in [d.lstContacts, d.edSearch]: d.previousFocus = f
  discard KillTimer(d.dlg, TIMER_BUSCA_NC)
  d.inForm = true
  d.editing = modoEdicao
  d.editedId = if modoEdicao: alvo.jid else: ""
  d.toggleGroup(d.formControls, true)

  if modoEdicao:
    setWinText(d.lblFormTitle, t("Editar contato", "Edit contact", "Editar contacto"))
    setWinText(d.btnSave, t("Salvar", "Save", "Guardar"))
    let (nm, sb) = if alvo.nome.len > 0: (alvo.nome, alvo.sobrenome)
                   else: dividirNomeSobrenome(alvo.nomeCompleto)
    setWinText(d.edNumber, if alvo.digitos.len > 0: "+" & alvo.digitos else: alvo.jid)
    setWinText(d.edFirstName, nm)
    setWinText(d.edLastName, sb)
  else:
    setWinText(d.lblFormTitle, t("Novo contato", "New contact", "Nuevo contacto"))
    setWinText(d.btnSave, t("Adicionar", "Add", "Añadir"))
    setWinText(d.edNumber, numeroInicialNovoContato(getWinText(d.edSearch), d.countryCode))
    setWinText(d.edFirstName, "")
    setWinText(d.edLastName, "")

  discard SetFocus(d.edNumber)
  d.toggleGroup(d.searchControls, false)   # after the focus left: a focused control being disabled is read as "unavailable"
  discard SendMessageW(d.edNumber, EM_SETSEL, getWinText(d.edNumber).len.WPARAM, getWinText(d.edNumber).len.LPARAM)
  if not leitorDeTelaAtivo():
    falar((if modoEdicao: t("Editar contato. ", "Edit contact. ", "Editar contacto. ")
           else: t("Novo contato. ", "New contact. ", "Nuevo contacto. ")) &
          t("Número", "Number", "Número"))

proc closeFormRestoringFocus(d: NewChatDialog, jidSel: string = "") =
  d.inForm = false
  d.editing = false
  d.editedId = ""
  d.toggleGroup(d.searchControls, true)
  d.fillContactList(jidSel)
  let destino = if d.previousFocus == d.lstContacts and d.visible.len > 0: d.lstContacts else: d.edSearch
  discard SetFocus(destino)
  d.toggleGroup(d.formControls, false)
  if not leitorDeTelaAtivo():
    if destino == d.lstContacts: d.announceListItem() else: falar(t("Pesquisar contatos", "Search contacts", "Buscar contactos"))

proc storeContact(d: NewChatDialog, val: ValidatedContact) =
  ## Puts the validated contact in the list, in the local address book and in WhatsApp.
  let modoStr = if d.editing: "e" else: "a"
  let novoItem = ItemContatoUi(jid: val.jid, digitos: val.digitos, nomeCompleto: val.nomeCompleto,
                               nome: val.nome, sobrenome: val.sobrenome, salvo: true)
  if d.editing and d.editedId.len > 0 and chaveCanonicaContato(d.editedId) != chaveCanonicaContato(val.jid):
    let ixAnt = acharIndiceContato(itensAtuais, d.editedId)
    if ixAnt >= 0: itensAtuais.delete(ixAnt)
  let ix = acharIndiceContato(itensAtuais, val.jid)
  if ix >= 0: itensAtuais[ix] = novoItem else: itensAtuais.add novoItem
  preparadosSujos = true

  if d.onSaveLocal != nil: d.onSaveLocal(d.editedId, val.jid, val.nomeCompleto)
  enviarComando(CMD_SALVAR_CONTATO,
    d.editedId & SEP_CAMPO & val.jid & SEP_CAMPO & val.nome & SEP_CAMPO & val.sobrenome & SEP_CAMPO & modoStr)

proc saveForm(d: NewChatDialog) =
  let val = validarCamposContato(getWinText(d.edNumber), getWinText(d.edFirstName), getWinText(d.edLastName))
  if not val.ok:
    falar(val.erro)
    discard SetFocus(if val.campoInvalido == "nome": d.edFirstName else: d.edNumber)
    return

  d.storeContact(val)

  let msgConf = (if d.editing: t("Contato atualizado: ", "Contact updated: ", "Contacto actualizado: ")
                 else: t("Contato adicionado: ", "Contact added: ", "Contacto añadido: ")) & val.nomeCompleto & "."
  if d.directAdd:
    d.directConfirmation = msgConf
    d.finished = true
  else:
    d.closeFormRestoringFocus(val.jid)
    falar(msgConf)

# ---------------------------------------------------------------------------------------------
# Contact actions
# ---------------------------------------------------------------------------------------------

proc removeSelectedContact(d: NewChatDialog) =
  var ent: EntradaVisivel
  if not d.currentContact(ent) or ent.sintetico: return
  if MessageBoxW(d.dlg, t("Remover o contato ", "Remove the contact ", "Quitar el contacto ") &
                 ent.item.nomeCompleto & t(" da agenda?", " from your contacts?", " de la agenda?"),
                 t("Remover contato", "Remove contact", "Quitar contacto"), (MB_YESNO or MB_ICONQUESTION).UINT) != IDYES:
    discard SetFocus(d.lstContacts)
    return
  # O foco fica no contato seguinte (ou no anterior, se era o último), não volta ao topo da lista.
  let sel = SendMessageW(d.lstContacts, LB_GETCURSEL, 0, 0).int
  var vizinho = ""
  for k in [sel + 1, sel - 1]:
    if k >= 0 and k < d.visible.len and not d.visible[k].sintetico:
      vizinho = d.visible[k].item.jid
      break
  let ix = acharIndiceContato(itensAtuais, ent.item.jid)
  if ix >= 0: itensAtuais.delete(ix)
  preparadosSujos = true
  if d.onRemoveLocal != nil: d.onRemoveLocal(ent.item.jid)
  enviarComando(CMD_REMOVER_CONTATO, ent.item.jid)
  d.fillContactList(vizinho)
  falar(t("Contato removido: ", "Contact removed: ", "Contacto quitado: ") & ent.item.nomeCompleto & ".")
  discard SetFocus(if d.visible.len > 0: d.lstContacts else: d.edSearch)
  d.announceListItem()

proc openContactMenu(d: NewChatDialog) =
  var ent: EntradaVisivel
  if not d.currentContact(ent) or ent.sintetico: return
  let hMenu = CreatePopupMenu()
  discard AppendMenuW(hMenu, MF_STRING, MENU_CONTATO_EDITAR.UINT_PTR, t("Editar contato", "Edit contact", "Editar contacto"))
  discard AppendMenuW(hMenu, MF_STRING, MENU_CONTATO_REMOVER.UINT_PTR, t("Remover contato", "Remove contact", "Quitar contacto"))
  discard AppendMenuW(hMenu, MF_STRING, MENU_CONTATO_BLOQUEAR.UINT_PTR,
                      if contatoBloqueado(ent.item.jid): t("Desbloquear contato", "Unblock contact", "Desbloquear contacto")
                      else: t("Bloquear contato", "Block contact", "Bloquear contacto"))
  falar(t("Opções do contato.", "Contact options.", "Opciones del contacto."))
  case mostrarPopup(d.dlg, hMenu)
  of MENU_CONTATO_EDITAR: d.openForm(true, ent.item)
  of MENU_CONTATO_REMOVER: d.removeSelectedContact()
  of MENU_CONTATO_BLOQUEAR:
    alternarBloqueioContato(d.dlg, ent.item.jid, ent.item.nomeCompleto)
    discard SetFocus(d.lstContacts)
  else: discard SetFocus(d.lstContacts)

# ---------------------------------------------------------------------------------------------
# Keyboard and mouse. The handlers return true when the message is already handled.
# ---------------------------------------------------------------------------------------------

proc moveSearchTab(d: NewChatDialog, focoAtual: HWND, voltar: bool) =
  ## Search field, contact list (skipped while empty), New contact button, and around again.
  var order = @[d.edSearch]
  if d.visible.len > 0: order.add d.lstContacts
  order.add d.btnNewContact
  let step = if voltar: order.len - 1 else: 1
  let target = order[(max(0, order.find(focoAtual)) + step) mod order.len]
  if target == d.btnNewContact: d.previousFocus = focoAtual
  discard SetFocus(target)
  if leitorDeTelaAtivo(): return
  if target == d.lstContacts: d.announceListItem()
  elif target == d.edSearch: falar(t("Pesquisar contatos", "Search contacts", "Buscar contactos"))
  else: falar(t("Novo contato", "New contact", "Nuevo contacto"))

proc moveFormTab(d: NewChatDialog, voltar: bool) =
  var ix = d.formTabOrder.find(GetFocus())
  ix = if ix < 0: 0
       elif voltar: (ix + d.formTabOrder.len - 1) mod d.formTabOrder.len
       else: (ix + 1) mod d.formTabOrder.len
  discard SetFocus(d.formTabOrder[ix])
  if not leitorDeTelaAtivo(): falar(d.formFocusText(d.formTabOrder[ix]))

proc handleSearchKey(d: NewChatDialog, msg: MSG, foco: HWND, repetida, shiftOn, ctrlOn, altOn: bool): bool =
  if msg.wParam == VK_TAB and not ctrlOn and not altOn:
    if not repetida: d.moveSearchTab(foco, shiftOn)
    return true
  if foco == d.edSearch and msg.wParam == VK_DOWN:
    if d.visible.len > 0:
      discard SetFocus(d.lstContacts)
      discard SendMessageW(d.lstContacts, LB_SETCURSEL, 0, 0)
      d.announceListItem()
    else:
      falar(t("Nenhum contato encontrado.", "No contact found.", "Ningún contacto encontrado."))
    return true
  if foco == d.lstContacts and msg.wParam == VK_UP and SendMessageW(d.lstContacts, LB_GETCURSEL, 0, 0).int <= 0:
    discard SetFocus(d.edSearch)
    if not leitorDeTelaAtivo(): falar(t("Pesquisar contatos", "Search contacts", "Buscar contactos"))
    return true
  if foco == d.btnNewContact and (msg.wParam == VK_RETURN or msg.wParam == VK_SPACE) and not repetida:
    d.openForm(false)
    return true
  if msg.wParam == VK_RETURN and not repetida:
    d.confirmContact()
    return true
  if foco == d.lstContacts and not repetida:
    if msg.wParam == VK_APPS:
      d.openContactMenu()
      return true
    if msg.wParam == VK_F2:
      var ent: EntradaVisivel
      if d.currentContact(ent) and not ent.sintetico: d.openForm(true, ent.item)
      return true
    if msg.wParam == VK_DELETE:
      d.removeSelectedContact()
      return true

proc handleFormKey(d: NewChatDialog, msg: MSG, foco: HWND, repetida, shiftOn, ctrlOn, altOn: bool): bool =
  if msg.wParam == VK_TAB and not ctrlOn and not altOn:
    if not repetida: d.moveFormTab(shiftOn)
    return true
  if (msg.wParam == VK_RETURN or (foco == d.btnSave and msg.wParam == VK_SPACE)) and not repetida:
    d.saveForm()
    return true

proc handleKeyDown(d: NewChatDialog, msg: MSG, foco: HWND): bool =
  let repetida = (msg.lParam and (1 shl 30)) != 0
  let shiftOn = (GetKeyState(VK_SHIFT) and 0x8000) != 0
  let ctrlOn = (GetKeyState(VK_CONTROL) and 0x8000) != 0
  let altOn = (GetKeyState(VK_MENU) and 0x8000) != 0

  if msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4:
    d.finished = true
    return true
  if msg.wParam == VK_ESCAPE and not repetida:
    if d.inForm and not d.directAdd:
      d.closeFormRestoringFocus()
      return true
    d.finished = true
    return true

  if d.inForm: d.handleFormKey(msg, foco, repetida, shiftOn, ctrlOn, altOn)
  else: d.handleSearchKey(msg, foco, repetida, shiftOn, ctrlOn, altOn)

proc handleMouse(d: NewChatDialog, msg: MSG): bool =
  if msg.message == WM_LBUTTONDBLCLK and not d.inForm and msg.hwnd == d.lstContacts:
    d.confirmContact()
    return true
  if msg.message == WM_RBUTTONUP and not d.inForm and msg.hwnd == d.lstContacts:
    let resPt = SendMessageW(d.lstContacts, MSG_LB_ITEMFROMPOINT, 0, msg.lParam)
    let ixPt = int(resPt and 0xFFFF)
    if ((resPt shr 16) and 0xFFFF) == 0 and ixPt >= 0 and ixPt < d.visible.len:
      discard SendMessageW(d.lstContacts, LB_SETCURSEL, ixPt.WPARAM, 0)
    d.openContactMenu()
    return true
  if msg.message == WM_LBUTTONUP and not d.inForm and msg.hwnd == d.btnNewContact:
    d.openForm(false)
    return true
  if msg.message == WM_LBUTTONUP and d.inForm and msg.hwnd == d.btnSave:
    d.saveForm()
    return true

proc handleSearchTimer(d: NewChatDialog) =
  ## The user stopped typing: speaks how many contacts were found.
  discard KillTimer(d.dlg, TIMER_BUSCA_NC)
  if not d.inForm:
    falar(textoContagemContatos(d.visible.len))

proc reloadIfRequested(d: NewChatDialog) =
  ## The address book changed while the window was open.
  if precisaRecarregar and not d.inForm:
    precisaRecarregar = false
    d.fillContactList()
    if d.lastFilter.strip().len == 0 and d.visible.len != d.lastAnnouncedTotal:
      d.lastAnnouncedTotal = d.visible.len
      falar(textoContagemContatos(d.visible.len))

proc runLoop(d: NewChatDialog) =
  var msg: MSG
  darTeclas(d.dlg)
  while not d.finished and not fechouPeloX and IsWindow(d.dlg) != 0 and nextModalMessage(msg):
    traduzirTeclaAcesso(d.dlg, msg)
    traduzirShiftF10(msg)
    if msg.message == WM_TIMER and msg.hwnd == d.dlg and msg.wParam == TIMER_BUSCA_NC:
      d.handleSearchTimer()
      continue

    d.reloadIfRequested()

    let foco = GetFocus()
    if (msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN) and d.handleKeyDown(msg, foco): continue
    if d.handleMouse(msg): continue

    if IsDialogMessage(d.dlg, msg.addr) != 0:
      d.syncFilter()
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)
    d.syncFilter()
    if not d.inForm and msg.message == WM_KEYDOWN and
       msg.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM, VK_HOME.WPARAM, VK_END.WPARAM] and
       foco == d.lstContacts:
      d.announceListItem()

# ---------------------------------------------------------------------------------------------
# Opening and closing
# ---------------------------------------------------------------------------------------------

proc startInForm(d: NewChatDialog, numeroInicialDireto, nomePerfilDireto: string) =
  ## "Add to contacts": straight to the form, with the number and the profile name filled in.
  d.inForm = true
  d.toggleGroup(d.searchControls, false)
  d.toggleGroup(d.formControls, true)
  setWinText(d.lblFormTitle, t("Adicionar aos contatos", "Add to contacts", "Añadir a contactos"))
  setWinText(d.btnSave, t("Adicionar", "Add", "Añadir"))
  let numPref = if numeroInicialDireto.strip().len > 0: numeroInicialDireto.strip() else: d.countryCode
  let (nm, sb) = dividirNomeSobrenome(nomePerfilDireto)
  setWinText(d.edNumber, numPref)
  setWinText(d.edFirstName, nm)
  setWinText(d.edLastName, sb)
  discard EnableWindow(d.parent, FALSE)
  discard SetForegroundWindow(d.dlg)
  let campoFoco = if numeroInicialDireto.strip().len > 0: d.edFirstName else: d.edNumber
  discard SetFocus(campoFoco)
  discard SendMessageW(campoFoco, EM_SETSEL, getWinText(campoFoco).len.WPARAM, getWinText(campoFoco).len.LPARAM)
  if not leitorDeTelaAtivo():
    falar(t("Adicionar aos contatos. ", "Add to contacts. ", "Añadir a contactos. ") & d.formFocusText(campoFoco))

proc startInSearch(d: NewChatDialog) =
  d.fillContactList()
  discard EnableWindow(d.parent, FALSE)
  discard SetForegroundWindow(d.dlg)
  discard SetFocus(d.edSearch)
  d.lastAnnouncedTotal = if d.visible.len > 0: d.visible.len else: -1
  if leitorDeTelaAtivo(): return   # it reads the title and the count label when the dialog opens
  if d.visible.len > 0:
    falar(t("Nova conversa. Pesquisar contatos. ", "New chat. Search contacts. ", "Nuevo chat. Buscar contactos. ") & textoContagemContatos(d.visible.len))
  else:
    falar(t("Nova conversa. Pesquisar contatos", "New chat. Search contacts", "Nuevo chat. Buscar contactos"))

proc closeDialog(d: NewChatDialog, focoPaiAntes: HWND) =
  dlgAtual = 0
  if IsWindow(d.dlg) != 0:
    discard KillTimer(d.dlg, TIMER_BUSCA_NC)
    discard EnableWindow(d.parent, TRUE)
    discard DestroyWindow(d.dlg)
  else:
    discard EnableWindow(d.parent, TRUE)
  discard SetForegroundWindow(d.parent)
  if d.chosenJid.len > 0 and d.onOpenChat != nil:
    d.onOpenChat(d.chosenJid, d.chosenName)
  elif focoPaiAntes != 0 and IsWindow(focoPaiAntes) != 0 and
       IsWindowVisible(focoPaiAntes) != 0 and IsWindowEnabled(focoPaiAntes) != 0:
    discard SetFocus(focoPaiAntes)
  if d.directConfirmation.len > 0:
    falar(d.directConfirmation)

proc abrirNovaConversaDialogo*(pai: HWND, hFont: HFONT,
                               contatosIniciais: seq[ItemContatoUi],
                               aoAbrir: CbAbrirChat,
                               aoSalvarLocal: CbSalvarLocal,
                               aoRemoverLocal: CbRemoverLocal,
                               ddiPadrao: string = "+55",
                               diretoNovoContato: bool = false,
                               numeroInicialDireto: string = "",
                               nomePerfilDireto: string = "") =
  if pai == 0: return
  if dlgAtual != 0 and IsWindow(dlgAtual) != 0:
    discard SetForegroundWindow(dlgAtual)
    return

  let focoPaiAntes = GetFocus()
  let countryCode = if ddiPadrao.len > 0: ddiPadrao else: "+55"
  itensAtuais = contatosIniciais
  preparadosSujos = true
  precisaRecarregar = false
  fechouPeloX = false

  let dlg = criarDialogoModal(pai, (if diretoNovoContato: t("Adicionar aos contatos", "Add to contacts", "Añadir a contactos")
                                    else: t("Nova conversa", "New chat", "Nuevo chat")),
                              500, (if diretoNovoContato: 330 else: 440))
  if dlg == 0: return
  dlgAtual = dlg
  let ant = SetWindowLongPtrW(dlg, GWLP_WNDPROC, cast[LONG_PTR](wndProcNovaConv))
  if procDlgAnt == 0: procDlgAnt = ant

  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  let font = fontePadraoDialogo(hFont)

  let d = NewChatDialog(parent: pai, dlg: dlg, countryCode: countryCode, directAdd: diretoNovoContato,
                        onOpenChat: aoAbrir, onSaveLocal: aoSalvarLocal, onRemoveLocal: aoRemoverLocal,
                        lastAnnouncedTotal: -1)
  d.createSearchControls(cw, ch, font)
  d.createFormControls(cw, font)
  d.toggleGroup(d.formControls, false)
  if diretoNovoContato: d.startInForm(numeroInicialDireto, nomePerfilDireto)
  else: d.startInSearch()
  d.lastFilter = getWinText(d.edSearch)
  d.runLoop()
  d.closeDialog(focoPaiAntes)
