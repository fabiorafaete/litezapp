## Menu da tecla Aplicação (menu de contexto) e pergunta do Delete, no estilo do
## WhatsApp. Aqui ficam: (1) a REGRA de quais opções existem para cada mensagem e (2) o popup
## que mostra e devolve a escolha. Quem executa a ação é o chatview/msgacoes.
import winim/lean
import std/[strutils, tables, sets]
import acessibilidade, winutil, msgacoes, linkregras, transcricao

type
  AcaoMsg* = enum
    amNenhuma
    amDados, amResponder, amResponderPrivado, amAbrirConversa, amAbrirLink, amConfirmarLinks, amCopiar, amLerTexto,
    amReagir, amEncaminhar, amFixar, amFavoritar, amEditar, amVisualizar, amTranscrever, amAbrirEnquete, amTocarFigurinha, amFavoritarFigurinha, amReacoesCanal, amSalvar, amDenunciar, amApagar

  RespostaLink* = enum
    rlCancelar, rlAbrir, rlAbrirSempre   ## aviso de abertura: cancelar / abrir / abrir e não perguntar mais

  OpcaoApagar* = enum
    oaNenhuma, oaParaMim, oaParaTodos

const
  BASE_ACAO = 1000
  BASE_REACAO = 2000
  ID_SEM_REACAO = 2999
  REACOES = [("Curtir", "👍"), ("Amei", "❤️"), ("Risada", "😂"), ("Surpresa", "😮"),
             ("Triste", "😢"), ("Obrigado", "🙏")]

# ---------------------------------------------------------------------------------------------
# Regras (iguais ao WhatsApp)
# ---------------------------------------------------------------------------------------------

proc podeApagarParaTodos*(alvos: seq[MsgUi]): bool =
  ## Só quando TODAS as selecionadas são suas.
  if alvos.len == 0: return false
  for m in alvos:
    if not m.euMesmo or m.id.len == 0: return false
  true

proc msgEhEnquete*(m: MsgUi): bool =
  ## Texto montado em wpp_mensagens (poll_creation): "Enquete" ou "Enquete: pergunta".
  m.chave.len == 0 and m.id.len > 0 and not ehApagada(m) and
    (m.texto == "Enquete" or m.texto.startsWith("Enquete: "))

proc msgEhFigurinha*(m: MsgUi): bool =
  ## "Figurinha", "Figurinha com som" ou com descrição ("Figurinha: ..."), montado em wpp_mensagens.
  m.chave.len == 0 and m.id.len > 0 and not ehApagada(m) and
    (m.texto == "Figurinha" or m.texto.startsWith("Figurinha com som") or m.texto.startsWith("Figurinha: "))

proc acoesDoCanal(alvos: seq[MsgUi]): seq[AcaoMsg] =
  ## Atualização de canal: só leitura, como no WhatsApp: reagir, encaminhar, ver reações, copiar, abrir link,
  ## mídia (ver, transcrever, salvar), enquete e figurinha. Nada de responder, editar, fixar ou apagar.
  let unica = alvos.len == 1
  var algumaApagada = false
  var algumCopiavel = false
  for m in alvos:
    if ehApagada(m): algumaApagada = true
    if podeCopiar(m): algumCopiavel = true
  let m = alvos[0]
  if unica and m.chave.len == 0 and not ehApagada(m) and temLink(m.texto):
    result.add amAbrirLink
    if not deveConfirmarAbertura(): result.add amConfirmarLinks
  if algumCopiavel: result.add amCopiar
  if unica and podeCopiar(m): result.add amLerTexto
  if unica and not ehApagada(m): result.add amReagir
  if unica and not ehApagada(m) and m.id.len > 0: result.add amReacoesCanal
  if not algumaApagada: result.add amEncaminhar
  if not algumaApagada: result.add amFavoritar
  if unica and not ehApagada(m) and (m.texto.startsWith("Imagem") or m.texto.startsWith("Vídeo")):
    result.add amVisualizar
  if unica and m.chave.len == 0 and m.id.len > 0 and not ehApagada(m) and
     m.texto.startsWith("Mensagem de voz") and m.transcricao.strip().len == 0 and
     not m.transcrevendo and not transcricaoEmAndamento(m.id):
    result.add amTranscrever
  if unica and msgEhFigurinha(m): result.add amTocarFigurinha
  if unica and msgEhEnquete(m): result.add amAbrirEnquete
  if unica and ehMidia(m) and not ehApagada(m): result.add amSalvar

