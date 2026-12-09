## Menus da tela de conversas: (1) "Mais opções das conversas" (botão que se alcança com Shift+Tab a partir
## da pesquisa) e (2) menu da tecla Aplicação sobre uma conversa da lista.
## Aqui fica só a interface e QUAIS itens aparecem; o estado e a execução estão em convregras.nim.
## O popup é o mesmo das mensagens (msgmenu.mostrarPopup): Tab/Shift+Tab andam como as setas.
import winim/lean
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
  of alNenhuma: ""

proc rotuloConversa(a: AcaoConversa, info: ConversaInfo): string =
  case a
  of acBloquear: (if estaBloqueado(info): "Desbloquear" else: "Bloquear")
  of acAdicionarContato: "Adicionar aos contatos"
  of acLimparConversa: "Limpar conversa"
  of acApagarConversa: "Apagar conversa"
  of acArquivar: (if estaArquivada(info): "Desarquivar" else: "Arquivar")
  of acFixar: (if estaFixadaConv(info): "Desafixar conversa" else: "Fixar conversa")
  of acSilenciar: (if estaSilenciada(info): "Ativar notificações" else: "Silenciar notificações")
  of acAdicionarMembros: "Adicionar membros"
  of acSairGrupo: "Sair do grupo"
  of acNenhuma: ""

proc rotuloDuracao(d: DuracaoSilencio): string =
  case d
  of ds8Horas: "8 horas"
  of ds1Semana: "1 semana"
  of dsSempre: "Sempre"
  of dsNenhuma: ""

proc adicionarCabecalho(hMenu: HMENU, texto: string) =
  ## Primeira linha do menu, só informativa (desabilitada), seguida de um separador. As setas
  ## começam nela, então o leitor de tela lê o nome da conversa antes das opções.
  discard AppendMenuW(hMenu, MF_STRING or MF_GRAYED, 0, texto)
  discard AppendMenuW(hMenu, MF_SEPARATOR, 0, nil)

proc acoesDaConversa*(info: ConversaInfo): seq[AcaoConversa] =
  ## Contato: Bloquear (e Adicionar aos contatos, se não estiver salvo). Grupo: sem essas duas.
  ## Apagar (ou Limpar, em grupo ativo), Arquivar e Silenciar valem para qualquer conversa; Fixar não vale para arquivada (como no WhatsApp).
  ## Grupo ainda ativo: Sair do grupo e, havendo permissão, Adicionar membros.
  if not info.grupo:
    result.add acBloquear
    if not contatoSalvo(info): result.add acAdicionarContato
  # Como na tela inicial do WhatsApp: uma opção só. "Apagar conversa" (com "apagar também as mídias")
  # para contato e grupo do qual já saiu; grupo ativo não pode ser apagado, então fica "Limpar conversa".
  if not info.grupo or not podeSairDoGrupo(info): result.add acApagarConversa
  else: result.add acLimparConversa
  result.add acArquivar
  if not info.arquivada: result.add acFixar
  result.add acSilenciar
  if podeAdicionarMembros(info): result.add acAdicionarMembros
  if podeSairDoGrupo(info): result.add acSairGrupo

proc perguntarLimpar*(pai: HWND, nome: string, apagarMidias: var bool, apagar = false): bool =
  ## Diálogo "Limpar conversa" (ou "Apagar conversa", com apagar = true), como no WhatsApp: texto, caixa
  ## "apagar também as mídias" (desmarcada), botões Limpar/Apagar e Cancelar. Tab percorre texto -> caixa ->
  ## botão -> Cancelar. Esc cancela.
  const
    ID_LIMP_TEXTO  = 7001
    ID_LIMP_CHK    = 7002
    ID_LIMP_OK     = 7003
    ID_LIMP_CANCEL = 7004
  apagarMidias = false
  let titulo = if apagar: "Apagar conversa" else: "Limpar conversa"
  let dlg = criarDialogoModal(pai, titulo, 460, 250)
  if dlg == 0: return false
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let font = fontePadraoDialogo()
  let texto = if apagar: "Apagar a conversa com " & nome & "? Ela sai da lista de conversas e todas as mensagens serão apagadas deste aparelho e do WhatsApp."
              else: "Limpar a conversa com " & nome & "? Todas as mensagens serão apagadas deste aparelho e do WhatsApp."
  let edTexto = criarControleDlg(dlg, "EDIT", texto,
    WS_TABSTOP or (ES_MULTILINE or ES_READONLY).DWORD, 12, 12, cw - 24, 70, ID_LIMP_TEXTO, font, WS_EX_CLIENTEDGE)
  let chk = mkCheck(dlg, "Apagar também as mídias desta conversa",
    12, 96, cw - 24, 26, ID_LIMP_CHK, false, font)
  let btnLimpar = criarControleDlg(dlg, "BUTTON", (if apagar: "Apagar" else: "Limpar"),
    WS_TABSTOP or BS_PUSHBUTTON, 12, 150, (cw - 36) div 2, 36, ID_LIMP_OK, font)
  let btnCancelar = criarControleDlg(dlg, "BUTTON", "Cancelar",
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

proc escolherContatos*(pai: HWND, titulo: string, nomes: seq[string]): seq[int] =
  ## Lista de contatos com marcação múltipla nativa: Espaço seleciona/desmarca, Enter confirma, Esc cancela.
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
  let btnOk = criarControleDlg(dlg, "BUTTON", "Adicionar",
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
  if not leitorDeTelaAtivo():
    falar(titulo)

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
  falar("Opções. " & titulo & ".")
  let cmd = mostrarPopup(pai, hMenu)
  if cmd > BASE_SILENCIO and cmd <= BASE_SILENCIO + ord(high(DuracaoSilencio)):
    duracao = DuracaoSilencio(cmd - BASE_SILENCIO)
    return acSilenciar
  if cmd > BASE_CONV and cmd <= BASE_CONV + ord(high(AcaoConversa)):
    return AcaoConversa(cmd - BASE_CONV)
  acNenhuma
