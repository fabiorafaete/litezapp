## Mensagens agendadas: janela de agendar (Anexar > Agendar mensagem) e lista das agendadas
## ("Mais opções" > Mensagens agendadas), com cancelar. Regras e arquivo em core/agendamento.nim;
## o envio na hora certa é feito pelo main (temporizador + CMD_ENVIAR).
## Padrão dos diálogos "#32770" do LiteZapp: laço próprio + IsDialogMessage.
import winim/lean
import std/[strutils, times]
import acessibilidade, winutil, agendamento

const
  ID_AG_LBL_TEXTO  = 9951
  ID_AG_EDIT_TEXTO = 9952
  ID_AG_LBL_DATA   = 9953
  ID_AG_EDIT_DATA  = 9954
  ID_AG_LBL_HORA   = 9955
  ID_AG_EDIT_HORA  = 9956
  ID_AG_BTN_OK     = 9957
  ID_AG_BTN_CANCEL = 9958

  ID_LST_LBL       = 9961
  ID_LST_LISTA     = 9962
  ID_LST_BTN_TIRAR = 9963
  ID_LST_BTN_FECHAR = 9964

proc agoraUnix(): int64 = getTime().toUnix

proc agendarMensagemDialogo*(pai: HWND, chatId, nomeConversa: string, grupo: bool, textoInicial: string): bool =
  ## true = agendou (quem chama limpa o campo de mensagem).
  let font = fontePadraoDialogo()
  let dlg = criarDialogoModal(pai, "Agendar mensagem para " & nomeConversa, 560, 420)
  if dlg == 0: return false
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  let sug = sugestaoInicial(agoraUnix())
  discard criarControleDlg(dlg, "STATIC", "Mensagem", SS_LEFT, 12, 10, cw - 24, 20, ID_AG_LBL_TEXTO, font)
  let edtTexto = criarControleDlg(dlg, "EDIT", textoInicial.replace("\n", "\r\n").replace("\r\r\n", "\r\n"),
    WS_TABSTOP or ES_MULTILINE or ES_AUTOVSCROLL or ES_WANTRETURN or WS_VSCROLL,
    12, 32, cw - 24, 150, ID_AG_EDIT_TEXTO, font, WS_EX_CLIENTEDGE)
  discard criarControleDlg(dlg, "STATIC", "Data (dia/mês/ano, hoje ou amanhã)", SS_LEFT,
    12, 194, cw - 24, 20, ID_AG_LBL_DATA, font)
  let edtData = criarControleDlg(dlg, "EDIT", sug.data, WS_TABSTOP or ES_AUTOHSCROLL,
    12, 216, 220, 28, ID_AG_EDIT_DATA, font, WS_EX_CLIENTEDGE)
  discard criarControleDlg(dlg, "STATIC", "Hora (ex.: 15:30)", SS_LEFT, 12, 254, cw - 24, 20, ID_AG_LBL_HORA, font)
  let edtHora = criarControleDlg(dlg, "EDIT", sug.hora, WS_TABSTOP or ES_AUTOHSCROLL,
    12, 276, 120, 28, ID_AG_EDIT_HORA, font, WS_EX_CLIENTEDGE)
  let btnOk = criarControleDlg(dlg, "BUTTON", "Agendar", WS_TABSTOP or BS_PUSHBUTTON,
    cw - 244, ch - 46, 110, 34, ID_AG_BTN_OK, font)
  let btnCancel = criarControleDlg(dlg, "BUTTON", "Cancelar", WS_TABSTOP or BS_PUSHBUTTON,
    cw - 122, ch - 46, 110, 34, ID_AG_BTN_CANCEL, font)

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(if textoInicial.strip().len > 0: edtData else: edtTexto)
  falar("Agendar mensagem. " & (if textoInicial.strip().len > 0: "O texto do campo de mensagem já está aqui. " else: "") &
        "Escreva a mensagem, a data e a hora. Sugestão: " & textoQuando(
          block:
            var q: int64
            var e = ""
            if lerDataHora(sug.data, sug.hora, agoraUnix(), q, e): q else: agoraUnix() + 3600,
          agoraUnix()) & ". Ctrl+Enter agenda, Esc cancela. " &
        "A mensagem sai com o LiteZapp aberto; se estiver fechado na hora, sai quando abrir.", false)

  proc tentarAgendar(): bool =
    let texto = getWinText(edtTexto).replace("\r\n", "\n").strip()
    if texto.len == 0:
      falar("Escreva a mensagem.")
      discard SetFocus(edtTexto)
      return false
    var quando: int64
    var erro = ""
    if not lerDataHora(getWinText(edtData), getWinText(edtHora), agoraUnix(), quando, erro):
      falar(erro)
      discard SetFocus(if erro.startsWith("Hora"): edtHora else: edtData)
      return false
    if not agendarMensagem(chatId, nomeConversa, grupo, texto, quando):
      falar("Não foi possível salvar o agendamento.")
      return false
    falar("Mensagem agendada para " & textoQuando(quando, agoraUnix()) & ".", false)
    true

  var ok = false
  var msg: MSG
  while IsWindow(dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    let foco = GetFocus()
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      let repeticao = (msg.lParam and (1 shl 30)) != 0
      let ctrl = (GetKeyState(VK_CONTROL) and 0x8000) != 0
      if (msg.wParam == VK_ESCAPE and not repeticao) or
         (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      # Enter no texto quebra linha (como no campo de mensagem); Ctrl+Enter ou Enter nos outros campos agenda.
      if (msg.wParam == VK_RETURN and (foco != edtTexto or ctrl)) or
         (msg.wParam == VK_SPACE and foco in [btnOk, btnCancel]):
        if repeticao: continue
        if foco == btnCancel: break
        if tentarAgendar():
          ok = true
          break
        continue
    if msg.message == WM_LBUTTONUP:
      if msg.hwnd == btnCancel: break
      if msg.hwnd == btnOk:
        if tentarAgendar():
          ok = true
          break
        continue
    if msg.message == WM_SYSCOMMAND and msg.wParam == SC_CLOSE: break
    if IsDialogMessage(dlg, msg.addr) != 0:
      if msg.message == WM_KEYDOWN and msg.wParam == VK_TAB and not leitorDeTelaAtivo():
        let nf = GetFocus()
        if nf == edtTexto: falar("Mensagem")
        elif nf == edtData: falar("Data, " & getWinText(edtData))
        elif nf == edtHora: falar("Hora, " & getWinText(edtHora))
        elif nf in [btnOk, btnCancel]: falar(getWinText(nf))
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)

  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)
  ok