proc acoesDisponiveis*(alvos: seq[MsgUi], grupo: bool, canal = false): seq[AcaoMsg] =
  if alvos.len == 0: return
  if canal: return acoesDoCanal(alvos)
  let unica = alvos.len == 1
  var algumaApagada = false
  var algumCopiavel = false
  for m in alvos:
    if ehApagada(m): algumaApagada = true
    if podeCopiar(m): algumCopiavel = true
  let m = alvos[0]
  let deTerceiro = unica and not m.euMesmo
  let autor = if unica: autorDoId(m.id) else: ""

  if unica and not ehApagada(m) and (m.euMesmo or m.mencionados.len > 0): result.add amDados # 1
  if unica and not ehApagada(m): result.add amResponder                                    # 2
  if grupo and deTerceiro and autor.len > 0: result.add amResponderPrivado                 # 3
  if grupo and deTerceiro and autor.len > 0: result.add amAbrirConversa                    # 4
  if unica and m.chave.len == 0 and not ehApagada(m) and temLink(m.texto):                 # 5 (só com link)
    result.add amAbrirLink
    if not deveConfirmarAbertura(): result.add amConfirmarLinks                            # 6 (só se silenciou o aviso)
  if algumCopiavel: result.add amCopiar                                                    # 7
  if unica and podeCopiar(m): result.add amLerTexto                                        # 7b
  if unica and not ehApagada(m): result.add amReagir                                       # 8
  if not algumaApagada: result.add amEncaminhar                                            # 9
  if unica and not ehApagada(m): result.add amFixar                                        # 10
  if not algumaApagada: result.add amFavoritar                                             # 11
  if unica and podeEditar(m): result.add amEditar                                          # 12
  if unica and not ehApagada(m) and (m.texto.startsWith("Imagem") or m.texto.startsWith("Vídeo")):
    result.add amVisualizar                                                               # 13
  if unica and m.chave.len == 0 and m.id.len > 0 and not ehApagada(m) and
     m.texto.startsWith("Mensagem de voz") and m.transcricao.strip().len == 0 and
     not m.transcrevendo and not transcricaoEmAndamento(m.id):
    # Sempre aparece na mensagem de voz: se faltar algo (desligada, modelo ou chave), a ação explica e leva à configuração.
    result.add amTranscrever
  if unica and msgEhFigurinha(m): result.add amTocarFigurinha                           # figurinha com som
  if unica and msgEhFigurinha(m): result.add amFavoritarFigurinha
  if unica and msgEhEnquete(m): result.add amAbrirEnquete                               # votar / ver votos
  if unica and ehMidia(m) and not ehApagada(m): result.add amSalvar                        # 14
  if deTerceiro and not ehApagada(m): result.add amDenunciar                               # 15
  result.add amApagar                                                                      # 16

