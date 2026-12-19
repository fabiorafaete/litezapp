## Menu da tecla Aplicação (menu de contexto) e pergunta do Delete, no estilo do
## WhatsApp. Aqui ficam: (1) a REGRA de quais opções existem para cada mensagem e (2) o popup
## que mostra e devolve a escolha. Quem executa a ação é o chatview/msgacoes.
import winim/lean
import std/[strutils, tables, sets]
import acessibilidade, winutil, msgacoes, linkregras, transcricao, i18n, msgstatus

type
  AcaoMsg* = enum
    amNenhuma
    amAbrirEnquete, amConversarContato, amAdicionarContato, amDados, amResponder, amIrRespondida, amResponderPrivado, amAbrirConversa, amAbrirLink, amConfirmarLinks, amCopiar, amLerTexto,
    amReagir, amEncaminhar, amFixar, amFavoritar, amEditar, amVisualizar, amTranscrever, amSalvar, amDenunciar, amApagar, amTentarNovamente

  RespostaLink* = enum
    rlCancelar, rlAbrir, rlAbrirSempre   ## aviso de abertura: cancelar / abrir / abrir e não perguntar mais

  OpcaoApagar* = enum
    oaNenhuma, oaParaMim, oaParaTodos

const
  BASE_ACAO = 1000
  BASE_REACAO = 2000
  ID_SEM_REACAO = 2999

proc reacoes(): array[6, tuple[nome, emoji: string]] =
  [(t("Curtir", "Like", "Me gusta"), "👍"),
   (t("Amei", "Love", "Me encanta"), "❤️"),
   (t("Risada", "Laugh", "Risa"), "😂"),
   (t("Surpresa", "Surprise", "Sorpresa"), "😮"),
   (t("Triste", "Sad", "Triste"), "😢"),
   (t("Obrigado", "Thanks", "Gracias"), "🙏")]

const
  REACOES_CHAT* = [
    ("Polegar para cima", "👍"),
    ("Coração vermelho", "❤️"),
    ("Rosto chorando de rir", "😂"),
    ("Rosto surpreso / boca aberta", "😮"),
    ("Rosto chorando", "😢"),
    ("Mãos juntas / obrigado", "🙏")
  ]
  REACOES_STATUS* = [
    ("Rosto sorridente com olhos de coração", "😍"),
    ("Rosto chorando de rir", "😂"),
    ("Rosto surpreso / boca aberta", "😮"),
    ("Rosto chorando", "😢"),
    ("Mãos juntas / obrigado", "🙏"),
    ("Mãos aplaudindo", "👏"),
    ("Cone de festa / comemoração", "🎉"),
    ("Cem pontos", "💯")
  ]

proc nomeReacao(pt: string): string =
  ## O emoji fica na constante (outros módulos indexam por ela); só o nome muda de idioma.
  case pt
  of "Polegar para cima": t("Polegar para cima", "Thumbs up", "Pulgar hacia arriba")
  of "Coração vermelho": t("Coração vermelho", "Red heart", "Corazón rojo")
  of "Rosto chorando de rir": t("Rosto chorando de rir", "Face with tears of joy", "Cara llorando de risa")
  of "Rosto surpreso / boca aberta": t("Rosto surpreso / boca aberta", "Surprised face", "Cara sorprendida")
  of "Rosto chorando": t("Rosto chorando", "Crying face", "Cara llorando")
  of "Mãos juntas / obrigado": t("Mãos juntas / obrigado", "Folded hands", "Manos juntas")
  of "Rosto sorridente com olhos de coração": t("Rosto sorridente com olhos de coração", "Smiling face with heart-eyes", "Cara sonriente con ojos de corazón")
  of "Mãos aplaudindo": t("Mãos aplaudindo", "Clapping hands", "Manos aplaudiendo")
  of "Cone de festa / comemoração": t("Cone de festa / comemoração", "Party popper", "Cono de fiesta")
  of "Cem pontos": t("Cem pontos", "Hundred points", "Cien puntos")
  else: pt

# ---------------------------------------------------------------------------------------------
# Regras (iguais ao WhatsApp)
# ---------------------------------------------------------------------------------------------

