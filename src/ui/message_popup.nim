## Menu da tecla Aplicação (menu de contexto) e pergunta do Delete, no estilo do
## WhatsApp. Aqui ficam: (1) a REGRA de quais opções existem para cada mensagem e (2) o popup
## que mostra e devolve a escolha. Quem executa a ação é o chatview/message_tools.
import winim/lean
import std/[strutils, tables, sets]
from media_rules import usaLibMpv
import accessibility, winutil, message_tools, link_rules, transcription, i18n, shortcut_names, shortcut_rules, message_kinds, message_status, contact_details, menu_checks
export menu_checks.MenuCheck

type
  AcaoMsg* = enum
    amNenhuma
    amAbrirEnquete, amOpenMuse, amConversarContato, amAdicionarContato, amDados, amResponder, amIrRespondida, amResponderPrivado, amAbrirConversa, amAbrirLink, amConfirmarLinks, amCopiar,
    amReagir, amEncaminhar, amFixar, amFavoritar, amEditar, amVisualizar, amOpenDocument, amTranscrever, amSalvar, amApagar, amTentarNovamente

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
  REACOES_CHAT* = ["👍", "❤️", "😂", "😮", "😢", "🙏"]
  REACOES_STATUS* = ["😍", "😂", "😮", "😢", "🙏", "👏", "🎉", "💯"]

proc nomeReacao(emoji: string): string =
  case emoji
  of "👍": t("Polegar para cima", "Thumbs up", "Pulgar hacia arriba")
  of "❤️": t("Coração vermelho", "Red heart", "Corazón rojo")
  of "😂": t("Rosto chorando de rir", "Face with tears of joy", "Cara llorando de risa")
  of "😮": t("Rosto surpreso / boca aberta", "Surprised face", "Cara sorprendida")
  of "😢": t("Rosto chorando", "Crying face", "Cara llorando")
  of "🙏": t("Mãos juntas / obrigado", "Folded hands", "Manos juntas")
  of "😍": t("Rosto sorridente com olhos de coração", "Smiling face with heart-eyes", "Cara sonriente con ojos de corazón")
  of "👏": t("Mãos aplaudindo", "Clapping hands", "Manos aplaudiendo")
  of "🎉": t("Cone de festa / comemoração", "Party popper", "Cono de fiesta")
  of "💯": t("Cem pontos", "Hundred points", "Cien puntos")
  else: emoji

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
  if unica and not ehApagada(m) and (m.id.len > 0 or m.chave.len > 0): result.add amDados  # 1 (texto e dados)
  if unica and not ehApagada(m): result.add amResponder                                    # 2
  if unica and not ehApagada(m) and m.citTipo.len > 0 and not m.citTipo.startsWith("status"):
    result.add amIrRespondida                                                              # 2b (só em respostas)
  if grupo and deTerceiro and autor.len > 0: result.add amResponderPrivado                 # 3
  if grupo and deTerceiro and autor.len > 0: result.add amAbrirConversa                    # 4
  if unica and m.chave.len == 0 and not ehApagada(m) and temLink(m.texto):                 # 5 (só com link)
    result.add amAbrirLink
    if not deveConfirmarAbertura(): result.add amConfirmarLinks                            # 6 (só se silenciou o aviso)
  if algumCopiavel: result.add amCopiar                                                    # 7
  if unica and not ehApagada(m): result.add amReagir                                       # 8
  if not algumaApagada: result.add amEncaminhar                                            # 9
  if unica and not ehApagada(m): result.add amFixar                                        # 10
  if not algumaApagada: result.add amFavoritar                                             # 11
  if unica and podeEditar(m): result.add amEditar                                          # 12
  if unica and not ehApagada(m) and isVisualKind(kindOf(m)):
    result.add amVisualizar                                                               # 13
  if unica and m.chave.len == 0 and m.id.len > 0 and not ehApagada(m) and kindOf(m) == "document":
    result.add amOpenDocument
  if unica and m.chave.len == 0 and m.id.len > 0 and not ehApagada(m) and
     canHaveTranscript(m) and m.transcricao.strip().len == 0 and
     not m.transcrevendo and not transcricaoEmAndamento(m.id) and transcricaoDisponivel():
    result.add amTranscrever
  if unica and ehMidia(m) and not ehApagada(m): result.add amSalvar                        # 14
  result.add amApagar                                                                      # 16

