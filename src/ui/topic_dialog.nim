## Dialog to read long texts by topic: the tree "Contents", the text of the chosen topic and the buttons. Used by the
## notice of a new version, the history of changes and the manual, which also has a search. It keeps nothing in the
## module: the notice runs in another thread and may be open together with the others.

import std/strutils
import winim/lean
import winim/inc/commctrl
import accessibility, changelog, i18n, manual, question_dialog, winutil

const
  MARGIN = QUESTION_MARGIN
  WIDTH = 720
  HEIGHT = 500
  TREE_WIDTH = 240
  BUTTON_HEIGHT = 32
  BUTTON_GAP = 8
  SEARCH_HEIGHT = 26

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

proc fill(r: var Reader, topics: openArray[Topic], emptyText: string, expand: bool) =
  ## Writes the tree again, with the first topic selected.
  discard SendMessageW(r.tree, WM_SETREDRAW, 0, 0)
  discard SendMessageW(r.tree, TVM_DELETEITEM, 0, cast[LPARAM](TVI_ROOT))
  r.items.setLen(0)
  r.shown = 0
  for i, topic in topics:
    let item = r.addTopic(TVI_ROOT, topic, emptyText)
    if expand: discard SendMessageW(r.tree, TVM_EXPAND, TVE_EXPAND, cast[LPARAM](item))
    if i == 0: discard SendMessageW(r.tree, TVM_SELECTITEM, TVGN_CARET, cast[LPARAM](item))
  discard SendMessageW(r.tree, WM_SETREDRAW, 1, 0)
  discard InvalidateRect(r.tree, nil, TRUE)
  r.showSelected()

proc search(r: var Reader, topics: openArray[Topic], query, emptyText: string) =
  ## Leaves in the tree only what has the words, and goes to it. With nothing found, all stays as it is.
  let found = searchTopics(topics, query)
  if found.len == 0:
    falar(t("Nada encontrado.", "Nothing found.", "No se encontró nada."))
    return
  let filtered = query.strip().len > 0
  r.fill(found, emptyText, expand = filtered)
  discard SetFocus(r.tree)
  let count = countTopics(found)
  # Without interrupting the screen reader, which reads the selected topic.
  falar((if not filtered: t("Manual inteiro.", "Whole manual.", "Manual completo.")
         elif count == 1: t("1 tópico.", "1 topic.", "1 tema.")
         else: $count & t(" tópicos.", " topics.", " temas.")), false)

proc readTopics*(parent: HWND, title, summary: string, topics: openArray[Topic], emptyText: string,
                 buttons: openArray[string], searchLabel = ""): int =
  ## Returns the button that was chosen. The last one is also Esc and Alt+F4. The focus starts on the tree; Enter there
  ## goes to the text, and Esc there comes back; on the tree, Esc closes. A button only acts when it has the focus.
  ## With `searchLabel`, a search field comes before the tree, and Enter there searches.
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
  var searchField: HWND
  if searchLabel.len > 0:
    discard criarControleDlg(dlg, "STATIC", searchLabel, 0, MARGIN, top + 2, TREE_WIDTH, 18, 0, font)
    searchField = criarControleDlg(dlg, "EDIT", "", WS_TABSTOP or ES_AUTOHSCROLL.DWORD, MARGIN, top + 20,
                                   rc.right.int - 2 * MARGIN, SEARCH_HEIGHT, 0, font, WS_EX_CLIENTEDGE)
    top += 20 + SEARCH_HEIGHT + MARGIN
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
  reader.fill(topics, emptyText, expand = topics.len == 1)

  discard EnableWindow(parent, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(reader.tree)
  darTeclas(dlg)
  var msg: MSG
  while IsWindow(dlg) != 0 and nextModalMessage(msg):
    traduzirTeclaAcesso(dlg, msg)
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      let key = msg.wParam
      if key == VK_ESCAPE and GetFocus() in [reader.field, searchField]:
        discard SetFocus(reader.tree)        # from the text or the search, Esc goes back to the topics
        continue
      if key == VK_ESCAPE and (msg.lParam and (1 shl 30)) != 0: continue      # held down since the field
      if key == VK_ESCAPE or (msg.message == WM_SYSKEYDOWN and key == VK_F4): break
      let chosen = controls.find(GetFocus())
      if key == VK_RETURN or (key == VK_SPACE and chosen >= 0):
        if (msg.lParam and (1 shl 30)) != 0: continue      # still held down since before the dialog
        if chosen >= 0:
          result = chosen
          break
        if GetFocus() == reader.tree: discard SetFocus(reader.field)
        elif searchField != 0 and GetFocus() == searchField: reader.search(topics, getWinText(searchField), emptyText)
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

proc showManual*(parent: HWND) =
  discard readTopics(parent, t("Manual do LiteZapp", "LiteZapp manual", "Manual de LiteZapp"), "", manual.manual(), "",
    [t("Fechar", "Close", "Cerrar")], t("Buscar no manual", "Search the manual", "Buscar en el manual"))

proc showHistory*(parent: HWND) =
  discard readTopics(parent, t("Histórico de mudanças", "Change history", "Historial de cambios"), "", history(),
    t("Nenhuma mudança foi registrada ainda.", "No changes recorded yet.", "Todavía no hay cambios registrados."),
    [t("Fechar", "Close", "Cerrar")])