proc podeApagarParaTodos*(alvos: seq[MsgUi]): bool =
  ## Só quando TODAS as selecionadas são suas.
  if alvos.len == 0: return false
  for m in alvos:
    if not m.euMesmo or m.id.len == 0: return false
  true

proc acoesDisponiveis*(alvos: seq[MsgUi], grupo: bool, contatoSalvo = false): seq[AcaoMsg] =
  ## contatoSalvo: mensagem de contato em que todos já estão na agenda (não há o que adicionar).
  if alvos.len == 0: return
  let unica = alvos.len == 1
  var algumaApagada = false
  var algumCopiavel = false
  for m in alvos:
    if ehApagada(m): algumaApagada = true
    if podeCopiar(m): algumCopiavel = true
  let m = alvos[0]
  let deTerceiro = unica and not m.euMesmo
  let autor = if unica: autorDaMsg(m) else: ""

  if unica and m.chave.len > 0 and m.ack == ACK_FALHA: result.add amTentarNovamente           # -1 (falha no envio)
  if unica and m.chave.len == 0 and not ehApagada(m) and msgEhEnquete(m): result.add amAbrirEnquete # 0 (só enquete)
  if unica and msgEhContato(m):                                                            # só contato
    result.add amConversarContato
    if not contatoSalvo: result.add amAdicionarContato
  if unica and not ehApagada(m) and (m.euMesmo or m.mencionados.len > 0): result.add amDados # 1
  if unica and not ehApagada(m): result.add amResponder                                    # 2
  if unica and not ehApagada(m) and m.citTipo.len > 0 and not m.citTipo.startsWith("status"):
    result.add amIrRespondida                                                              # 2b (só em respostas)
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
     not m.transcrevendo and not transcricaoEmAndamento(m.id) and transcricaoDisponivel():
    result.add amTranscrever
  if unica and ehMidia(m) and not ehApagada(m): result.add amSalvar                        # 14
  if deTerceiro and not ehApagada(m): result.add amDenunciar                               # 15
  result.add amApagar                                                                      # 16

proc rotulo(a: AcaoMsg, alvos: seq[MsgUi], fixada, favorita: bool): string =
  case a
  of amAbrirEnquete: t("Abrir enquete", "Open poll", "Abrir encuesta")
  of amConversarContato: t("Conversar", "Message", "Enviar mensaje")
  of amAdicionarContato: t("Adicionar", "Add", "Añadir")
  of amDados: t("Dados da mensagem", "Message info", "Datos del mensaje")
  of amResponder: t("Responder\tAlt+R", "Reply\tAlt+R", "Responder\tAlt+R")
  of amIrRespondida: t("Ir para a mensagem respondida\tAlt+Shift+Q", "Go to the replied message\tAlt+Shift+Q", "Ir al mensaje respondido\tAlt+Shift+Q")
  of amResponderPrivado: t("Responder em particular", "Reply privately", "Responder en privado")
  of amAbrirConversa:
    let n = alvos[0].remetente
    t("Abrir conversa com ", "Open chat with ", "Abrir chat con ") & escaparTecla(if n.len > 0: n else: autorDaMsg(alvos[0]).split('@')[0])
  of amAbrirLink:
    let n = contarLinks(alvos[0].texto)
    if n > 1: t("Abrir link (", "Open link (", "Abrir enlace (") & $n & t(" links)", " links)", " enlaces)")
    else: t("Abrir link", "Open link", "Abrir enlace")
  of amConfirmarLinks: t("Voltar a perguntar antes de abrir links", "Ask again before opening links", "Volver a preguntar antes de abrir enlaces")
  of amCopiar: t("Copiar", "Copy", "Copiar")
  of amLerTexto: t("Ler texto completo", "Read full text", "Leer texto completo")
  of amReagir: t("Reagir", "React", "Reaccionar")
  of amEncaminhar: t("Encaminhar\tCtrl+E", "Forward\tCtrl+E", "Reenviar\tCtrl+E")
  of amFixar: (if fixada: t("Desafixar", "Unpin", "Dejar de fijar") else: t("Fixar", "Pin", "Fijar"))
  of amFavoritar: (if favorita: t("Desfavoritar", "Unfavorite", "Quitar de favoritos") else: t("Favoritar", "Favorite", "Marcar como favorito"))
  of amEditar: t("Editar\tAlt+E", "Edit\tAlt+E", "Editar\tAlt+E")
  of amVisualizar: t("Visualizar mídia", "View media", "Ver archivo")
  of amTranscrever: t("Transcrever mídia\tCtrl+T", "Transcribe media\tCtrl+T", "Transcribir archivo\tCtrl+T")
  of amSalvar: t("Salvar", "Save", "Guardar")
  of amDenunciar: t("Denunciar", "Report", "Denunciar")
  of amApagar: t("Apagar\tDelete", "Delete\tDelete", "Eliminar\tSupr")
  of amTentarNovamente: t("Tentar novamente", "Retry", "Reintentar")
  of amNenhuma: ""