const CHANNEL_ACTIONS = {amCopiar, amDados, amAbrirLink, amConfirmarLinks, amReagir}   ## a post of a channel

const BUTTON_ACTIONS* = [amTentarNovamente, amAbrirEnquete, amOpenMuse, amConversarContato, amAdicionarContato, amAbrirLink,
                         amVisualizar, amOpenDocument]
  ## What has a button of its own after the messages, in the order of Tab. The rest is in the menu, with its shortcut
  ## (Save with Ctrl+S, Transcribe with Ctrl+T).

proc enterDoesSomethingElse(m: MsgUi): bool =
  ## Enter plays or shows the media, so it does not open the link of the caption.
  isPicture(m) or kindOf(m) == "audio"

proc hasButton(a: AcaoMsg, m: MsgUi): bool =
  ## What Enter or a shortcut already does on the message gets no button: Tab stays short.
  case a
  of amAbrirLink: enterDoesSomethingElse(m)
  of amVisualizar: usaLibMpv(mediaClass(m))       # Enter plays the video; on a photo, Enter already shows it
  else: true

proc messageButtons*(m: MsgUi, group, channel: bool, contactSaved = false, openMuse = false): seq[AcaoMsg] =
  ## The buttons of the focused message: what can be opened or saved in it, with the rules of the menu. `openMuse` is
  ## only a button, as in WhatsApp: the menu does not have it.
  var available = acoesDisponiveis(@[m], group, contactSaved)
  if openMuse and not ehApagada(m): available.add amOpenMuse
  for a in BUTTON_ACTIONS:
    if a in available and (not channel or a in CHANNEL_ACTIONS) and hasButton(a, m): result.add a

proc rotulo(a: AcaoMsg, alvos: seq[MsgUi], fixada, favorita: bool): string =
  case a
  of amAbrirEnquete: t("Abrir enquete", "Open poll", "Abrir encuesta")
  of amOpenMuse: t("Começar", "Get started", "Comenzar")
  of amConversarContato: t("Conversar", "Message", "Enviar mensaje")
  of amAdicionarContato: t("Adicionar", "Add", "Añadir")
  of amDados: t("Texto e dados da mensagem", "Message text and info", "Texto y datos del mensaje") & menuKeys(saMessageInfo)
  of amResponder: t("Responder", "Reply", "Responder") & menuKeys(saReply)
  of amIrRespondida: t("Ir para a mensagem respondida", "Go to the replied message", "Ir al mensaje respondido") & menuKeys(saGoToReplied)
  of amResponderPrivado: t("Responder em particular", "Reply privately", "Responder en privado")
  of amAbrirConversa:
    let n = alvos[0].remetente
    t("Abrir conversa com ", "Open chat with ", "Abrir chat con ") & escaparTecla(if n.len > 0: n else: autorDaMsg(alvos[0]).split('@')[0])
  of amAbrirLink:
    let n = contarLinks(alvos[0].texto)
    if n > 1: t("Abrir link (", "Open link (", "Abrir enlace (") & $n & t(" links)", " links)", " enlaces)")
    else: t("Abrir link", "Open link", "Abrir enlace")
  of amConfirmarLinks: t("Voltar a perguntar antes de abrir links", "Ask again before opening links", "Volver a preguntar antes de abrir enlaces")
  of amCopiar: t("Copiar", "Copy", "Copiar") & menuKeys(saCopyMessage)
  of amReagir: t("Reagir", "React", "Reaccionar")
  of amEncaminhar: t("Encaminhar", "Forward", "Reenviar") & menuKeys(saForward)
  of amFixar: (if fixada: t("Desafixar", "Unpin", "Dejar de fijar") else: t("Fixar", "Pin", "Fijar"))
  of amFavoritar: (if favorita: t("Desfavoritar", "Unfavorite", "Quitar de favoritos") else: t("Favoritar", "Favorite", "Marcar como favorito"))
  of amEditar: t("Editar", "Edit", "Editar") & menuKeys(saEditMessage)
  of amVisualizar: t("Visualizar mídia", "View media", "Ver archivo")
  of amOpenDocument: t("Abrir documento", "Open document", "Abrir documento")
  of amTranscrever: t("Transcrever mídia", "Transcribe media", "Transcribir archivo") & menuKeys(saTranscribe)
  of amSalvar: t("Salvar como", "Save as", "Guardar como") & menuKeys(saSaveMedia)
  of amApagar: t("Apagar", "Delete", "Eliminar") & menuKeys(saDeleteMessage)
  of amTentarNovamente: t("Tentar novamente", "Retry", "Reintentar")
  of amNenhuma: ""

