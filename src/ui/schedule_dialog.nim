## Mensagens agendadas: tela para agendar (texto, dia e hora) e lista para ver e cancelar.
## Quem guarda e envia é o núcleo (CMD_AGENDAR / CMD_DESAGENDAR, wpp_scheduled.inc); a lista lê o banco
## pela conexão somente leitura da interface. De 10 minutos a 14 dias à frente, o servidor do WhatsApp envia;
## fora disso, só sai com o LiteZapp aberto e conectado na hora marcada (a tela avisa e pede confirmação).
import winim/lean
import std/[strutils, times]
import accessibility, winutil, wppapi, i18n, database, question_dialog, message_status

const
  ID_AG_LBL_TEXTO  = 9701
  ID_AG_EDIT_TEXTO = 9702
  ID_AG_LBL_DIA    = 9703
  ID_AG_CB_DIA     = 9704
  ID_AG_LBL_HORA   = 9705
  ID_AG_EDIT_HORA  = 9706
  ID_AG_BTN_OK     = 9707
  ID_AG_BTN_CANCEL = 9708

  ID_LAG_LBL       = 9711
  ID_LAG_LISTA     = 9712
  ID_LAG_BTN_TIRAR = 9713
  ID_LAG_BTN_FECHAR = 9714

  DIAS_NA_LISTA = 30

proc nomeDiaSemana(d: WeekDay): string =
  case d
  of dMon: t("segunda-feira", "Monday", "lunes")
  of dTue: t("terça-feira", "Tuesday", "martes")
  of dWed: t("quarta-feira", "Wednesday", "miércoles")
  of dThu: t("quinta-feira", "Thursday", "jueves")
  of dFri: t("sexta-feira", "Friday", "viernes")
  of dSat: t("sábado", "Saturday", "sábado")
  of dSun: t("domingo", "Sunday", "domingo")

proc inicioDoDia(d: DateTime): DateTime =
  dateTime(d.year, d.month, d.monthday, 0, 0, 0, 0, local())

proc nomeDoDia(i: int, d: DateTime): string =
  let base = nomeDiaSemana(d.weekday) & " " & dayAndMonth(d)
  if i == 0: t("Hoje, ", "Today, ", "Hoy, ") & base
  elif i == 1: t("Amanhã, ", "Tomorrow, ", "Mañana, ") & base
  else: base

proc lerHora*(s: string, h, m: var int): bool =
  ## Aceita 14:30, 14h30, 14.30, 1430 e 14 (hora cheia).
  var txt = s.strip().toLowerAscii()
  for c in ['h', '.', ' ']: txt = txt.replace($c, ":")
  if txt.endsWith(":"): txt.setLen(txt.len - 1)
  var hs, ms: string
  if ':' in txt:
    let p = txt.split(':', 1)
    hs = p[0]
    ms = p[1]
  elif txt.len in [3, 4] and txt.allCharsInSet({'0'..'9'}):
    hs = txt[0 ..< txt.len - 2]
    ms = txt[txt.len - 2 .. ^1]
  else:
    hs = txt
    ms = "0"
  if hs.len == 0 or ms.len == 0 or not hs.allCharsInSet({'0'..'9'}) or not ms.allCharsInSet({'0'..'9'}): return false
  h = parseInt(hs)
  m = parseInt(ms)
  h in 0..23 and m in 0..59

proc horaSugerida*(agora: DateTime): DateTime =
  ## A próxima hora cheia que o servidor do WhatsApp ainda aceita, com uns minutos para escrever a mensagem.
  let d = agora + minutes(15) + hours(1)
  dateTime(d.year, d.month, d.monthday, d.hour, 0, 0, 0, local())

proc comboAdicionar(cb: HWND, s: string) =
  var w = utf8ToWchar(s)
  discard SendMessageW(cb, CB_ADDSTRING, 0, cast[LPARAM](w[0].addr))

