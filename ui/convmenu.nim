## Menus da tela de conversas: (1) "Mais opções das conversas" (botão que se alcança com Shift+Tab a partir
## da pesquisa) e (2) menu da tecla Aplicação sobre uma conversa da lista.
## Aqui fica só a interface e QUAIS itens aparecem; o estado e a execução estão em convregras.nim.
## O popup é o mesmo das mensagens (msgmenu.mostrarPopup): Tab/Shift+Tab andam como as setas.
import winim/lean
import std/strutils
import acessibilidade, winutil, msgacoes, msgmenu, convregras

const
  BASE_LISTA = 3000
  BASE_CONV = 3100
  BASE_SILENCIO = 3200

proc rotuloLista(a: AcaoLista): string =
  case a
  of alNovoGrupo: "Novo grupo"
  of alNovaComunidade: "Nova comunidade"
  of alMarcarTodasLidas: "Marcar todas como lidas"
  of alFavoritas: "Favoritas"
  of alAgendadas: "Mensagens agendadas"
  of alProcurarCanais: "Procurar canais para seguir"
  of alNenhuma: ""

proc rotuloConversa(a: AcaoConversa, info: ConversaInfo): string =
  case a
  of acBloquear: (if estaBloqueado(info): "Desbloquear" else: "Bloquear")
  of acAdicionarContato: "Adicionar aos contatos"
  of acLimparConversa: "Limpar conversa"
  of acArquivar: (if estaArquivada(info): "Desarquivar" else: "Arquivar")
  of acFixar: (if estaFixadaConv(info): "Desafixar conversa" else: "Fixar conversa")
  of acSilenciar:
    if info.canal: (if estaSilenciada(info): "Ativar notificações do canal" else: "Silenciar canal")
    else: (if estaSilenciada(info): "Ativar notificações" else: "Silenciar notificações")
  of acInfoCanal: "Informações do canal"
  of acDeixarDeSeguir: "Deixar de seguir"
  of acAdicionarMembros: "Adicionar membros"
  of acSairGrupo: "Sair do grupo"
  of acNenhuma: ""

proc rotuloDuracao(d: DuracaoSilencio): string =
  case d
  of ds8Horas: "8 horas"
  of ds1Semana: "1 semana"
  of dsSempre: "Sempre"
  of dsNenhuma: ""

proc acoesDaConversa*(info: ConversaInfo): seq[AcaoConversa] =
  ## Contato: Bloquear (e Adicionar aos contatos, se não estiver salvo). Grupo: sem essas duas.
  ## Limpar, Arquivar e Silenciar valem para qualquer conversa; Fixar não vale para arquivada (como no WhatsApp).
  ## Grupo ainda ativo: Sair do grupo e, havendo permissão, Adicionar membros.
  ## Canal: Informações, Silenciar (ligado/desligado) e Deixar de seguir.
  if info.canal:
    return @[acInfoCanal, acSilenciar, acDeixarDeSeguir]
  if not info.grupo:
    result.add acBloquear
    if not contatoSalvo(info): result.add acAdicionarContato
  result.add acLimparConversa
  result.add acArquivar
  if not info.arquivada: result.add acFixar
  result.add acSilenciar
  if podeAdicionarMembros(info): result.add acAdicionarMembros
  if podeSairDoGrupo(info): result.add acSairGrupo

proc perguntarLimpar*(pai: HWND, nome: string, apagarMidias: var bool): bool =
  ## Diálogo "Limpar conversa", como no WhatsApp: texto, caixa "apagar também as mídias" (desmarcada),
  ## botões Limpar e Cancelar. Tab percorre texto -> caixa -> Limpar -> Cancelar. Esc cancela.
  const
    ID_LIMP_TEXTO  = 7001
    ID_LIMP_CHK    = 7002
    ID_LIMP_OK     = 7003
    ID_LIMP_CANCEL = 7004
  apagarMidias = false
  let dlg = criarDialogoModal(pai, "Limpar conversa", 460, 250)
  if dlg == 0: return false
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let font = fontePadraoDialogo()
  let texto = "Limpar a conversa com " & nome & "? Todas as mensagens serão apagadas deste aparelho e do WhatsApp."
  let edTexto = criarControleDlg(dlg, "EDIT", texto,
    WS_TABSTOP or (ES_MULTILINE or ES_READONLY).DWORD, 12, 12, cw - 24, 70, ID_LIMP_TEXTO, font, WS_EX_CLIENTEDGE)
  let chk = mkCheck(dlg, "Apagar também as mídias desta conversa",
    12, 96, cw - 24, 26, ID_LIMP_CHK, false, font)
  let btnLimpar = criarControleDlg(dlg, "BUTTON", "Limpar",
    WS_TABSTOP or BS_PUSHBUTTON, 12, 150, (cw - 36) div 2, 36, ID_LIMP_OK, font)
  let btnCancelar = criarControleDlg(dlg, "BUTTON", "Cancelar",
    WS_TABSTOP or BS_PUSHBUTTON, 24 + (cw - 36) div 2, 150, (cw - 36) div 2, 36, ID_LIMP_CANCEL, font)

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(edTexto)
  falar("Limpar conversa. " & texto)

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