proc buttonLabel*(a: AcaoMsg, m: MsgUi): string =
  ## The name in the menu, without the shortcut: it belongs to the list, not to the button.
  result = rotulo(a, @[m], fixada = false, favorita = false)
  let tab = result.find('\t')
  if tab >= 0: result.setLen(tab)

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
    if menuSemVolta != 0 and consumedByCheck(m[], itemRealcado(menuSemVolta)): return 1
    # Sem dar a volta: no último item a seta para baixo não volta ao primeiro (e vice-versa); fica parado.
    if menuSemVolta != 0 and m.message == WM_KEYDOWN and m.wParam in [VK_DOWN.WPARAM, VK_UP.WPARAM]:
      let h = menuEmUso(menuSemVolta)
      let atual = itemRealcado(h)
      if atual >= 0:
        let (primeiro, ultimo) = pontasDoMenu(h)
        if (m.wParam == VK_DOWN.WPARAM and atual == ultimo) or (m.wParam == VK_UP.WPARAM and atual == primeiro):
          return 1   # mensagem descartada
  CallNextHookEx(hookTabMenu, nCode, wParam, lParam)

proc mostrarPopup*(pai: HWND, hMenu: HMENU, ancora: HWND = 0, semVolta = false,
                   checks: openArray[MenuCheck] = []): int =
  ## Abre o menu na posição do cursor (ou logo abaixo de `ancora`), já com o 1º item selecionado, e devolve o
  ## id escolhido (0 = nada). `semVolta`: as setas param no primeiro/último item em vez de dar a volta.
  ## `checks` (needs `semVolta`): items that are checked and unchecked without closing the menu.
  var pt: POINT
  if ancora != 0:
    var rc: RECT
    discard GetWindowRect(ancora, rc.addr)
    pt = POINT(x: rc.left, y: rc.bottom)
  else:
    discard GetCursorPos(pt.addr)
  darTeclasMenu(hMenu)          # letra de acesso em cada item que ainda não tem
  menuSemVolta = if semVolta: hMenu else: 0
  if checks.len > 0: useChecks(hMenu, checks)
  hookTabMenu = SetWindowsHookExW(WH_MSGFILTER, cast[HOOKPROC](filtroTabMenu), HINSTANCE(0), GetCurrentThreadId())
  keybd_event(VK_DOWN.BYTE, 0, 0, 0)
  keybd_event(VK_DOWN.BYTE, 0, KEYEVENTF_KEYUP, 0)
  result = TrackPopupMenu(hMenu, 0x0100 or 0x0080, pt.x, pt.y, 0, pai, nil).int
  menuSemVolta = 0
  forgetChecks()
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
      if a in CHANNEL_ACTIONS: so.add a
    acoes = so
  if acoes.len == 0: return amNenhuma
  let fixada = alvos.len == 1 and estaFixada(alvos[0].id)
  let favorita = todasFavoritadas(alvos)

  let hMenu = CreatePopupMenu()
  for a in acoes:
    if a == amReagir:
      let hReacao = CreatePopupMenu()
      for i, r in reacoes():
        discard AppendMenuW(hReacao, MF_STRING, (BASE_REACAO + i).UINT_PTR, r.nome & " " & r.emoji)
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