proc agendarMensagem*(pai: HWND, chatId: string, grupo: bool, nomeConversa, textoInicial: string): bool =
  ## Escreve a mensagem, escolhe o dia (hoje e os próximos 29) e a hora. Enter agenda, Esc cancela.
  ## true = agendou (quem chama pode limpar o campo de mensagem).
  if chatId.len == 0: return
  let font = fontePadraoDialogo()
  let dlg = criarDialogoModal(pai, t("Agendar mensagem para ", "Schedule message to ", "Programar mensaje para ") & nomeConversa, 560, 350)
  if dlg == 0: return
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  discard criarControleDlg(dlg, "STATIC", t("Mensagem", "Message", "Mensaje"), SS_LEFT, 12, 10, cw - 24, 20, ID_AG_LBL_TEXTO, font)
  let edtTexto = criarControleDlg(dlg, "EDIT", comQuebras(textoInicial),
    WS_TABSTOP or WS_VSCROLL or ES_MULTILINE or ES_AUTOVSCROLL or ES_AUTOHSCROLL or ES_WANTRETURN,
    12, 32, cw - 24, 76, ID_AG_EDIT_TEXTO, font, WS_EX_CLIENTEDGE)
  discard criarControleDlg(dlg, "STATIC", t("Dia", "Day", "Día"), SS_LEFT, 12, 120, cw - 24, 20, ID_AG_LBL_DIA, font)
  let cbDia = criarControleDlg(dlg, "COMBOBOX", "", WS_TABSTOP or WS_VSCROLL or CBS_DROPDOWNLIST,
    12, 142, cw - 24, 300, ID_AG_CB_DIA, font)
  let hoje = inicioDoDia(now())
  let sugerida = horaSugerida(now())
  for i in 0 ..< DIAS_NA_LISTA: comboAdicionar(cbDia, nomeDoDia(i, hoje + days(i)))
  discard SendMessageW(cbDia, CB_SETCURSEL, (if sugerida.monthday == hoje.monthday: 0 else: 1), 0)
  discard criarControleDlg(dlg, "STATIC", t("Hora, por exemplo 14:30", "Time, for example 14:30", "Hora, por ejemplo 14:30"),
    SS_LEFT, 12, 184, cw - 24, 20, ID_AG_LBL_HORA, font)
  let edtHora = criarControleDlg(dlg, "EDIT", sugerida.format("HH:mm"), WS_TABSTOP or ES_AUTOHSCROLL,
    12, 206, 140, 28, ID_AG_EDIT_HORA, font, WS_EX_CLIENTEDGE)
  definirNomeAcessivel(edtTexto, t("Mensagem", "Message", "Mensaje"))
  definirNomeAcessivel(cbDia, t("Dia", "Day", "Día"))
  definirNomeAcessivel(edtHora, t("Hora", "Time", "Hora"))
  let btnOk = criarControleDlg(dlg, "BUTTON", t("Agendar", "Schedule", "Programar"), WS_TABSTOP or BS_PUSHBUTTON,
    cw - 244, ch - 46, 110, 34, ID_AG_BTN_OK, font)
  let btnCancel = criarControleDlg(dlg, "BUTTON", t("Cancelar", "Cancel", "Cancelar"), WS_TABSTOP or BS_PUSHBUTTON,
    cw - 122, ch - 46, 110, 34, ID_AG_BTN_CANCEL, font)

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(edtTexto)
  falar(t("Agendar mensagem. Escreva a mensagem, depois Tab para o dia e a hora. Enter agenda, Shift+Enter quebra a linha, Esc cancela. " &
          "De 10 minutos a 14 dias à frente, o WhatsApp envia mesmo com o computador desligado.",
          "Schedule message. Type the message, then Tab to the day and time. Enter schedules, Shift+Enter breaks the line, Esc cancels. " &
          "From 10 minutes to 14 days ahead, WhatsApp sends it even with the computer off.",
          "Programar mensaje. Escribe el mensaje, luego Tab para el día y la hora. Intro programa, Mayús+Intro rompe la línea, Esc cancela. " &
          "De 10 minutos a 14 días de antelación, WhatsApp lo envía aunque la computadora esté apagada."), false)

  proc tentarAgendar(): bool =
    let texto = plainBreaks(getWinText(edtTexto)).strip().replace($SEP_CAMPO, " ")
    if texto.len == 0:
      falar(t("Escreva a mensagem.", "Type the message.", "Escribe el mensaje."))
      discard SetFocus(edtTexto)
      return false
    var h, m: int
    if not lerHora(getWinText(edtHora), h, m):
      falar(t("Hora inválida. Escreva assim: 14:30.", "Invalid time. Type it like 14:30.", "Hora inválida. Escríbela así: 14:30."))
      discard SetFocus(edtHora)
      return false
    let i = max(0, SendMessageW(cbDia, CB_GETCURSEL, 0, 0).int)
    let d = hoje + days(i)
    let quando = dateTime(d.year, d.month, d.monthday, h, m, 0, 0, local())
    let unixQuando = quando.toTime.toUnix
    if unixQuando <= getTime().toUnix() + 30:
      falar(t("Esse horário já passou. Escolha outro.", "That time has already passed. Choose another.",
              "Esa hora ya pasó. Elige otra."))
      discard SetFocus(edtHora)
      return false
    # 5 s de folga: até o núcleo receber o comando, o prazo não pode ter vencido.
    if not agendaCabeNoServidor(unixQuando, getTime().toUnix() + 5) and
       not askQuestion(dlg, t("Agendar mensagem", "Schedule message", "Programar mensaje"),
         t("Agendar assim mesmo?", "Schedule anyway?", "¿Programar igualmente?"),
         t("O WhatsApp só envia sozinho de 10 minutos a 14 dias à frente. Nesse horário, o LiteZapp precisa estar aberto.",
           "WhatsApp only sends by itself from 10 minutes to 14 days ahead. At that time, LiteZapp must be open.",
           "WhatsApp solo envía por su cuenta de 10 minutos a 14 días de antelación. A esa hora, LiteZapp debe estar abierto."),
         t("Agendar assim mesmo", "Schedule anyway", "Programar igualmente"),
         t("Mudar horário", "Change time", "Cambiar hora")):
      discard SetFocus(edtHora)
      return false
    enviarComando(CMD_AGENDAR, chatId & SEP_CAMPO & (if grupo: "1" else: "0") & SEP_CAMPO & $unixQuando &
                  SEP_CAMPO & nomeConversa.replace($SEP_CAMPO, " ") & SEP_CAMPO & texto)
    true

  var agendou = false
  var msg: MSG
  darTeclas(dlg)
  while IsWindow(dlg) != 0 and nextModalMessage(msg):
    traduzirTeclaAcesso(dlg, msg)
    let foco = GetFocus()
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      let repeticao = (msg.lParam and (1 shl 30)) != 0
      # Esc com a lista de dias aberta só fecha a lista.
      if msg.wParam == VK_ESCAPE and foco == cbDia and SendMessageW(cbDia, CB_GETDROPPEDSTATE, 0, 0) != 0:
        discard
      elif (msg.wParam == VK_ESCAPE and not repeticao) or
           (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      elif msg.wParam == VK_RETURN and foco == edtTexto and GetKeyState(VK_SHIFT) < 0:
        discard                        # line break in the message
      elif msg.wParam == VK_RETURN or (msg.wParam == VK_SPACE and foco in [btnOk, btnCancel]):
        if repeticao: continue
        if foco == cbDia and SendMessageW(cbDia, CB_GETDROPPEDSTATE, 0, 0) != 0:
          discard
        elif foco == btnCancel: break
        else:
          if tentarAgendar():
            agendou = true
            break
          continue
    if msg.message == WM_LBUTTONUP:
      if msg.hwnd == btnCancel: break
      if msg.hwnd == btnOk:
        if tentarAgendar():
          agendou = true
          break
        continue
    if msg.message == WM_SYSCOMMAND and msg.wParam == SC_CLOSE: break
    if IsDialogMessage(dlg, msg.addr) != 0:
      if msg.message == WM_KEYDOWN and msg.wParam == VK_TAB and not leitorDeTelaAtivo():
        let nf = GetFocus()
        if nf == edtTexto: falar(t("Mensagem", "Message", "Mensaje"))
        elif nf == cbDia: falar(t("Dia, ", "Day, ", "Día, ") & getWinText(cbDia))
        elif nf == edtHora: falar(t("Hora, ", "Time, ", "Hora, ") & getWinText(edtHora))
        elif nf in [btnOk, btnCancel]: falar(getWinText(nf))
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)

  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)
  if not agendou: falar(t("Agendamento cancelado.", "Scheduling canceled.", "Programación cancelada."), false)
  agendou