# ---------------------------------------------------------------------------------------------
# Popup (Tab/Shift+Tab andam como as setas, como no diálogo do WhatsApp)
# ---------------------------------------------------------------------------------------------

var
  hookTabMenu: HHOOK = 0
  menuSemVolta: HMENU = 0   ## menu aberto que não dá a volta nas pontas (0 = comportamento padrão do Windows)

proc estadoItemMenu(h: HMENU, i: int): UINT = GetMenuState(h, i.UINT, MF_BYPOSITION)

proc itemRealcado(h: HMENU): int =
  ## Posição do item destacado no menu, ou -1.
  result = -1
  for i in 0 ..< GetMenuItemCount(h).int:
    let st = estadoItemMenu(h, i)
    if st != UINT.high and (st and MF_HILITE) != 0: return i

proc menuEmUso(raiz: HMENU): HMENU =
  ## O menu onde as setas estão agindo: o submenu aberto mais fundo que já tem item destacado.
  result = raiz
  while true:
    let i = itemRealcado(result)
    if i < 0: return
    let sub = GetSubMenu(result, i.int32)
    if sub == 0 or itemRealcado(sub) < 0: return
    result = sub

proc pontasDoMenu(h: HMENU): tuple[primeiro, ultimo: int] =
  ## Primeiro e último item navegáveis (separadores não contam).
  result = (-1, -1)
  for i in 0 ..< GetMenuItemCount(h).int:
    let st = estadoItemMenu(h, i)
    # item com submenu traz a contagem no byte alto (pode acender o bit de separador): checar MF_POPUP antes
    if st == UINT.high or ((st and MF_POPUP) == 0 and (st and MF_SEPARATOR) != 0): continue
    if result.primeiro < 0: result.primeiro = i
    result.ultimo = i