proc dialogoLista(pai: HWND, titulo, rotulo: string, linhas: seq[string], rotuloOk: string,
                  aceitarDigitos: bool = false): int =
  ## Janelinha de escolha: o rótulo diz o que escolher, a lista traz uma linha por opção e embaixo ficam o botão
  ## que confirma (`rotuloOk`) e Cancelar. NÃO é menu: o leitor de tela lê direto o item, sem dizer "menu".
  ## Devolve o índice escolhido (Enter, botão, duplo clique ou, com `aceitarDigitos`, o número do item) ou -1
  ## (Esc, Cancelar).
  result = -1
  if linhas.len == 0: return
  let altLista = min(linhas.len * 22 + 8, 260)
  let dlg = criarDialogoModal(pai, titulo, 480, altLista + 132)
  if dlg == 0: return
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let font = fontePadraoDialogo()
  let larg = rc.right.int - 24
  let meia = (larg - 12) div 2
  # O rótulo vem logo antes da lista: é o nome que o leitor de tela dá a ela.
  discard criarControleDlg(dlg, "STATIC", rotulo, 0, 12, 10, larg, 18, 0, font)
  let lst = criarControleDlg(dlg, "LISTBOX", rotulo, WS_TABSTOP or WS_VSCROLL or LBS_NOINTEGRALHEIGHT or LBS_NOTIFY,
                             12, 32, larg, altLista, 0, font, WS_EX_CLIENTEDGE)
  for l in linhas: listaAdicionar(lst, l)
  discard SendMessageW(lst, LB_SETCURSEL, 0, 0)
  let btnOk = criarControleDlg(dlg, "BUTTON", rotuloOk, WS_TABSTOP or BS_DEFPUSHBUTTON, 12, altLista + 44, meia, 34, 0, font)
  let btnCancelar = criarControleDlg(dlg, "BUTTON", t("Cancelar", "Cancel", "Cancelar"), WS_TABSTOP or BS_PUSHBUTTON,
                                     24 + meia, altLista + 44, meia, 34, 0, font)
  discard SetFocus(lst)            # o leitor de tela diz sozinho o título, o rótulo e o item: falar aqui repetiria

  var escolhida = -1
  proc escolher(): ResultadoTecla =
    escolhida = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
    rtFechar
  rodarModal(pai, dlg, @[lst, btnOk, btnCancelar], proc (m: MSG, foco: HWND): ResultadoTecla =
    if m.message == WM_CHAR and (m.wParam in [VK_RETURN.WPARAM, VK_SPACE.WPARAM] or
       (aceitarDigitos and m.wParam in ord('1').WPARAM .. ord('9').WPARAM)): return rtConsumida
    if m.message == WM_LBUTTONDBLCLK and m.hwnd == lst: return escolher()
    if m.message == WM_LBUTTONUP and m.hwnd == btnOk: return escolher()
    if m.message == WM_LBUTTONUP and m.hwnd == btnCancelar: return rtFechar
    if m.message != WM_KEYDOWN: return rtSeguir
    let k = m.wParam.int
    if k == VK_RETURN or (k == VK_SPACE and foco != lst):
      if not teclaNova(m): return rtConsumida        # o Enter que abriu a janela, mantido apertado, não escolhe
      return (if foco == btnCancelar: rtFechar else: escolher())
    if aceitarDigitos and teclaNova(m):
      let dig = if k in ord('1') .. ord('9'): k - ord('1')
                elif k in VK_NUMPAD1 .. VK_NUMPAD9: k - VK_NUMPAD1
                else: -1
      if dig in 0 .. linhas.high:
        escolhida = dig
        return rtFechar
    rtSeguir,
    proc (m: MSG) = falarItemSemLeitor(m, lst))
  result = escolhida

proc escolherContatoDaMsg*(pai: HWND, titulo: string, linhas: seq[string]): int =
  ## Mensagem com vários contatos: qual deles? Devolve a posição, ou -1 se cancelou.
  dialogoLista(pai, titulo, t("Escolha o contato", "Choose the contact", "Elige el contacto"), linhas,
               t("Escolher", "Choose", "Elegir"))