proc rotulo(a: AcaoMsg, alvos: seq[MsgUi], fixada, favorita: bool): string =
  case a
  of amDados: "Dados da mensagem"
  of amResponder: "Responder"
  of amResponderPrivado: "Responder em particular"
  of amAbrirConversa:
    let n = alvos[0].remetente
    "Abrir conversa com " & (if n.len > 0: n else: autorDoId(alvos[0].id).split('@')[0])
  of amAbrirLink:
    let n = contarLinks(alvos[0].texto)
    if n > 1: "Abrir link (" & $n & " links)" else: "Abrir link"
  of amConfirmarLinks: "Voltar a perguntar antes de abrir links"
  of amCopiar: "Copiar"
  of amLerTexto: "Ler texto completo"
  of amReagir: "Reagir"
  of amEncaminhar: "Encaminhar\tCtrl+E"
  of amFixar: (if fixada: "Desafixar" else: "Fixar")
  of amFavoritar: (if favorita: "Desfavoritar" else: "Favoritar")
  of amEditar: "Editar"
  of amVisualizar: "Visualizar mídia"
  of amTranscrever: "Transcrever mídia (Ctrl+T)"
  of amAbrirEnquete: "Abrir enquete (votar e ver votos)"
  of amTocarFigurinha: "Tocar som da figurinha\tEnter"
  of amFavoritarFigurinha: "Adicionar figurinha às favoritas"
  of amReacoesCanal: "Ver reações e visualizações"
  of amSalvar: "Salvar"
  of amDenunciar: "Denunciar"
  of amApagar: "Apagar\tDelete"
  of amNenhuma: ""

# ---------------------------------------------------------------------------------------------
# Popup (Tab/Shift+Tab andam como as setas, como no diálogo do WhatsApp)
# ---------------------------------------------------------------------------------------------

var hookTabMenu: HHOOK = 0