proc linhaAgendada(a: Agendada, agora: int64): string =
  var t = a.texto.replace("\n", " ")
  if t.len > 120: t = t[0 ..< 120] & "..."
  "Para " & a.nome & ", " & textoQuando(a.quando, agora) & ": " & t

proc abrirAgendadas*(pai: HWND) =
  ## Lista das agendadas (a próxima primeiro). Delete ou "Cancelar agendamento" tira da lista.
  let font = fontePadraoDialogo()
  let dlg = criarDialogoModal(pai, "Mensagens agendadas", 600, 440)
  if dlg == 0: return
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  let lbl = criarControleDlg(dlg, "STATIC", "", SS_LEFT, 12, 10, cw - 24, 20, ID_LST_LBL, font)
  let lst = criarControleDlg(dlg, "LISTBOX", "", WS_TABSTOP or WS_VSCROLL or LBS_NOINTEGRALHEIGHT or LBS_NOTIFY,
    12, 34, cw - 24, ch - 92, ID_LST_LISTA, font, WS_EX_CLIENTEDGE)
  let btnTirar = criarControleDlg(dlg, "BUTTON", "Cancelar agendamento", WS_TABSTOP or BS_PUSHBUTTON,
    12, ch - 46, 210, 34, ID_LST_BTN_TIRAR, font)
  let btnFechar = criarControleDlg(dlg, "BUTTON", "Fechar", WS_TABSTOP or BS_PUSHBUTTON,
    cw - 122, ch - 46, 110, 34, ID_LST_BTN_FECHAR, font)

  var lista: seq[Agendada]
  proc preencher(sel: int) =
    lista = carregarAgendadas()
    let agora = agoraUnix()
    discard SendMessageW(lst, LB_RESETCONTENT, 0, 0)
    for a in lista: listaAdicionar(lst, linhaAgendada(a, agora))
    setWinText(lbl, if lista.len == 0: "Nenhuma mensagem agendada."
                    elif lista.len == 1: "1 mensagem agendada" else: $lista.len & " mensagens agendadas")
    if lista.len > 0: discard SendMessageW(lst, LB_SETCURSEL, min(max(sel, 0), lista.len - 1).WPARAM, 0)

  preencher(0)
  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(lst)
  falar("Mensagens agendadas. " & getWinText(lbl) & "." &
        (if lista.len > 0: " " & listaTexto(lst, 0) & ". Delete cancela o agendamento." else: ""), false)

  proc tirar() =
    let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
    if i < 0 or i >= lista.len:
      falar("Nenhuma mensagem agendada selecionada.")
      return
    if MessageBoxW(dlg, "Cancelar o agendamento desta mensagem? Ela não será enviada.\r\n\r\n" & listaTexto(lst, i),
                   "Cancelar agendamento", (MB_YESNO or MB_ICONQUESTION).UINT) != IDYES:
      discard SetFocus(lst)
      return
    if cancelarAgendada(lista[i].id):
      preencher(i)
      falar("Agendamento cancelado. " & getWinText(lbl) & ".", false)
    else:
      falar("Não foi possível cancelar.")
    discard SetFocus(lst)

  var msg: MSG
  while IsWindow(dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    let foco = GetFocus()
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      let repeticao = (msg.lParam and (1 shl 30)) != 0
      if (msg.wParam == VK_ESCAPE and not repeticao) or
         (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      if msg.wParam == VK_DELETE and foco == lst:
        if not repeticao: tirar()
        continue
      if msg.wParam in [VK_SPACE.WPARAM, VK_RETURN.WPARAM] and foco in [btnTirar, btnFechar]:
        if repeticao: continue
        if foco == btnFechar: break
        tirar()
        continue
    if msg.message == WM_LBUTTONUP:
      if msg.hwnd == btnFechar: break
      if msg.hwnd == btnTirar:
        tirar()
        continue
    if msg.message == WM_SYSCOMMAND and msg.wParam == SC_CLOSE: break
    if IsDialogMessage(dlg, msg.addr) != 0:
      if msg.message == WM_KEYDOWN and msg.wParam == VK_TAB and not leitorDeTelaAtivo():
        let nf = GetFocus()
        if nf == lst:
          let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
          falar(if i >= 0: listaTexto(lst, i) else: getWinText(lbl))
        elif nf in [btnTirar, btnFechar]: falar(getWinText(nf))
      elif msg.message == WM_KEYDOWN and foco == lst and not leitorDeTelaAtivo() and
           msg.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM, VK_HOME.WPARAM, VK_END.WPARAM]:
        let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
        if i >= 0: falar(listaTexto(lst, i))
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)

  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)
