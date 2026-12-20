## Dialog to read long texts by topic: the tree "Contents", the text of the chosen topic and the buttons. Used by the
## notice of a new version and by the history of changes. It keeps nothing in the module: the two run in different
## threads and may be open together.

import winim/lean
import winim/inc/commctrl
import changelog, i18n, question_dialog, winutil

const
  MARGIN = QUESTION_MARGIN
  WIDTH = 720
  HEIGHT = 500
  TREE_WIDTH = 240
  BUTTON_HEIGHT = 32
  BUTTON_GAP = 8

type Reader = object
  tree, field: HWND
  items: seq[tuple[handle: HTREEITEM, text: string]]
  shown: HTREEITEM

proc addTopic(r: var Reader, parent: HTREEITEM, topic: Topic, emptyText: string): HTREEITEM =
  var title = utf8ToWchar(topic.title)
  var item: TVINSERTSTRUCTW
  item.hParent = parent
  item.hInsertAfter = TVI_LAST
  item.item.mask = TVIF_TEXT
  item.item.pszText = title[0].addr
  result = cast[HTREEITEM](SendMessageW(r.tree, TVM_INSERTITEMW, 0, cast[LPARAM](item.addr)))
  let text =
    if topic.body.len > 0: topic.body
    elif topic.children.len > 0: t("Abra este item na árvore e escolha um tópico para ler as mudanças.",
      "Open this item in the tree and choose a topic to read the changes.",
      "Abre este elemento del árbol y elige un tema para leer los cambios.")
    else: emptyText
  r.items.add (result, text)
  for child in topic.children: discard r.addTopic(result, child, emptyText)

proc showSelected(r: var Reader) =
  ## Called after each message: the text follows the selection of the tree.
  let selected = cast[HTREEITEM](SendMessageW(r.tree, TVM_GETNEXTITEM, TVGN_CARET, 0))
  if selected == r.shown: return
  r.shown = selected
  for item in r.items:
    if item.handle == selected: setWinText(r.field, comQuebras(item.text))

proc readTopics*(parent: HWND, title, summary: string, topics: openArray[Topic], emptyText: string,
                 buttons: openArray[string]): int =
  ## Returns the button that was chosen. The last one is also Esc and Alt+F4. The focus starts on the tree; Enter there
  ## goes to the text, and only acts on a button when the button has the focus.
  let focusBefore = GetFocus()
  result = buttons.high
  let dlg = criarDialogoModal(parent, title, WIDTH, HEIGHT)
  if dlg == 0: return
  discard SetWindowPos(dlg, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE or SWP_NOACTIVATE)
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let font = fontePadraoDialogo()
  let buttonTop = rc.bottom.int - MARGIN - BUTTON_HEIGHT
  var top = MARGIN
  if summary.len > 0:
    discard criarControleDlg(dlg, "STATIC", summary, SS_NOPREFIX, MARGIN, top, rc.right.int - 2 * MARGIN, 34, 0, font)
    top += 34 + MARGIN
  let height = buttonTop - MARGIN - top - 20
  var reader: Reader
  discard criarControleDlg(dlg, "STATIC", t("Conteúdo", "Contents", "Contenido"), 0, MARGIN, top + 2, TREE_WIDTH, 18, 0, font)
  reader.tree = criarControleDlg(dlg, "SysTreeView32", "",
    WS_TABSTOP or (TVS_HASBUTTONS or TVS_HASLINES or TVS_LINESATROOT or TVS_SHOWSELALWAYS).DWORD,
    MARGIN, top + 20, TREE_WIDTH, height, 0, font, WS_EX_CLIENTEDGE)
  definirNomeAcessivel(reader.tree, t("Conteúdo", "Contents", "Contenido"))
  let textLeft = 2 * MARGIN + TREE_WIDTH
  reader.field = criarCampoLeitura(dlg, t("Texto", "Text", "Texto"), emptyText, textLeft, top,
                                   rc.right.int - MARGIN - textLeft, height, font, variasLinhas = true).campo
  var controls: seq[HWND]
  let buttonWidth = (rc.right.int - 2 * MARGIN - 2 * BUTTON_GAP) div 3
  for i, label in buttons:
    let fromRight = buttons.len - i
    controls.add criarControleDlg(dlg, "BUTTON", label, WS_TABSTOP or BS_PUSHBUTTON,
      rc.right.int - MARGIN - fromRight * buttonWidth - (fromRight - 1) * BUTTON_GAP, buttonTop, buttonWidth,
      BUTTON_HEIGHT, 0, font)
  for i, topic in topics:
    let item = reader.addTopic(TVI_ROOT, topic, emptyText)
    if i > 0: continue
    discard SendMessageW(reader.tree, TVM_SELECTITEM, TVGN_CARET, cast[LPARAM](item))
    if topics.len == 1: discard SendMessageW(reader.tree, TVM_EXPAND, TVE_EXPAND, cast[LPARAM](item))
  reader.showSelected()

  discard EnableWindow(parent, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(reader.tree)
  darTeclas(dlg)
  var msg: MSG
  while IsWindow(dlg) != 0 and nextModalMessage(msg):
    traduzirTeclaAcesso(dlg, msg)
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      let key = msg.wParam
      if key == VK_ESCAPE or (msg.message == WM_SYSKEYDOWN and key == VK_F4): break
      let chosen = controls.find(GetFocus())
      if key == VK_RETURN or (key == VK_SPACE and chosen >= 0):
        if (msg.lParam and (1 shl 30)) != 0: continue      # still held down since before the dialog
        if chosen >= 0:
          result = chosen
          break
        if GetFocus() == reader.tree: discard SetFocus(reader.field)
        continue
    if msg.message == WM_COMMAND and msg.hwnd == dlg and LOWORD(msg.wParam.DWORD).int == IDCANCEL: break     # the X
    if msg.message == WM_LBUTTONUP and controls.find(msg.hwnd) >= 0:
      result = controls.find(msg.hwnd)
      break
    if IsDialogMessage(dlg, msg.addr) == 0:
      discard TranslateMessage(msg.addr)
      discard DispatchMessage(msg.addr)
    reader.showSelected()
  closeQuestion(parent, dlg, focusBefore)

proc showHistory*(parent: HWND) =
  discard readTopics(parent, t("Histórico de mudanças", "Change history", "Historial de cambios"), "", history(),
    t("Nenhuma mudança foi registrada ainda.", "No changes recorded yet.", "Todavía no hay cambios registrados."),
    [t("Fechar", "Close", "Cerrar")])