proc filtroTabMenu(nCode: cint, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  if nCode == 2 and lParam != 0:   # MSGF_MENU: mensagem do laço interno do menu
    let m = cast[ptr MSG](lParam)
    if m.message == WM_KEYDOWN and m.wParam == VK_TAB:
      m.wParam = (if (GetKeyState(VK_SHIFT) and 0x8000) != 0: VK_UP else: VK_DOWN).WPARAM
  CallNextHookEx(hookTabMenu, nCode, wParam, lParam)

proc mostrarPopup*(pai: HWND, hMenu: HMENU): int =
  ## Abre o menu na posição do cursor, já com o 1º item selecionado, e devolve o id escolhido (0 = nada).
  var pt: POINT
  discard GetCursorPos(pt.addr)
  hookTabMenu = SetWindowsHookExW(WH_MSGFILTER, cast[HOOKPROC](filtroTabMenu), HINSTANCE(0), GetCurrentThreadId())
  keybd_event(VK_DOWN.BYTE, 0, 0, 0)
  keybd_event(VK_DOWN.BYTE, 0, KEYEVENTF_KEYUP, 0)
  result = TrackPopupMenu(hMenu, 0x0100 or 0x0080, pt.x, pt.y, 0, pai, nil).int
  if hookTabMenu != 0:
    discard UnhookWindowsHookEx(hookTabMenu)
    hookTabMenu = 0
  discard DestroyMenu(hMenu)

proc escolherAcaoMsg*(pai: HWND, alvos: seq[MsgUi], grupo: bool, emoji: var string,
                      canal = false): AcaoMsg =
  ## Menu da tecla Aplicação. Se escolher uma reação, `emoji` volta preenchido (vazio = remover).
  emoji = ""
  let acoes = acoesDisponiveis(alvos, grupo, canal)
  if acoes.len == 0: return amNenhuma
  let fixada = alvos.len == 1 and estaFixada(alvos[0].id)
  let favorita = todasFavoritadas(alvos)

  let hMenu = CreatePopupMenu()
  for a in acoes:
    if a == amReagir:
      let hReacao = CreatePopupMenu()
      for i, r in REACOES:
        discard AppendMenuW(hReacao, MF_STRING, (BASE_REACAO + i).UINT_PTR, r[0] & " " & r[1])
      discard AppendMenuW(hReacao, MF_STRING, ID_SEM_REACAO.UINT_PTR, "Remover reação")
      discard AppendMenuW(hMenu, MF_POPUP, cast[UINT_PTR](hReacao), "Reagir")
    else:
      discard AppendMenuW(hMenu, MF_STRING, (BASE_ACAO + ord(a)).UINT_PTR, rotulo(a, alvos, fixada, favorita))

  falar("Menu de opções.")
  let cmd = mostrarPopup(pai, hMenu)
  if cmd >= BASE_ACAO and cmd < BASE_REACAO:
    return AcaoMsg(cmd - BASE_ACAO)
  if cmd >= BASE_REACAO and cmd < BASE_REACAO + REACOES.len:
    emoji = REACOES[cmd - BASE_REACAO][1]
    return amReagir
  if cmd == ID_SEM_REACAO: return amReagir
  amNenhuma

proc dialogoLista(pai: HWND, titulo: string, linhas: seq[string], anuncio: string, escolher: bool): int =
  ## Janelinha com uma lista simples (uma linha por item), navegável com as setas. NÃO é menu: o leitor de
  ## tela lê direto o item, sem dizer "menu". Esc fecha (-1). Enter fecha e devolve o índice do item atual
  ## (escolher) ou -1 (só leitura). Duplo clique também escolhe.
  result = -1
  if linhas.len == 0: return
  var rp: RECT
  discard GetWindowRect(pai, rp.addr)
  let larg = 380
  let alt = min(120 + linhas.len * 18, 360)
  let x = rp.left + ((rp.right - rp.left) - larg) div 2
  let y = rp.top + ((rp.bottom - rp.top) - alt) div 2
  let dlg = CreateWindowExW(WS_EX_DLGMODALFRAME or WS_EX_TOPMOST, "#32770", titulo,
    WS_POPUP or WS_CAPTION or WS_SYSMENU or WS_VISIBLE, x.int32, y.int32, larg.int32, alt.int32, pai, 0, 0, nil)
  if dlg == 0: return
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let lst = CreateWindowExW(WS_EX_CLIENTEDGE, "LISTBOX", "", WS_CHILD or WS_VISIBLE or WS_TABSTOP or
    WS_VSCROLL or LBS_NOINTEGRALHEIGHT, 0, 0, rc.right, rc.bottom, dlg, 0, 0, nil)
  discard SendMessageW(lst, WM_SETFONT, cast[WPARAM](GetStockObject(DEFAULT_GUI_FONT)), TRUE)
  for l in linhas:
    var w = utf8ToWchar(l)
    discard SendMessageW(lst, LB_ADDSTRING, 0, cast[LPARAM](w[0].addr))
  discard SendMessageW(lst, LB_SETCURSEL, 0, 0)

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(lst)
  falar(anuncio & " " & linhas[0])

  var msg: MSG
  while IsWindow(dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      if msg.wParam == VK_ESCAPE or (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4): break
      if msg.wParam == VK_RETURN:
        if escolher: result = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
        break
      if msg.wParam == VK_TAB: continue      # só há a lista
    if escolher and msg.message == WM_LBUTTONDBLCLK and msg.hwnd == lst:
      result = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
      break
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)
    if msg.message == WM_KEYDOWN and msg.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM, VK_HOME.WPARAM, VK_END.WPARAM] and
       not leitorDeTelaAtivo():
      let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
      if i >= 0: falar(listaTexto(lst, i))

  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)