proc escolherContatos*(pai: HWND, titulo: string, nomes: seq[string],
                       textoConfirmar: string = "Adicionar"): seq[int] =
  ## Lista de contatos com marcação múltipla: Espaço marca/desmarca, Enter ou o botão de confirmar
  ## (textoConfirmar) confirma, Esc ou "Cancelar" fecha sem escolher. Devolve as posições marcadas.
  const
    ID_CONT_LISTA  = 7101
    ID_CONT_OK     = 7102
    ID_CONT_CANCEL = 7103
  if nomes.len == 0:
    falar("Nenhum contato disponível.")
    return
  let dlg = criarDialogoModal(pai, titulo, 480, 420)
  if dlg == 0: return
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  let font = fontePadraoDialogo()
  let lst = criarControleDlg(dlg, "LISTBOX", "",
    WS_TABSTOP or WS_VSCROLL or LBS_NOINTEGRALHEIGHT,
    12, 12, cw - 24, ch - 80, ID_CONT_LISTA, font, WS_EX_CLIENTEDGE)
  let btnOk = criarControleDlg(dlg, "BUTTON", textoConfirmar,
    WS_TABSTOP or BS_PUSHBUTTON, 12, ch - 56, (cw - 36) div 2, 36, ID_CONT_OK, font)
  let btnCancel = criarControleDlg(dlg, "BUTTON", "Cancelar",
    WS_TABSTOP or BS_PUSHBUTTON, 24 + (cw - 36) div 2, ch - 56, (cw - 36) div 2, 36, ID_CONT_CANCEL, font)

  var marc = newSeq[bool](nomes.len)
  for n in nomes:
    listaAdicionar(lst, n)
  discard SendMessageW(lst, LB_SETCURSEL, 0, 0)

  proc qtdMarcados(): int =
    for b in marc:
      if b: inc result

  proc alternarContatoAtual() =
    let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
    if i < 0 or i >= nomes.len: return
    marc[i] = not marc[i]
    let texto = if marc[i]: "Selecionado, " & nomes[i] else: nomes[i]
    discard SendMessageW(lst, WM_SETREDRAW, 0, 0)
    listaSubstituir(lst, i, texto)
    discard SendMessageW(lst, LB_SETCURSEL, i.WPARAM, 0)
    discard SendMessageW(lst, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(lst, nil, TRUE)
    falar((if marc[i]: "Selecionado, " else: "Desmarcado, ") & nomes[i])

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(lst)
  let dica = $nomes.len & " contatos. Espaço marca ou desmarca, Enter ou " & textoConfirmar &
    " confirma, Esc cancela."
  falar(if leitorDeTelaAtivo(): dica else: titulo & ". " & dica)

  var resultado = 0          # 0 = aberto, 1 = adicionar, 2 = cancelar
  var msg: MSG
  while resultado == 0 and IsWindow(dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    let foco = GetFocus()
    if msg.message == WM_CHAR and foco == lst and msg.wParam == VK_SPACE.WPARAM:
      continue
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      if msg.wParam == VK_ESCAPE or (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        resultado = 2
        break
      if foco == lst and msg.wParam == VK_SPACE:
        if (msg.lParam and (1 shl 30)) == 0: alternarContatoAtual()
        continue
      if foco == btnCancel and (msg.wParam == VK_RETURN or msg.wParam == VK_SPACE):
        resultado = 2
        break
      if msg.wParam == VK_RETURN or (msg.wParam == VK_SPACE and foco == btnOk):
        if qtdMarcados() > 0:
          resultado = 1
          break
        falar("Selecione ao menos um contato.")
        continue
    if msg.message == WM_LBUTTONDBLCLK and msg.hwnd == lst:
      alternarContatoAtual()
      continue
    if msg.message == WM_LBUTTONUP:
      if msg.hwnd == btnCancel:
        resultado = 2
        break
      if msg.hwnd == btnOk:
        if qtdMarcados() > 0:
          resultado = 1
          break
        falar("Selecione ao menos um contato.")
    if IsDialogMessage(dlg, msg.addr) != 0: continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)
    if msg.message == WM_KEYDOWN and msg.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM, VK_HOME.WPARAM, VK_END.WPARAM] and
       foco == lst and not leitorDeTelaAtivo():
      let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
      if i >= 0 and i < nomes.len:
        falar(listaTexto(lst, i))

  if resultado == 1:
    for i, b in marc:
      if b: result.add i
  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)