proc textoDaAgendada(a: Agendada): string =
  let d = fromUnix(a.quando).local
  let hoje = inicioDoDia(now())
  let dif = int((inicioDoDia(d).toTime - hoje.toTime).inDays)
  let dia = if dif in 0 ..< DIAS_NA_LISTA: nomeDoDia(dif, d) else: shortDate(d)
  let quem = if a.nome.len > 0: a.nome else: a.chatId
  quem & ", " & dia & t(" às ", " at ", " a las ") & d.format("HH:mm") & ": " & a.texto.replace("\n", " ") &
    (if a.ack == ACK_FALHA: t(" (o WhatsApp não enviou)", " (WhatsApp did not send it)", " (WhatsApp no lo envió)")
     elif a.rkid.len > 0: t(" (o WhatsApp envia)", " (WhatsApp sends it)", " (lo envía WhatsApp)")
     else: t(" (só com o LiteZapp aberto)", " (only with LiteZapp open)", " (solo con LiteZapp abierto)"))

proc temAgendadas*(): bool =
  ## Há mensagem agendada pendente? Sem nenhuma, "Mensagens agendadas" nem aparece no menu Anexar.
  if abrirBancoLeitura():
    try: result = carregarAgendadas().len > 0
    except CatchableError: discard

proc listarAgendadas*(pai: HWND) =
  ## Todas as mensagens agendadas, da mais próxima para a mais distante. Delete ou o botão cancela uma.
  var itens: seq[Agendada]
  if abrirBancoLeitura():
    try: itens = carregarAgendadas()
    except CatchableError: discard
  let font = fontePadraoDialogo()
  let dlg = criarDialogoModal(pai, t("Mensagens agendadas", "Scheduled messages", "Mensajes programados"), 620, 420)
  if dlg == 0: return
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  let lbl = criarControleDlg(dlg, "STATIC", t("Mensagens agendadas", "Scheduled messages", "Mensajes programados"),
    SS_LEFT, 12, 10, cw - 24, 20, ID_LAG_LBL, font)
  let lst = criarControleDlg(dlg, "LISTBOX", "", WS_TABSTOP or WS_VSCROLL or LBS_NOINTEGRALHEIGHT or LBS_NOTIFY,
    12, 32, cw - 24, ch - 96, ID_LAG_LISTA, font, WS_EX_CLIENTEDGE)
  definirNomeAcessivel(lst, getWinText(lbl))
  let btnTirar = criarControleDlg(dlg, "BUTTON", t("Cancelar agendamento", "Cancel scheduled message", "Cancelar programación"),
    WS_TABSTOP or BS_PUSHBUTTON, 12, ch - 50, 240, 34, ID_LAG_BTN_TIRAR, font)
  let btnFechar = criarControleDlg(dlg, "BUTTON", t("Fechar", "Close", "Cerrar"), WS_TABSTOP or BS_PUSHBUTTON,
    cw - 132, ch - 50, 120, 34, ID_LAG_BTN_FECHAR, font)

  proc preencher() =
    discard SendMessageW(lst, LB_RESETCONTENT, 0, 0)
    if itens.len == 0:
      listaAdicionar(lst, t("Nenhuma mensagem agendada.", "No scheduled messages.", "No hay mensajes programados."))
    else:
      for a in itens: listaAdicionar(lst, textoDaAgendada(a))
    discard SendMessageW(lst, LB_SETCURSEL, 0, 0)
    discard EnableWindow(btnTirar, if itens.len > 0: TRUE else: FALSE)
  preencher()

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(lst)
  falar(t("Mensagens agendadas, ", "Scheduled messages, ", "Mensajes programados, ") & $itens.len & ". " &
        listaTexto(lst, 0) & t(" Delete cancela a selecionada.", " Delete cancels the selected one.", " Suprimir cancela la seleccionada."), false)

  proc tirarSelecionada() =
    let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
    if i < 0 or i >= itens.len: return
    if not askQuestion(dlg, t("Cancelar agendamento", "Cancel scheduled message", "Cancelar programación"),
         t("Cancelar esta mensagem agendada?", "Cancel this scheduled message?", "¿Cancelar este mensaje programado?"),
         textoDaAgendada(itens[i]), t("Sim, cancelar", "Yes, cancel", "Sí, cancelar"), t("Não", "No", "No")):
      discard SetFocus(lst)
      return
    enviarComando(CMD_DESAGENDAR, $itens[i].id)
    itens.delete(i)
    preencher()
    discard SendMessageW(lst, LB_SETCURSEL, min(i, max(0, itens.len - 1)).WPARAM, 0)
    discard SetFocus(lst)

  var msg: MSG
  darTeclas(dlg)
  while IsWindow(dlg) != 0 and nextModalMessage(msg):
    traduzirTeclaAcesso(dlg, msg)
    let foco = GetFocus()
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      let repeticao = (msg.lParam and (1 shl 30)) != 0
      if (msg.wParam == VK_ESCAPE and not repeticao) or
         (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      if msg.wParam == VK_DELETE and foco == lst and not repeticao:
        tirarSelecionada()
        if itens.len == 0: break           # cancelou a última: não há mais o que mostrar
        continue
      if msg.wParam == VK_RETURN or (msg.wParam == VK_SPACE and foco in [btnTirar, btnFechar]):
        if repeticao: continue
        if foco == btnFechar: break
        if foco == btnTirar:
          tirarSelecionada()
          if itens.len == 0: break
          continue
        if msg.wParam == VK_RETURN: continue
    if msg.message == WM_LBUTTONUP:
      if msg.hwnd == btnFechar: break
      if msg.hwnd == btnTirar:
        tirarSelecionada()
        if itens.len == 0: break
        continue
    if msg.message == WM_SYSCOMMAND and msg.wParam == SC_CLOSE: break
    if IsDialogMessage(dlg, msg.addr) != 0:
      if msg.message == WM_KEYDOWN and not leitorDeTelaAtivo():
        let nf = GetFocus()
        if msg.wParam == VK_TAB:
          if nf == lst: falar(listaTexto(lst, max(0, SendMessageW(lst, LB_GETCURSEL, 0, 0).int)))
          elif nf in [btnTirar, btnFechar]: falar(getWinText(nf))
        elif nf == lst and msg.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM, VK_HOME.WPARAM, VK_END.WPARAM]:
          let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
          if i >= 0: falar(listaTexto(lst, i))
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)

  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)