proc mostrarTextoMensagem*(pai: HWND, titulo, texto: string) =
  ## Texto da mensagem num campo só de leitura: setas e Ctrl+setas leem, Shift seleciona, Ctrl+A seleciona
  ## tudo, Ctrl+C copia o que estiver selecionado. Botões Copiar tudo e Fechar. Esc fecha.
  if texto.len == 0: return
  let corpo = texto.replace("\r\n", "\n").replace("\r", "\n").replace("\n", "\r\n")
  let font = fontePadraoDialogo()
  let dlg = criarDialogoModal(pai, titulo, 620, 440)
  if dlg == 0: return
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  let edt = criarControleDlg(dlg, "EDIT", corpo,
    WS_TABSTOP or WS_VSCROLL or (ES_MULTILINE or ES_READONLY or ES_AUTOVSCROLL or ES_NOHIDESEL).DWORD,
    12, 12, cw - 24, ch - 70, 9971, font, WS_EX_CLIENTEDGE)
  let btnCopiar = criarControleDlg(dlg, "BUTTON", "Copiar tudo", WS_TABSTOP or BS_PUSHBUTTON,
    12, ch - 46, 160, 34, 9972, font)
  let btnFechar = criarControleDlg(dlg, "BUTTON", "Fechar", WS_TABSTOP or BS_PUSHBUTTON,
    cw - 122, ch - 46, 110, 34, 9973, font)
  let ordem = [edt, btnCopiar, btnFechar]
  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(edt)
  discard SendMessageW(edt, EM_SETSEL, 0, 0)
  falar(titulo & ". Somente leitura. Setas leem, Shift seleciona, Control A seleciona tudo, " &
        "Control C copia. Esc fecha.", false)

  proc copiarTudo() =
    if paraAreaDeTransferencia(dlg, texto): falar("Texto copiado.") else: falar("Não foi possível copiar.")

  var msg: MSG
  while IsWindow(dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    let foco = GetFocus()
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      let repeticao = (msg.lParam and (1 shl 30)) != 0
      let ctrl = GetKeyState(VK_CONTROL) < 0
      if (msg.wParam == VK_ESCAPE and not repeticao) or (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      if msg.wParam == VK_TAB and not ctrl:
        # Tab feito aqui: o campo multilinha não devolve o Tab e o IsDialogMessage selecionaria tudo ao entrar.
        var i = ordem.find(foco)
        if i < 0: i = 0
        let n = (i + (if GetKeyState(VK_SHIFT) < 0: ordem.len - 1 else: 1)) mod ordem.len
        discard SetFocus(ordem[n])
        if ordem[n] == edt: discard SendMessageW(edt, EM_SETSEL, 0, 0)
        if not leitorDeTelaAtivo(): falar(if ordem[n] == edt: "Texto da mensagem" else: getWinText(ordem[n]))
        continue
      if foco == edt and ctrl and msg.wParam == ord('A').WPARAM:
        discard SendMessageW(edt, EM_SETSEL, 0, -1)
        falar("Tudo selecionado.")
        continue
      if foco == edt and ctrl and msg.wParam == ord('C').WPARAM:
        var ini, fim: DWORD
        discard SendMessageW(edt, EM_GETSEL, cast[WPARAM](ini.addr), cast[LPARAM](fim.addr))
        if fim > ini:
          discard SendMessageW(edt, WM_COPY, 0, 0)
          falar("Copiado.")
        else:
          falar("Nada selecionado. Use Shift com as setas, ou Control A para tudo.")
        continue
      if (msg.wParam == VK_RETURN or msg.wParam == VK_SPACE) and foco in [btnCopiar, btnFechar]:
        if repeticao: continue
        if foco == btnFechar: break
        copiarTudo()
        continue
    if msg.message == WM_LBUTTONUP:
      if msg.hwnd == btnFechar: break
      if msg.hwnd == btnCopiar:
        copiarTudo()
        continue
    if msg.message == WM_SYSCOMMAND and msg.wParam == SC_CLOSE: break
    if IsDialogMessage(dlg, msg.addr) != 0: continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)

  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)

proc escolherNaLista*(pai: HWND, titulo: string, linhas: seq[string], anuncio: string): int =
  ## Lista de opções lida direto pelo leitor de tela (sem dizer "menu"). Enter escolhe; Esc devolve -1.
  dialogoLista(pai, titulo, linhas, anuncio, true)

proc perguntarApagar*(pai: HWND, paraTodos: bool): OpcaoApagar =
  ## Delete: lista com "Apagar para mim" (sempre) e "Apagar para todos" (só se todas forem suas), já visível
  ## e lida como em "Dados da mensagem". Enter executa na hora, sem pergunta extra; Esc cancela.
  var linhas = @["Apagar para mim"]
  if paraTodos: linhas.add "Apagar para todos"
  case dialogoLista(pai, "Apagar mensagem", linhas, "Apagar mensagem.", true)
  of 0: oaParaMim
  of 1: oaParaTodos
  else: oaNenhuma