proc filtroTabMenu(nCode: cint, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  if nCode == 2 and lParam != 0:   # MSGF_MENU: mensagem do laço interno do menu
    let m = cast[ptr MSG](lParam)
    if m.message == WM_KEYDOWN and m.wParam == VK_TAB:
      m.wParam = (if (GetKeyState(VK_SHIFT) and 0x8000) != 0: VK_UP else: VK_DOWN).WPARAM
    # Sem dar a volta: no último item a seta para baixo não volta ao primeiro (e vice-versa); fica parado.
    if menuSemVolta != 0 and m.message == WM_KEYDOWN and m.wParam in [VK_DOWN.WPARAM, VK_UP.WPARAM]:
      let h = menuEmUso(menuSemVolta)
      let atual = itemRealcado(h)
      if atual >= 0:
        let (primeiro, ultimo) = pontasDoMenu(h)
        if (m.wParam == VK_DOWN.WPARAM and atual == ultimo) or (m.wParam == VK_UP.WPARAM and atual == primeiro):
          return 1   # mensagem descartada
  CallNextHookEx(hookTabMenu, nCode, wParam, lParam)

proc mostrarPopup*(pai: HWND, hMenu: HMENU, ancora: HWND = 0, semVolta = false): int =
  ## Abre o menu na posição do cursor (ou logo abaixo de `ancora`), já com o 1º item selecionado, e devolve o
  ## id escolhido (0 = nada). `semVolta`: as setas param no primeiro/último item em vez de dar a volta.
  var pt: POINT
  if ancora != 0:
    var rc: RECT
    discard GetWindowRect(ancora, rc.addr)
    pt = POINT(x: rc.left, y: rc.bottom)
  else:
    discard GetCursorPos(pt.addr)
  darTeclasMenu(hMenu)          # letra de acesso em cada item que ainda não tem
  menuSemVolta = if semVolta: hMenu else: 0
  hookTabMenu = SetWindowsHookExW(WH_MSGFILTER, cast[HOOKPROC](filtroTabMenu), HINSTANCE(0), GetCurrentThreadId())
  keybd_event(VK_DOWN.BYTE, 0, 0, 0)
  keybd_event(VK_DOWN.BYTE, 0, KEYEVENTF_KEYUP, 0)
  result = TrackPopupMenu(hMenu, 0x0100 or 0x0080, pt.x, pt.y, 0, pai, nil).int
  menuSemVolta = 0
  if hookTabMenu != 0:
    discard UnhookWindowsHookEx(hookTabMenu)
    hookTabMenu = 0
  discard DestroyMenu(hMenu)

var soAcoesDeCanal* = false   ## postagem de canal aberta como conversa: só copiar, abrir link e reagir

proc escolherAcaoMsg*(pai: HWND, alvos: seq[MsgUi], grupo: bool, emoji: var string, contatoSalvo = false): AcaoMsg =
  ## Menu da tecla Aplicação. Se escolher uma reação, `emoji` volta preenchido (vazio = remover).
  emoji = ""
  var acoes = acoesDisponiveis(alvos, grupo, contatoSalvo)
  if soAcoesDeCanal:
    var so: seq[AcaoMsg]
    for a in acoes:
      if a in [amCopiar, amLerTexto, amAbrirLink, amConfirmarLinks, amReagir]: so.add a
    acoes = so
  if acoes.len == 0: return amNenhuma
  let fixada = alvos.len == 1 and estaFixada(alvos[0].id)
  let favorita = todasFavoritadas(alvos)

  let hMenu = CreatePopupMenu()
  for a in acoes:
    if a == amReagir:
      let hReacao = CreatePopupMenu()
      for i, r in reacoes():
        discard AppendMenuW(hReacao, MF_STRING, (BASE_REACAO + i).UINT_PTR, nomeReacao(r[0]) & " " & r[1])
      discard AppendMenuW(hReacao, MF_STRING, ID_SEM_REACAO.UINT_PTR, t("Remover reação", "Remove reaction", "Quitar reacción"))
      discard AppendMenuW(hMenu, MF_POPUP, cast[UINT_PTR](hReacao), t("Reagir", "React", "Reaccionar"))
    else:
      discard AppendMenuW(hMenu, MF_STRING, (BASE_ACAO + ord(a)).UINT_PTR, rotulo(a, alvos, fixada, favorita))

  falar(t("Menu de opções.", "Options menu.", "Menú de opciones."))
  let cmd = mostrarPopup(pai, hMenu)
  if cmd >= BASE_ACAO and cmd < BASE_REACAO:
    return AcaoMsg(cmd - BASE_ACAO)
  if cmd >= BASE_REACAO and cmd < BASE_REACAO + reacoes().len:
    emoji = reacoes()[cmd - BASE_REACAO][1]
    return amReagir
  if cmd == ID_SEM_REACAO: return amReagir
  amNenhuma

proc dialogoLista(pai: HWND, titulo: string, linhas: seq[string], anuncio: string,
                  escolher: bool, aceitarDigitos: bool = false): int =
  ## Janelinha com uma lista simples (uma linha por item), navegável com as setas. NÃO é menu: o leitor de
  ## tela lê direto o item, sem dizer "menu". Esc fecha (-1). Enter fecha e devolve o índice do item atual
  ## (escolher) ou -1 (só leitura). Duplo clique também escolhe.
  result = -1
  if linhas.len == 0: return
  var rp: RECT
  discard GetWindowRect(pai, rp.addr)
  let larg = 380
  let alt = min(120 + linhas.len * 22, 380)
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
  definirNomeAcessivel(lst, titulo)

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(lst)
  if anuncio.len > 0: falar(anuncio & " " & linhas[0])
  elif not leitorDeTelaAtivo(): falar(linhas[0])

  var msg: MSG
  darTeclas(dlg)
  while IsWindow(dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    traduzirTeclaAcesso(dlg, msg)
    if msg.message == WM_CHAR and aceitarDigitos and
       msg.wParam in ord('1').WPARAM .. ord('9').WPARAM:
      continue
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      if msg.wParam == VK_ESCAPE or (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4): break
      if msg.wParam == VK_RETURN:
        if escolher: result = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
        break
      if msg.wParam == VK_TAB: continue      # só há a lista
      if aceitarDigitos and escolher and (msg.lParam and (1 shl 30)) == 0:
        let k = msg.wParam.int
        let dig =
          if k >= ord('1') and k <= ord('9'): k - ord('1')
          elif k >= VK_NUMPAD1 and k <= VK_NUMPAD9: k - VK_NUMPAD1
          else: -1
        if dig >= 0 and dig < linhas.len:
          discard SendMessageW(lst, LB_SETCURSEL, dig.WPARAM, 0)
          result = dig
          break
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

proc escolherContatoDaMsg*(pai: HWND, titulo: string, linhas: seq[string]): int =
  ## Mensagem com vários contatos: qual deles? Devolve a posição, ou -1 se cancelou.
  dialogoLista(pai, titulo, linhas, titulo & ".", true)

proc escolherReacaoRapida*(pai: HWND, paraStatus: bool, escolhido: var string): bool =
  ## Menu acessível de reações (`Ctrl+Shift+R`): 6 emojis na conversa ou 8 emojis no Status.
  escolhido = ""
  var linhas: seq[string]
  if paraStatus:
    for i, it in REACOES_STATUS:
      linhas.add $(i + 1) & ". " & nomeReacao(it[0]) & " " & it[1]
  else:
    for i, it in REACOES_CHAT:
      linhas.add $(i + 1) & ". " & nomeReacao(it[0]) & " " & it[1]
  let idx = dialogoLista(pai, t("Reagir", "React", "Reaccionar"), linhas, t("Reagir.", "React.", "Reaccionar."), true, aceitarDigitos = true)
  if idx < 0: return false
  escolhido = if paraStatus: REACOES_STATUS[idx][1] else: REACOES_CHAT[idx][1]
  true

proc perguntarApagar*(pai: HWND, paraTodos: bool): OpcaoApagar =
  ## Delete: lista com "Apagar para mim" (sempre) e "Apagar para todos" (só se todas forem suas), já visível
  ## e lida como em "Dados da mensagem". Enter executa na hora, sem pergunta extra; Esc cancela.
  var linhas = @[t("Apagar para mim", "Delete for me", "Eliminar para mí")]
  if paraTodos: linhas.add t("Apagar para todos", "Delete for everyone", "Eliminar para todos")
  case dialogoLista(pai, t("Apagar mensagem", "Delete message", "Eliminar mensaje"), linhas,
                    t("Apagar mensagem.", "Delete message.", "Eliminar mensaje."), true)
  of 0: oaParaMim
  of 1: oaParaTodos
  else: oaNenhuma

proc mostrarDadosMsg*(pai: HWND, m: MsgUi, grupo: bool,
                      meusIds: HashSet[string] = initHashSet[string](),
                      mapaExtra: Table[string, string] = initTable[string, string]()) =
  ## "Dados da mensagem": uma linha por etapa e lista completa de mencionados. Só leitura: Esc ou Enter fecham.
  discard dialogoLista(pai, t("Dados da mensagem", "Message info", "Datos del mensaje"), linhasDados(m, grupo, meusIds, mapaExtra),
                       t("Dados da mensagem.", "Message info.", "Datos del mensaje."), false)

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
    return (if MessageBoxW(pai, t("Abrir o link no navegador padrão?\n\n", "Open the link in the default browser?\n\n", "¿Abrir el enlace en el navegador predeterminado?\n\n") & url,
                           t("Abrir link", "Open link", "Abrir enlace"),
                           MB_YESNO or MB_ICONQUESTION) == IDYES: rlAbrir else: rlCancelar)

  let nav = if destino.nome.len > 0: " (" & destino.nome & ")" else: ""
  let info = t("Abrir no navegador padrão", "Open in the default browser", "Abrir en el navegador predeterminado") & nav & ":"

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

  let dlg = CreateWindowExW(estiloEx, cast[LPCWSTR](dlgLinkNomeClasse[0].addr), t("Abrir link", "Open link", "Abrir enlace"), estilo,
                            x.int32, y.int32, larg.int32, alt.int32, pai, 0, GetModuleHandleW(nil), nil)
  if dlg == 0: return

  let fonte = cast[WPARAM](GetStockObject(DEFAULT_GUI_FONT))
  let lblInfo = CreateWindowExW(0, "STATIC", info, WS_CHILD or WS_VISIBLE, 12, 12, 404, 18, dlg, 0, 0, nil)
  let edEnd = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", url,
                              WS_CHILD or WS_VISIBLE or WS_TABSTOP or WS_VSCROLL or ES_MULTILINE or
                              ES_READONLY or ES_AUTOVSCROLL, 12, 34, 404, 56, dlg, 0, 0, nil)
  let caixa = CreateWindowExW(0, "BUTTON", t("Não perguntar mais", "Don't ask again", "No volver a preguntar"),
                              WS_CHILD or WS_VISIBLE or WS_TABSTOP or BS_AUTOCHECKBOX,
                              12, 98, 404, 20, dlg, cast[HMENU](ID_DLGLINK_NAOPERGUNTAR), 0, nil)
  let btnAbrir = CreateWindowExW(0, "BUTTON", t("Abrir", "Open", "Abrir"), WS_CHILD or WS_VISIBLE or WS_TABSTOP or BS_DEFPUSHBUTTON,
                                 240, 124, 84, 28, dlg, cast[HMENU](ID_DLGLINK_ABRIR), 0, nil)
  let btnCancelar = CreateWindowExW(0, "BUTTON", t("Cancelar", "Cancel", "Cancelar"), WS_CHILD or WS_VISIBLE or WS_TABSTOP or BS_PUSHBUTTON,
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
  falar(t("Abrir link", "Open link", "Abrir enlace") & nav & ".")

  let ordem = [edEnd, caixa, btnAbrir, btnCancelar]   # ordem do Tab
  darTeclas(dlg)
  var msg: MSG
  while not dlgLinkFim and IsWindow(dlg) != 0:
    let r = GetMessageW(msg.addr, 0, 0, 0)
    if r <= 0:
      if r == 0: PostQuitMessage(msg.wParam.int32)   # devolve o pedido de saída ao laço principal
      break
    traduzirTeclaAcesso(dlg, msg)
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
  dialogoLista(pai, t("Links da mensagem", "Links in the message", "Enlaces del mensaje"), urls,
               t("Esta mensagem tem ", "This message has ", "Este mensaje tiene ") & $urls.len &
               t(" links. Escolha qual abrir.", " links. Choose which one to open.", " enlaces. Elige cuál abrir."), true)

var abrirLinkDoWhatsApp*: proc (url: string): bool {.nimcall.}
  ## Ligado pela chatview: convite de grupo, link de chamada e canal abrem dentro do programa (como no WhatsApp).
  ## Devolve false quando não é link do WhatsApp (ou a DLL não sabe abri-lo): segue para o navegador.

proc abrirLinkComAviso*(pai: HWND, entrada: string, forcarPergunta: bool = false): bool =
  ## Fluxo único de abertura de link (mensagens agora, Status depois): valida, avisa (a menos que o usuário já
  ## tenha escolhido "não perguntar mais") e entrega ao navegador padrão do Windows. `forcarPergunta` mostra o
  ## aviso mesmo com a preferência desligada. Devolve true se o link foi aberto.
  ## Link do WhatsApp abre a tela do próprio programa; Shift+Enter (`forcarPergunta`) ainda leva ao navegador.
  if not forcarPergunta and abrirLinkDoWhatsApp != nil and abrirLinkDoWhatsApp(entrada): return true
  var url: string
  if not normalizarUrl(entrada, url):
    falar(t("Este link não pode ser aberto: endereço inválido ou de tipo não permitido.",
            "This link cannot be opened: invalid address or a type that is not allowed.",
            "Este enlace no se puede abrir: dirección no válida o de un tipo no permitido."))
    return false
  var prefixo = ""
  if forcarPergunta or deveConfirmarAbertura():
    case perguntarAbrirLink(pai, url, destinoPadrao(url))
    of rlCancelar:
      falar(t("Cancelado.", "Cancelled.", "Cancelado."))
      return false
    of rlAbrirSempre:
      prefixo = if definirConfirmarAbertura(false):
                  t("Não vou mais perguntar. ", "I won't ask again. ", "No volveré a preguntar. ")
                else: t("Não consegui salvar a preferência; vale só até fechar o programa. ",
                        "I could not save the preference; it lasts only until you close the app. ",
                        "No pude guardar la preferencia; vale solo hasta que cierres el programa. ")
    of rlAbrir: discard
  falar(prefixo & t("Abrindo o link no navegador padrão.", "Opening the link in the default browser.", "Abriendo el enlace en el navegador predeterminado."))   # antes de abrir: o navegador toma o foco em seguida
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
    falar(t("Esta mensagem não tem link.", "This message has no link.", "Este mensaje no tiene enlace."))
    return false
  var escolhido = 0
  if links.len > 1:
    var urls: seq[string]
    for l in links: urls.add l.url
    escolhido = escolherLink(pai, urls)
    if escolhido < 0 or escolhido >= links.len: return false
  abrirLinkComAviso(pai, links[escolhido].url, forcarPergunta)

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
  definirNomeAcessivel(edt, titulo)
  let btnCopiar = criarControleDlg(dlg, "BUTTON", t("Copiar tudo", "Copy all", "Copiar todo"), WS_TABSTOP or BS_PUSHBUTTON,
    12, ch - 46, 160, 34, 9972, font)
  let btnFechar = criarControleDlg(dlg, "BUTTON", t("Fechar", "Close", "Cerrar"), WS_TABSTOP or BS_PUSHBUTTON,
    cw - 122, ch - 46, 110, 34, 9973, font)
  let ordem = [edt, btnCopiar, btnFechar]
  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(edt)
  discard SendMessageW(edt, EM_SETSEL, 0, 0)
  falar(titulo & t(". Somente leitura. Setas leem, Shift seleciona, Control A seleciona tudo, Control C copia. Esc fecha.",
        ". Read only. Arrows read, Shift selects, Control A selects all, Control C copies. Esc closes.",
        ". Solo lectura. Las flechas leen, Shift selecciona, Control A selecciona todo, Control C copia. Esc cierra."), false)

  proc copiarTudo() =
    if paraAreaDeTransferencia(dlg, texto): falar(t("Texto copiado.", "Text copied.", "Texto copiado.")) else: falar(t("Não foi possível copiar.", "Could not copy.", "No se pudo copiar."))

  var msg: MSG
  darTeclas(dlg)
  while IsWindow(dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    traduzirTeclaAcesso(dlg, msg)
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
        if not leitorDeTelaAtivo(): falar(if ordem[n] == edt: t("Texto da mensagem", "Message text", "Texto del mensaje") else: getWinText(ordem[n]))
        continue
      if foco == edt and ctrl and msg.wParam == ord('A').WPARAM:
        discard SendMessageW(edt, EM_SETSEL, 0, -1)
        falar(t("Tudo selecionado.", "All selected.", "Todo seleccionado."))
        continue
      if foco == edt and ctrl and msg.wParam == ord('C').WPARAM:
        var ini, fim: DWORD
        discard SendMessageW(edt, EM_GETSEL, cast[WPARAM](ini.addr), cast[LPARAM](fim.addr))
        if fim > ini:
          discard SendMessageW(edt, WM_COPY, 0, 0)
          falar(t("Copiado.", "Copied.", "Copiado."))
        else:
          falar(t("Nada selecionado. Use Shift com as setas, ou Control A para tudo.", "Nothing selected. Use Shift with the arrows, or Control A for all.", "Nada seleccionado. Usa Shift con las flechas, o Control A para todo."))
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