proc escolherReacaoRapida*(pai: HWND, paraStatus: bool, escolhido: var string): bool =
  ## Menu acessível de reações (`Ctrl+Shift+R`): 6 emojis na conversa ou 8 emojis no Status.
  escolhido = ""
  var linhas: seq[string]
  if paraStatus:
    for i, it in REACOES_STATUS:
      linhas.add $(i + 1) & ". " & nomeReacao(it) & " " & it
  else:
    for i, it in REACOES_CHAT:
      linhas.add $(i + 1) & ". " & nomeReacao(it) & " " & it
  let idx = dialogoLista(pai, t("Reagir", "React", "Reaccionar"),
                         t("Escolha a reação ou digite o número dela", "Choose a reaction or type its number", "Elige la reacción o escribe su número"),
                         linhas, t("Reagir", "React", "Reaccionar"), aceitarDigitos = true)
  if idx < 0: return false
  escolhido = if paraStatus: REACOES_STATUS[idx] else: REACOES_CHAT[idx]
  true

proc mostrarTextoMensagem*(pai: HWND, titulo, texto: string, enterFecha = false, dados = "")

proc perguntarApagar*(pai: HWND, paraTodos: bool): OpcaoApagar =
  ## Delete: lista com "Apagar para mim" (sempre) e "Apagar para todos" (só se todas forem suas), já visível
  ## e lida como em "Dados da mensagem". Enter executa na hora, sem pergunta extra; Esc cancela.
  var linhas = @[t("Apagar para mim", "Delete for me", "Eliminar para mí")]
  if paraTodos: linhas.add t("Apagar para todos", "Delete for everyone", "Eliminar para todos")
  case dialogoLista(pai, t("Apagar mensagem", "Delete message", "Eliminar mensaje"),
                    t("Escolha para quem apagar", "Choose who to delete it for", "Elige para quién eliminarlo"), linhas,
                    t("Apagar", "Delete", "Eliminar"))
  of 0: oaParaMim
  of 1: oaParaTodos
  else: oaNenhuma

proc mostrarMensagem*(pai: HWND, titulo: string, m: MsgUi, grupo: bool,
                      meusIds: HashSet[string] = initHashSet[string](),
                      mapaExtra: Table[string, string] = initTable[string, string](), reactions: seq[string] = @[]) =
  ## The text of the message, to read line by line and copy a part, and below it its info: time, delivery,
  ## mentions and reactions. Without text, only the info.
  mostrarTextoMensagem(pai, titulo, textoCopiavel(m), dados = (linhasDados(m, grupo, meusIds, mapaExtra) & reactions).join("\n"))

# ---------------------------------------------------------------------------------------------
# Links: aviso antes de abrir (botões) e escolha quando a mensagem tem mais de um
# As REGRAS (o que é link, qual navegador, preferência) ficam em link_rules.nim; aqui só a tela.
# ---------------------------------------------------------------------------------------------