proc mostrarDadosMsg*(pai: HWND, m: MsgUi, grupo: bool,
                      meusIds: HashSet[string] = initHashSet[string](),
                      mapaExtra: Table[string, string] = initTable[string, string]()) =
  ## "Dados da mensagem": uma linha por etapa e lista completa de mencionados. Só leitura: Esc ou Enter fecham.
  discard dialogoLista(pai, "Dados da mensagem", linhasDados(m, grupo, meusIds, mapaExtra),
                       "Dados da mensagem.", false)

# ---------------------------------------------------------------------------------------------
# Links: aviso antes de abrir (botões) e escolha quando a mensagem tem mais de um
# As REGRAS (o que é link, qual navegador, preferência) ficam em linkregras.nim; aqui só a tela.
# ---------------------------------------------------------------------------------------------

const
  CLASSE_DLG_LINK = "LiteZappDlgLink"
  ID_DLGLINK_ABRIR = 4101
  ID_DLGLINK_CANCELAR = 4103
  ID_DLGLINK_NAOPERGUNTAR = 4104
  LARG_DLG_LINK = 428      ## área útil da janelinha
  ALT_DLG_LINK = 164

var
  dlgLinkNomeClasse = utf8ToWchar(CLASSE_DLG_LINK)   ## fica vivo o programa todo: o Windows guarda o ponteiro
  dlgLinkRegistrada = false
  dlgLinkResposta = rlCancelar
  dlgLinkFim = false
  dlgLinkCaixa: HWND = 0   ## caixa "Não perguntar mais"

