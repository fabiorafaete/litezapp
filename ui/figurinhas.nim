## Figurinhas favoritas (as do próprio WhatsApp, sincronizadas com o celular): lista com nome, "com som" e
## descrição; Espaço ouve o som, Enter envia para a conversa aberta, F2 dá nome, Delete tira das favoritas.
## Também o pedido de nome ao favoritar uma figurinha recebida. Os dados chegam em EV_FIGURINHAS (JSON).
## Padrão dos diálogos "#32770" do LiteZapp: laço próprio + IsDialogMessage.
import winim/lean
import std/[strutils, json]
import acessibilidade, winutil, wppapi

const
  ID_NOME_LBL    = 9971
  ID_NOME_EDIT   = 9972
  ID_NOME_OK     = 9973
  ID_NOME_CANCEL = 9974

  ID_FAV_LBL     = 9981
  ID_FAV_LISTA   = 9982
  ID_FAV_ENVIAR  = 9983
  ID_FAV_OUVIR   = 9984
  ID_FAV_NOME    = 9985
  ID_FAV_TIRAR   = 9986
  ID_FAV_FECHAR  = 9987

type
  FigFav = object
    id, nome, rotulo: string
    som: bool

var
  pendente = false             ## pediu a lista; a janela abre quando chegar EV_FIGURINHAS
  destinoChat, destinoNome: string

proc pedirNomeFigurinha*(pai: HWND, titulo, inicial: string, nome: var string): bool =
  ## Nome curto que o leitor de tela lê na lista (opcional). false = cancelou.
  let font = fontePadraoDialogo()
  let dlg = criarDialogoModal(pai, titulo, 460, 190)
  if dlg == 0: return false
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  discard criarControleDlg(dlg, "STATIC", "Nome da figurinha (opcional, ex.: risada do gato)", SS_LEFT,
    12, 10, cw - 24, 20, ID_NOME_LBL, font)
  let edt = criarControleDlg(dlg, "EDIT", inicial, WS_TABSTOP or ES_AUTOHSCROLL,
    12, 32, cw - 24, 28, ID_NOME_EDIT, font, WS_EX_CLIENTEDGE)
  let btnOk = criarControleDlg(dlg, "BUTTON", "Salvar", WS_TABSTOP or BS_PUSHBUTTON,
    cw - 244, ch - 46, 110, 34, ID_NOME_OK, font)
  let btnCancel = criarControleDlg(dlg, "BUTTON", "Cancelar", WS_TABSTOP or BS_PUSHBUTTON,
    cw - 122, ch - 46, 110, 34, ID_NOME_CANCEL, font)
  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(edt)
  discard SendMessageW(edt, EM_SETSEL, 0, -1)
  falar(titulo & ". Digite um nome para achar a figurinha na lista, ou deixe em branco. Enter salva, Esc cancela.", false)
  var ok = false
  var msg: MSG
  while IsWindow(dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    let foco = GetFocus()
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      let repeticao = (msg.lParam and (1 shl 30)) != 0
      if (msg.wParam == VK_ESCAPE and not repeticao) or
         (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      if msg.wParam == VK_RETURN or (msg.wParam == VK_SPACE and foco in [btnOk, btnCancel]):
        if repeticao: continue
        if foco == btnCancel: break
        ok = true
        break
    if msg.message == WM_LBUTTONUP:
      if msg.hwnd == btnCancel: break
      if msg.hwnd == btnOk:
        ok = true
        break
    if msg.message == WM_SYSCOMMAND and msg.wParam == SC_CLOSE: break
    if IsDialogMessage(dlg, msg.addr) != 0:
      if msg.message == WM_KEYDOWN and msg.wParam == VK_TAB and not leitorDeTelaAtivo():
        let nf = GetFocus()
        if nf == edt: falar("Nome da figurinha")
        elif nf in [btnOk, btnCancel]: falar(getWinText(nf))
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)
  if ok: nome = getWinText(edt).strip().replace($SEP_CAMPO, " ")
  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)
  ok