proc perguntarAbrirLink*(pai: HWND, url: string, destino: DestinoLink): RespostaLink =
  ## Aviso antes de abrir: a pergunta com o nome do navegador padrão, o endereço num campo só de leitura (para
  ## conferir ou copiar), a caixa "Não perguntar mais" e [Abrir] / [Cancelar].
  ## Foco inicial em "Abrir" (Enter confirma, em qualquer item menos Cancelar); Tab e Shift+Tab andam pelos itens;
  ## Esc cancela. Abrir com a caixa marcada devolve rlAbrirSempre.
  let titulo = t("Abrir link", "Open link", "Abrir enlace")
  let nav = if destino.nome.len > 0: " (" & destino.nome & ")" else: ""
  let pergunta = t("Abrir este link no navegador padrão", "Open this link in the default browser",
                   "¿Abrir este enlace en el navegador predeterminado") & nav & "?"
  let dlg = criarDialogoModal(pai, titulo, 480, 262)
  if dlg == 0:   # sem a janela própria, a pergunta simples do Windows ainda protege o usuário
    return (if MessageBoxW(pai, pergunta & "\n\n" & url, titulo, MB_YESNO or MB_ICONQUESTION) == IDYES: rlAbrir else: rlCancelar)
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let font = fontePadraoDialogo()
  let larg = rc.right.int - 24
  let meia = (larg - 12) div 2
  discard criarControleDlg(dlg, "STATIC", pergunta, SS_NOPREFIX, 12, 12, larg, 18, 0, font)
  let campo = criarCampoLeitura(dlg, t("Endereço do link", "Link address", "Dirección del enlace"), url, 12, 38, larg, 60, font,
                                variasLinhas = true).campo
  let caixa = mkCheck(dlg, t("Não perguntar mais", "Don't ask again", "No volver a preguntar"), 12, 128, larg, 24, 0, false, font)
  definirDica(caixa, t("Os próximos links abrem direto. Para voltar a perguntar, use o menu de opções de uma mensagem com link.",
                       "Next links open right away. To be asked again, use the options menu of a message with a link.",
                       "Los próximos enlaces se abren directamente. Para que vuelva a preguntar, usa el menú de opciones de un mensaje con enlace."))
  let abrir = criarControleDlg(dlg, "BUTTON", t("Abrir", "Open", "Abrir"), WS_TABSTOP or BS_DEFPUSHBUTTON, 12, 166, meia, 34, 0, font)
  let cancelar = criarControleDlg(dlg, "BUTTON", t("Cancelar", "Cancel", "Cancelar"), WS_TABSTOP or BS_PUSHBUTTON,
                                  24 + meia, 166, meia, 34, 0, font)
  discard SetFocus(abrir)          # o leitor de tela diz sozinho o título, a pergunta e o botão

  var resposta = rlCancelar
  proc confirmar(): ResultadoTecla =
    resposta = if isChecked(caixa): rlAbrirSempre else: rlAbrir
    rtFechar
  rodarModal(pai, dlg, @[campo, caixa, abrir, cancelar], proc (m: MSG, foco: HWND): ResultadoTecla =
    if m.message == WM_CHAR and m.wParam == VK_RETURN.WPARAM: return rtConsumida
    if m.message == WM_LBUTTONUP and m.hwnd == abrir: return confirmar()
    if m.message == WM_LBUTTONUP and m.hwnd == cancelar: return rtFechar
    if m.message == WM_KEYDOWN and (m.wParam == VK_RETURN or (m.wParam == VK_SPACE and foco in [abrir, cancelar])):
      # o Enter que abriu esta janela, se mantido apertado, repete: não pode confirmar sozinho
      if not teclaNova(m): return rtConsumida
      return (if foco == cancelar: rtFechar else: confirmar())
    rtSeguir)
  resposta

proc escolherLink*(pai: HWND, urls: seq[string]): int =
  ## Mensagem com mais de um link: lista simples (como "Apagar mensagem"); Enter escolhe, Esc cancela (-1).
  dialogoLista(pai, t("Links da mensagem", "Links in the message", "Enlaces del mensaje"),
               t("Esta mensagem tem ", "This message has ", "Este mensaje tiene ") & $urls.len &
               t(" links. Escolha qual abrir", " links. Choose which one to open", " enlaces. Elige cuál abrir"), urls,
               t("Abrir", "Open", "Abrir"))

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