proc dlgLinkProc(hwnd: HWND, uMsg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  ## Só registra a escolha; quem fecha a janela é perguntarAbrirLink (reabilita a janela principal ANTES de
  ## destruir esta, senão o Windows passa o foco para outro programa).
  case uMsg
  of WM_COMMAND:
    case (wParam.int and 0xFFFF)
    of ID_DLGLINK_ABRIR:
      let marcada = dlgLinkCaixa != 0 and SendMessageW(dlgLinkCaixa, BM_GETCHECK, 0, 0) == BST_CHECKED
      dlgLinkResposta = if marcada: rlAbrirSempre else: rlAbrir
      dlgLinkFim = true
    of ID_DLGLINK_CANCELAR, IDCANCEL:
      dlgLinkResposta = rlCancelar
      dlgLinkFim = true
    else: discard
    return 0
  of WM_CLOSE:
    dlgLinkResposta = rlCancelar
    dlgLinkFim = true
    return 0
  else: discard
  DefWindowProcW(hwnd, uMsg, wParam, lParam)

proc registrarClasseDlgLink(): bool =
  if dlgLinkRegistrada: return true
  var wc: WNDCLASSEXW
  wc.cbSize = sizeof(WNDCLASSEXW).UINT
  wc.lpfnWndProc = dlgLinkProc
  wc.hInstance = GetModuleHandleW(nil)
  wc.hCursor = LoadCursorW(0, IDC_ARROW)
  wc.hbrBackground = (COLOR_BTNFACE + 1).HBRUSH
  wc.lpszClassName = cast[LPCWSTR](dlgLinkNomeClasse[0].addr)
  if RegisterClassExW(wc.addr) != 0 or GetLastError() == ERROR_CLASS_ALREADY_EXISTS:
    dlgLinkRegistrada = true
  dlgLinkRegistrada

proc perguntarAbrirLink*(pai: HWND, url: string, destino: DestinoLink): RespostaLink =
  ## Janelinha modal enxuta: uma linha dizendo que o link abre no navegador padrão do Windows (com o nome dele),
  ## o endereço (uma vez só), a caixa "Não perguntar mais" e [Abrir] / [Cancelar].
  ## Foco inicial em "Abrir" (Enter confirma). Tab avança e Shift+Tab volta pelos 4 itens; Esc cancela.
  ## Abrir com a caixa marcada devolve rlAbrirSempre.
  result = rlCancelar
  if not registrarClasseDlgLink():
    # sem a janela própria, a pergunta simples do Windows ainda protege o usuário
    return (if MessageBoxW(pai, "Abrir o link no navegador padrão?\n\n" & url, "Abrir link",
                           MB_YESNO or MB_ICONQUESTION) == IDYES: rlAbrir else: rlCancelar)

  let nav = if destino.nome.len > 0: " (" & destino.nome & ")" else: ""
  let info = "Abrir no navegador padrão" & nav & ":"

  let estilo = cast[DWORD](WS_POPUP or WS_CAPTION or WS_SYSMENU)
  let estiloEx = cast[DWORD](WS_EX_DLGMODALFRAME or WS_EX_TOPMOST)
  var rc = RECT(left: 0, top: 0, right: LARG_DLG_LINK, bottom: ALT_DLG_LINK)
  discard AdjustWindowRectEx(rc.addr, estilo, FALSE, estiloEx)
  let larg = rc.right - rc.left
  let alt = rc.bottom - rc.top
  var rp: RECT
  discard GetWindowRect(pai, rp.addr)
  let x = max(0, rp.left + ((rp.right - rp.left) - larg) div 2)
  let y = max(0, rp.top + ((rp.bottom - rp.top) - alt) div 2)

  let dlg = CreateWindowExW(estiloEx, cast[LPCWSTR](dlgLinkNomeClasse[0].addr), "Abrir link", estilo,
                            x.int32, y.int32, larg.int32, alt.int32, pai, 0, GetModuleHandleW(nil), nil)
  if dlg == 0: return

  let fonte = cast[WPARAM](GetStockObject(DEFAULT_GUI_FONT))
  let lblInfo = CreateWindowExW(0, "STATIC", info, WS_CHILD or WS_VISIBLE, 12, 12, 404, 18, dlg, 0, 0, nil)
  let edEnd = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", url,
                              WS_CHILD or WS_VISIBLE or WS_TABSTOP or WS_VSCROLL or ES_MULTILINE or
                              ES_READONLY or ES_AUTOVSCROLL, 12, 34, 404, 56, dlg, 0, 0, nil)
  let caixa = CreateWindowExW(0, "BUTTON", "Não perguntar mais",
                              WS_CHILD or WS_VISIBLE or WS_TABSTOP or BS_AUTOCHECKBOX,
                              12, 98, 404, 20, dlg, cast[HMENU](ID_DLGLINK_NAOPERGUNTAR), 0, nil)
  let btnAbrir = CreateWindowExW(0, "BUTTON", "Abrir", WS_CHILD or WS_VISIBLE or WS_TABSTOP or BS_DEFPUSHBUTTON,
                                 240, 124, 84, 28, dlg, cast[HMENU](ID_DLGLINK_ABRIR), 0, nil)
  let btnCancelar = CreateWindowExW(0, "BUTTON", "Cancelar", WS_CHILD or WS_VISIBLE or WS_TABSTOP or BS_PUSHBUTTON,
                                    332, 124, 84, 28, dlg, cast[HMENU](ID_DLGLINK_CANCELAR), 0, nil)
  for h in [lblInfo, edEnd, caixa, btnAbrir, btnCancelar]:
    discard SendMessageW(h, WM_SETFONT, fonte, TRUE)
  dlgLinkCaixa = caixa

  dlgLinkFim = false
  dlgLinkResposta = rlCancelar
  discard EnableWindow(pai, FALSE)
  discard ShowWindow(dlg, SW_SHOW)
  discard SetForegroundWindow(dlg)
  discard SetFocus(btnAbrir)
  falar("Abrir link" & nav & ".")

  let ordem = [edEnd, caixa, btnAbrir, btnCancelar]   # ordem do Tab
  var msg: MSG
  while not dlgLinkFim and IsWindow(dlg) != 0:
    let r = GetMessageW(msg.addr, 0, 0, 0)
    if r <= 0:
      if r == 0: PostQuitMessage(msg.wParam.int32)   # devolve o pedido de saída ao laço principal
      break
    if msg.message == WM_KEYDOWN:
      if msg.wParam == VK_ESCAPE:
        dlgLinkResposta = rlCancelar
        break
      if msg.wParam == VK_TAB:
        # navegação própria: Tab avança, Shift+Tab volta, dando a volta nas pontas
        let voltar = GetKeyState(VK_SHIFT) < 0
        var atual = 0
        let foco = GetFocus()
        for k in 0 ..< ordem.len:
          if ordem[k] == foco: atual = k
        let prox = if voltar: (atual + ordem.len - 1) mod ordem.len else: (atual + 1) mod ordem.len
        discard SetFocus(ordem[prox])
        continue
      if msg.wParam == VK_RETURN:
        # o Enter que abriu esta janela, se mantido apertado, repete: não pode confirmar sozinho
        if (msg.lParam and (1 shl 30)) != 0: continue
        if msg.hwnd == btnCancelar:
          discard SendMessageW(btnCancelar, BM_CLICK, 0, 0)
        else:
          discard SendMessageW(btnAbrir, BM_CLICK, 0, 0)   # Enter em qualquer outro item = botão padrão
        continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessageW(msg.addr)

  dlgLinkCaixa = 0
  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)
  result = dlgLinkResposta