proc linhaFig(f: FigFav, n: int): string =
  result = if f.nome.len > 0: f.nome else: "Figurinha " & $n
  if f.som: result.add ", com som"
  if f.rotulo.len > 0 and f.rotulo != f.nome: result.add ": " & f.rotulo

proc abrirFigurinhasFavoritas*(chatId, nomeConversa: string) =
  ## Pede a lista ao WPP; a janela abre em receberFigurinhas.
  if chatId.len == 0:
    falar("Abra uma conversa primeiro.")
    return
  pendente = true
  destinoChat = chatId
  destinoNome = nomeConversa
  enviarComando(CMD_FIGURINHAS_LISTAR)
  falar("Abrindo figurinhas favoritas.")

proc receberFigurinhas*(pai: HWND, json: string) =
  if not pendente: return
  pendente = false
  var figs: seq[FigFav]
  try:
    for j in parseJson(json).getElems:
      figs.add FigFav(id: j{"id"}.getStr, nome: j{"nome"}.getStr, rotulo: j{"rotulo"}.getStr, som: j{"som"}.getBool)
  except CatchableError: discard
  if figs.len == 0:
    falar("Você ainda não tem figurinhas favoritas. Numa figurinha recebida, use a tecla Aplicação e " &
          "Adicionar figurinha às favoritas.")
    return

  let font = fontePadraoDialogo()
  let dlg = criarDialogoModal(pai, "Figurinhas favoritas para " & destinoNome, 580, 460)
  if dlg == 0: return
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  let lbl = criarControleDlg(dlg, "STATIC", "", SS_LEFT, 12, 10, cw - 24, 20, ID_FAV_LBL, font)
  let lst = criarControleDlg(dlg, "LISTBOX", "", WS_TABSTOP or WS_VSCROLL or LBS_NOINTEGRALHEIGHT or LBS_NOTIFY,
    12, 34, cw - 24, ch - 136, ID_FAV_LISTA, font, WS_EX_CLIENTEDGE)
  let btnEnviar = criarControleDlg(dlg, "BUTTON", "Enviar", WS_TABSTOP or BS_PUSHBUTTON,
    12, ch - 92, 110, 34, ID_FAV_ENVIAR, font)
  let btnOuvir = criarControleDlg(dlg, "BUTTON", "Ouvir o som", WS_TABSTOP or BS_PUSHBUTTON,
    132, ch - 92, 140, 34, ID_FAV_OUVIR, font)
  let btnNome = criarControleDlg(dlg, "BUTTON", "Dar nome", WS_TABSTOP or BS_PUSHBUTTON,
    282, ch - 92, 120, 34, ID_FAV_NOME, font)
  let btnTirar = criarControleDlg(dlg, "BUTTON", "Tirar das favoritas", WS_TABSTOP or BS_PUSHBUTTON,
    12, ch - 46, 190, 34, ID_FAV_TIRAR, font)
  let btnFechar = criarControleDlg(dlg, "BUTTON", "Fechar", WS_TABSTOP or BS_PUSHBUTTON,
    cw - 122, ch - 46, 110, 34, ID_FAV_FECHAR, font)

  proc preencher(sel: int) =
    discard SendMessageW(lst, LB_RESETCONTENT, 0, 0)
    for i, f in figs: listaAdicionar(lst, linhaFig(f, i + 1))
    var comSom = 0
    for f in figs:
      if f.som: inc comSom
    setWinText(lbl, $figs.len & (if figs.len == 1: " figurinha" else: " figurinhas") &
                    (if comSom > 0: ", " & $comSom & " com som" else: ""))
    if figs.len > 0: discard SendMessageW(lst, LB_SETCURSEL, min(max(sel, 0), figs.len - 1).WPARAM, 0)

  proc atual(): int =
    let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
    if i >= 0 and i < figs.len: i else: -1

  preencher(0)
  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(lst)
  falar("Figurinhas favoritas. " & getWinText(lbl) & ". " & listaTexto(lst, 0) &
        ". Enter envia, Espaço ouve o som, F2 dá nome, Delete tira das favoritas.", false)

  proc ouvir() =
    let i = atual()
    if i < 0: return
    if not figs[i].som:
      falar("Esta figurinha não tem som.")
      return
    enviarComando(CMD_FIGURINHA_SOM, "fav:" & figs[i].id)

  proc darNome() =
    let i = atual()
    if i < 0: return
    var nome = ""
    if pedirNomeFigurinha(dlg, "Nome da figurinha", figs[i].nome, nome):
      figs[i].nome = nome
      enviarComando(CMD_FIGURINHA_FAVORITAR, "fav:" & figs[i].id & SEP_CAMPO & "1" & SEP_CAMPO & nome)
      preencher(i)
    discard EnableWindow(dlg, TRUE)
    discard SetFocus(lst)

  proc tirar() =
    let i = atual()
    if i < 0: return
    if MessageBoxW(dlg, "Tirar esta figurinha das favoritas? Ela some também das favoritas do celular.\r\n\r\n" &
                   listaTexto(lst, i), "Tirar das favoritas", (MB_YESNO or MB_ICONQUESTION).UINT) != IDYES:
      discard SetFocus(lst)
      return
    enviarComando(CMD_FIGURINHA_FAVORITAR, "fav:" & figs[i].id & SEP_CAMPO & "0")
    figs.delete(i)
    preencher(i)
    discard SetFocus(lst)

  var enviou = false
  proc enviar(): bool =
    let i = atual()
    if i < 0: return false
    enviarComando(CMD_FIGURINHA_ENVIAR, destinoChat & SEP_CAMPO & figs[i].id)
    falar("Enviando figurinha.", false)
    true

  var msg: MSG
  while IsWindow(dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    let foco = GetFocus()
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      let repeticao = (msg.lParam and (1 shl 30)) != 0
      if (msg.wParam == VK_ESCAPE and not repeticao) or
         (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      if foco == lst and not repeticao:
        if msg.wParam == VK_RETURN:
          if enviar():
            enviou = true
            break
          continue
        if msg.wParam == VK_SPACE:
          ouvir()
          continue
        if msg.wParam == VK_F2:
          darNome()
          continue
        if msg.wParam == VK_DELETE:
          tirar()
          continue
      if msg.wParam in [VK_SPACE.WPARAM, VK_RETURN.WPARAM] and
         foco in [btnEnviar, btnOuvir, btnNome, btnTirar, btnFechar]:
        if repeticao: continue
        if foco == btnFechar: break
        if foco == btnEnviar:
          if enviar():
            enviou = true
            break
        elif foco == btnOuvir: ouvir()
        elif foco == btnNome: darNome()
        else: tirar()
        continue
    if msg.message == WM_CHAR and foco == lst and msg.wParam == VK_SPACE.WPARAM: continue
    if msg.message == WM_LBUTTONUP:
      if msg.hwnd == btnFechar: break
      if msg.hwnd == btnEnviar:
        if enviar():
          enviou = true
          break
        continue
      if msg.hwnd == btnOuvir:
        ouvir()
        continue
      if msg.hwnd == btnNome:
        darNome()
        continue
      if msg.hwnd == btnTirar:
        tirar()
        continue
    if msg.message == WM_SYSCOMMAND and msg.wParam == SC_CLOSE: break
    if IsDialogMessage(dlg, msg.addr) != 0:
      if msg.message == WM_KEYDOWN and msg.wParam == VK_TAB and not leitorDeTelaAtivo():
        let nf = GetFocus()
        if nf == lst:
          let i = atual()
          falar(if i >= 0: listaTexto(lst, i) else: getWinText(lbl))
        elif nf in [btnEnviar, btnOuvir, btnNome, btnTirar, btnFechar]: falar(getWinText(nf))
      elif msg.message == WM_KEYDOWN and foco == lst and not leitorDeTelaAtivo() and
           msg.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM, VK_HOME.WPARAM, VK_END.WPARAM]:
        let i = atual()
        if i >= 0: falar(listaTexto(lst, i))
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)

  discard enviou
  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)