proc perguntarNomeGrupo*(pai: HWND): string =
  ## Campo de nome com confirmação por teclado, Esc para cancelar e rótulos lidos pelo leitor de tela.
  var rp: RECT
  discard GetWindowRect(pai, rp.addr)
  let larg = 420
  let alt = 190
  let x = rp.left + ((rp.right - rp.left) - larg) div 2
  let y = rp.top + ((rp.bottom - rp.top) - alt) div 2
  let dlg = CreateWindowExW(WS_EX_DLGMODALFRAME or WS_EX_TOPMOST, "#32770", "Criar grupo",
    WS_POPUP or WS_CAPTION or WS_SYSMENU or WS_VISIBLE, x.int32, y.int32, larg.int32, alt.int32, pai, 0, 0, nil)
  if dlg == 0: return
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right - rc.left
  let fonte = cast[WPARAM](GetStockObject(DEFAULT_GUI_FONT))
  let rotulo = CreateWindowExW(0, "STATIC", "Nome do grupo",
    WS_CHILD or WS_VISIBLE or SS_LEFT, 12, 12, cw - 24, 24, dlg, 0, 0, nil)
  let edNome = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", "",
    WS_CHILD or WS_VISIBLE or WS_TABSTOP or ES_AUTOHSCROLL, 12, 40, cw - 24, 30, dlg, 0, 0, nil)
  let btnOk = CreateWindowExW(0, "BUTTON", "Continuar",
    WS_CHILD or WS_VISIBLE or WS_TABSTOP or BS_DEFPUSHBUTTON, 12, 92, (cw - 36) div 2, 36, dlg, 0, 0, nil)
  let btnCancel = CreateWindowExW(0, "BUTTON", "Cancelar",
    WS_CHILD or WS_VISIBLE or WS_TABSTOP or BS_PUSHBUTTON, 24 + (cw - 36) div 2, 92, (cw - 36) div 2, 36, dlg, 0, 0, nil)
  for h in [rotulo, edNome, btnOk, btnCancel]:
    discard SendMessageW(h, WM_SETFONT, fonte, TRUE)
  discard SendMessageW(edNome, EM_SETLIMITTEXT, 100, 0)
  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(edNome)
  falar("Criar grupo. Digite o nome e pressione Continuar.")
  var resultado = 0
  var msg: MSG
  while resultado == 0 and IsWindow(dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    let foco = GetFocus()
    if msg.message in [WM_KEYDOWN, WM_SYSKEYDOWN]:
      if msg.wParam == VK_ESCAPE or (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        resultado = 2
        break
      if msg.wParam == VK_RETURN:
        if foco == btnCancel: resultado = 2
        else: resultado = 1
        break
    if msg.message == WM_LBUTTONUP:
      if msg.hwnd == btnOk: resultado = 1; break
      if msg.hwnd == btnCancel: resultado = 2; break
    if IsDialogMessage(dlg, msg.addr) != 0: continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)
  if resultado == 1: result = getWinText(edNome).strip()
  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)

proc escolherAcaoLista*(pai: HWND): AcaoLista =
  ## Devolve a opção escolhida (alNenhuma = menu fechado com Esc).
  let hMenu = CreatePopupMenu()
  for a in AcaoLista:
    if a == alNenhuma: continue
    discard AppendMenuW(hMenu, MF_STRING, (BASE_LISTA + ord(a)).UINT_PTR, rotuloLista(a))
  falar("Menu de opções das conversas.")
  let cmd = mostrarPopup(pai, hMenu)
  if cmd > BASE_LISTA and cmd <= BASE_LISTA + ord(high(AcaoLista)):
    return AcaoLista(cmd - BASE_LISTA)
  alNenhuma

proc escolherAcaoConversa*(pai: HWND, info: ConversaInfo, duracao: var DuracaoSilencio): AcaoConversa =
  ## Menu da tecla Aplicação. Silenciar abre um submenu de duração; com a conversa já silenciada o item
  ## vira "Ativar notificações" (volta acSilenciar com duracao = dsNenhuma).
  duracao = dsNenhuma
  let hMenu = CreatePopupMenu()
  for a in acoesDaConversa(info):
    if a == acSilenciar and not estaSilenciada(info) and not info.canal:
      let hSub = CreatePopupMenu()
      for d in [ds8Horas, ds1Semana, dsSempre]:
        discard AppendMenuW(hSub, MF_STRING, (BASE_SILENCIO + ord(d)).UINT_PTR, rotuloDuracao(d))
      discard AppendMenuW(hMenu, MF_POPUP, cast[UINT_PTR](hSub), rotuloConversa(a, info))
    else:
      discard AppendMenuW(hMenu, MF_STRING, (BASE_CONV + ord(a)).UINT_PTR, rotuloConversa(a, info))
  falar(if info.canal: "Menu de opções do canal." else: "Menu de opções da conversa.")
  let cmd = mostrarPopup(pai, hMenu)
  if cmd > BASE_SILENCIO and cmd <= BASE_SILENCIO + ord(high(DuracaoSilencio)):
    duracao = DuracaoSilencio(cmd - BASE_SILENCIO)
    return acSilenciar
  if cmd > BASE_CONV and cmd <= BASE_CONV + ord(high(AcaoConversa)):
    return AcaoConversa(cmd - BASE_CONV)
  acNenhuma