proc escolherLink*(pai: HWND, urls: seq[string]): int =
  ## Mensagem com mais de um link: lista simples (como "Apagar mensagem"); Enter escolhe, Esc cancela (-1).
  dialogoLista(pai, "Links da mensagem", urls,
               "Esta mensagem tem " & $urls.len & " links. Escolha qual abrir.", true)

proc abrirLinkComAviso*(pai: HWND, entrada: string, forcarPergunta: bool = false): bool =
  ## Fluxo único de abertura de link (mensagens agora, Status depois): valida, avisa (a menos que o usuário já
  ## tenha escolhido "não perguntar mais") e entrega ao navegador padrão do Windows. `forcarPergunta` mostra o
  ## aviso mesmo com a preferência desligada. Devolve true se o link foi aberto.
  var url: string
  if not normalizarUrl(entrada, url):
    falar("Este link não pode ser aberto: endereço inválido ou de tipo não permitido.")
    return false
  var prefixo = ""
  if forcarPergunta or deveConfirmarAbertura():
    case perguntarAbrirLink(pai, url, destinoPadrao(url))
    of rlCancelar:
      falar("Cancelado.")
      return false
    of rlAbrirSempre:
      prefixo = if definirConfirmarAbertura(false): "Não vou mais perguntar. "
                else: "Não consegui salvar a preferência; vale só até fechar o programa. "
    of rlAbrir: discard
  falar(prefixo & "Abrindo o link no navegador padrão.")   # antes de abrir: o navegador toma o foco em seguida
  let r = abrirUrl(pai, url)
  if not r.ok:
    falar(r.mensagem)
    return false
  true

proc abrirLinksDaMensagem*(pai: HWND, texto: string, forcarPergunta: bool = false): bool =
  ## Enter / duplo clique / menu: abre o link do texto. Com mais de um, pergunta qual. Recebe só o texto, sem
  ## depender de MsgUi, então o Status usa a mesma função.
  let links = extrairLinks(texto)
  if links.len == 0:
    falar("Esta mensagem não tem link.")
    return false
  var escolhido = 0
  if links.len > 1:
    var urls: seq[string]
    for l in links: urls.add l.url
    escolhido = escolherLink(pai, urls)
    if escolhido < 0 or escolhido >= links.len: return false
  abrirLinkComAviso(pai, links[escolhido].url, forcarPergunta)