proc mostrarTextoMensagem*(pai: HWND, titulo, texto: string, enterFecha = false, dados = "") =
  ## Texto longo (mensagem, quem votou) num campo só de leitura: setas e Ctrl+setas leem, Shift seleciona, Ctrl+A seleciona
  ## tudo, Ctrl+C copia o que estiver selecionado. Botões Copiar tudo e Fechar. Esc fecha
  ## (`enterFecha`: Enter no campo também). `dados` vem num segundo campo, "Dados da mensagem", depois do texto; sem
  ## texto, só ele aparece e recebe o foco. Copiar tudo copia o texto.
  if texto.len == 0 and dados.len == 0: return
  proc crlf(s: string): string = s.replace("\r\n", "\n").replace("\r", "\n").replace("\n", "\r\n")
  let font = fontePadraoDialogo()
  let dlg = criarDialogoModal(pai, titulo, 620, 440)
  if dlg == 0: return
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  const
    ESTILO = WS_TABSTOP or WS_VSCROLL or WS_HSCROLL or
             (ES_MULTILINE or ES_READONLY or ES_AUTOVSCROLL or ES_AUTOHSCROLL or ES_NOHIDESEL).DWORD
    ALTURA_DADOS = 110
  let nomeDados = t("Dados da mensagem", "Message info", "Datos del mensaje")
  var edt, edtDados: HWND
  let alturaTexto = if dados.len > 0: ch - 70 - ALTURA_DADOS - 30 else: ch - 70
  if texto.len > 0:
    edt = criarControleDlg(dlg, "EDIT", crlf(texto), ESTILO, 12, 12, cw - 24, alturaTexto, 9971, font, WS_EX_CLIENTEDGE)
    definirNomeAcessivel(edt, titulo)
  if dados.len > 0:
    let topo = if texto.len > 0: 12 + alturaTexto + 8 else: 12
    discard criarControleDlg(dlg, "STATIC", nomeDados, SS_NOPREFIX, 12, topo, cw - 24, 18, 0, font)
    edtDados = criarControleDlg(dlg, "EDIT", crlf(dados), ESTILO, 12, topo + 20,
                                cw - 24, (if texto.len > 0: ALTURA_DADOS else: ch - 70 - 20), 9974, font, WS_EX_CLIENTEDGE)
    definirNomeAcessivel(edtDados, nomeDados)
  let campos = if edt == 0: @[edtDados] elif edtDados == 0: @[edt] else: @[edt, edtDados]
  let btnCopiar = criarControleDlg(dlg, "BUTTON", t("Copiar tudo", "Copy all", "Copiar todo"), WS_TABSTOP or BS_PUSHBUTTON,
    12, ch - 46, 160, 34, 9972, font)
  let btnFechar = criarControleDlg(dlg, "BUTTON", t("Fechar", "Close", "Cerrar"), WS_TABSTOP or BS_PUSHBUTTON,
    cw - 122, ch - 46, 110, 34, 9973, font)
  if texto.len == 0:              # nothing to copy: only the info, which Ctrl+A and Ctrl+C copy
    discard EnableWindow(btnCopiar, FALSE)
    discard ShowWindow(btnCopiar, SW_HIDE)
  let ordem = campos & (if texto.len > 0: @[btnCopiar] else: @[]) & @[btnFechar]
  proc nomeDoCampo(h: HWND): string = (if h == edtDados: nomeDados else: titulo)
  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(campos[0])
  discard SendMessageW(campos[0], EM_SETSEL, 0, 0)
  falar(nomeDoCampo(campos[0]) & t(". Somente leitura. Setas leem, Shift seleciona, Control A seleciona tudo, Control C copia. Esc fecha.",
        ". Read only. Arrows read, Shift selects, Control A selects all, Control C copies. Esc closes.",
        ". Solo lectura. Las flechas leen, Shift selecciona, Control A selecciona todo, Control C copia. Esc cierra."), false)

  proc copiarTudo() =
    if paraAreaDeTransferencia(dlg, texto): falar(t("Texto copiado.", "Text copied.", "Texto copiado.")) else: falar(t("Não foi possível copiar.", "Could not copy.", "No se pudo copiar."))

  var msg: MSG
  darTeclas(dlg)
  while IsWindow(dlg) != 0 and nextModalMessage(msg):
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
        if ordem[n] in campos: discard SendMessageW(ordem[n], EM_SETSEL, 0, 0)
        if not leitorDeTelaAtivo(): falar(if ordem[n] in campos: nomeDoCampo(ordem[n]) else: getWinText(ordem[n]))
        continue
      if foco in campos and ctrl and msg.wParam == ord('A').WPARAM:
        discard SendMessageW(foco, EM_SETSEL, 0, -1)
        falar(t("Tudo selecionado.", "All selected.", "Todo seleccionado."))
        continue
      if foco in campos and ctrl and msg.wParam == ord('C').WPARAM:
        var ini, fim: DWORD
        discard SendMessageW(foco, EM_GETSEL, cast[WPARAM](ini.addr), cast[LPARAM](fim.addr))
        if fim > ini:
          discard SendMessageW(foco, WM_COPY, 0, 0)
          falar(t("Copiado.", "Copied.", "Copiado."))
        else:
          falar(t("Nada selecionado. Use Shift com as setas, ou Control A para tudo.", "Nothing selected. Use Shift with the arrows, or Control A for all.", "Nada seleccionado. Usa Shift con las flechas, o Control A para todo."))
        continue
      if enterFecha and foco in campos and msg.wParam == VK_RETURN and not repeticao: break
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
