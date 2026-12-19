## Janelas de dados do cabeçalho da conversa: "Dados do contato" e a base comum das janelas modais
## (laço com Tab sem dar a volta e Esc) e das listas acionáveis (uma lista ou várias partes, como em
## "Dados do grupo"), reaproveitadas pelas outras telas.
##
## "Dados do contato" abre com Enter ou clique no nome do contato no cabeçalho da conversa (ou Ctrl+I): nome,
## número e recado num campo só de leitura, um por linha, e as ações em botões (foto, temporárias, grupos em comum, Fechar).
## Tab passa adiante; no campo, as setas leem o texto; nos botões, andam entre eles; Esc fecha.
## Aqui fica só a tela; QUAIS linhas existem e o que cada uma faz ficam em convregras.nim e em quem chama.
import winim/lean
from std/sequtils import maxIndex
import acessibilidade, winutil, convregras, i18n

type
  LinhaDadosContato* = object
    item*: ItemDadosContato
    texto*: string

  ## Chamada ao acionar uma linha. `dlg` é a própria janela (pai de perguntas que a ação abrir).
  ## Devolve fechar = true para fechar a tela; `novoTexto` não vazio troca o texto da linha.
  AoAcionarLinha* = proc (dlg: HWND, indice: int): tuple[fechar: bool, novoTexto: string]
  AoAcionarDados* = proc (dlg: HWND, item: ItemDadosContato): tuple[fechar: bool, novoTexto: string]

  ResultadoTecla* = enum
    rtSeguir      ## a mensagem segue o caminho normal (Translate/Dispatch)
    rtConsumida   ## já tratada
    rtFechar      ## fecha o diálogo

# ---------------------------------------------------------------------------------------------
# Base comum das janelas modais
# ---------------------------------------------------------------------------------------------

proc teclaNova*(m: MSG): bool = (m.lParam and (1 shl 30)) == 0   ## não é repetição de tecla mantida

proc rodarModal*(pai, dlg: HWND, ordem: seq[HWND], tratar: proc (m: MSG, foco: HWND): ResultadoTecla,
                 aposDespachar: proc (m: MSG) = nil) =
  ## Laço modal: `tratar` vê cada mensagem antes do Windows; `aposDespachar`, depois (ex.: ler o item novo da
  ## lista). Tab / Shift+Tab andam por `ordem` sem dar a volta; Esc, Alt+F4 e o X fecham. Ctrl+A num campo de
  ## texto seleciona tudo (o campo de várias linhas do Windows não faz isso sozinho).
  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  darTeclas(dlg)
  var msg: MSG
  while IsWindow(dlg) != 0:
    let r = GetMessageW(msg.addr, 0, 0, 0)
    if r <= 0:
      if r == 0: PostQuitMessage(msg.wParam.int32)   # devolve o pedido de saída ao laço principal
      break
    traduzirTeclaAcesso(dlg, msg)
    let foco = GetFocus()
    case tratar(msg, foco)
    of rtFechar: break
    of rtConsumida: continue
    of rtSeguir: discard
    if msg.message == WM_COMMAND and msg.hwnd == dlg and (msg.wParam.int and 0xFFFF) == IDCANCEL: break   # o X
    if msg.message == WM_KEYDOWN and msg.wParam == ord('A').WPARAM and GetKeyState(VK_CONTROL) < 0 and
       GetKeyState(VK_MENU) >= 0 and classeDe(foco) == "edit":
      discard SendMessageW(foco, EM_SETSEL, 0, -1)
      continue
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      if msg.wParam == VK_ESCAPE or (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4): break
      if msg.wParam == VK_TAB:
        let pos = ordem.find(foco)
        let prox = if GetKeyState(VK_SHIFT) < 0: pos - 1 else: pos + 1
        if pos >= 0 and prox >= 0 and prox < ordem.len: discard SetFocus(ordem[prox])
        continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessageW(msg.addr)
    if aposDespachar != nil: aposDespachar(msg)
  # reabilita a janela principal ANTES de destruir o diálogo (senão o Windows dá o foco a outro programa)
  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)

proc falarItemSemLeitor*(m: MSG, lista: HWND) =
  ## Sem leitor de tela, as setas numa lista falam o item (com leitor, ele mesmo lê).
  if m.message == WM_KEYDOWN and m.hwnd == lista and not leitorDeTelaAtivo() and
     m.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM, VK_HOME.WPARAM, VK_END.WPARAM, VK_PRIOR.WPARAM, VK_NEXT.WPARAM]:
    let i = SendMessageW(lista, LB_GETCURSEL, 0, 0).int
    if i >= 0: falar(listaTexto(lista, i))

# ---------------------------------------------------------------------------------------------
# Várias partes numa janela (ex.: Dados do grupo: campo Informações, lista de membros e botões de Opções)
# Setas andam dentro da parte; Tab / Shift+Tab passam para o próximo campo, lista ou botão (sem dar a volta).
# ---------------------------------------------------------------------------------------------

type
  Informacao* = tuple[rotulo, texto: string]   ## ex.: ("Nome", "Ana")

  SecaoLista* = object
    nome*: string                ## rótulo da lista (o leitor de tela o lê ao entrar nela com Tab)
    textos*: seq[string]
    informacoes*: seq[Informacao]   ## no lugar de `textos`: todas num campo só de leitura, uma por linha
                                    ## ("Nome: Ana"). Tem de ser a primeira parte.
    botoes*: bool                ## ações: cada texto vira um botão, num quadro com o nome da parte, e a
                                 ## janela ganha o botão Fechar. Tem de ser a última parte.

  ## Acionar a linha `indice` da lista `secao` (índices de `secoes`, já sem as vazias contadas à parte).
  AoAcionarSecao* = proc (dlg: HWND, secao, indice: int): tuple[fechar: bool, novoTexto: string]

proc textoInformacoes(infos: seq[Informacao]): string =
  for i in infos: result.add (if result.len > 0: "\n" else: "") & i.rotulo & ": " & i.texto

const TIMER_RECARREGAR_SECOES = 7402

proc mostrarSecoesAcionaveis*(pai: HWND, titulo: string, secoesIniciais: seq[SecaoLista], aoAcionar: AoAcionarSecao,
                              recarregar: proc (): seq[SecaoLista] = nil) =
  ## A seção de `informacoes` em cima, num campo só de leitura; depois uma lista por seção, uma embaixo da outra, cada uma com o seu rótulo; a
  ## seção `botoes` fica embaixo, em botões de duas colunas, seguida de Fechar. Lista vazia não é criada.
  ## Enter / Espaço / duplo clique acionam a linha da lista em foco (ou o botão); Esc fecha.
  ## `recarregar` (opcional): relido a cada 0,5 s; devolve as seções novas quando algo mudou no servidor
  ## (ex.: membro removido) ou vazio quando nada mudou. A tela troca as linhas na hora, sem fechar.
  const ALT_LINHA = 24
  const ALT_MAX = 620
  const ALT_INFO = 96
  const LARGURA = 460
  const ALT_BOTAO = 32
  const ALT_FECHAR = 42
  var secoes = secoesIniciais
  var usadas: seq[int]                       # índice em `secoes` de cada lista criada
  var secBotoes = -1                         # índice em `secoes` da parte em botões (-1 = não há)
  var secInfo = -1                         # o mesmo, das informações
  for i, s in secoes:
    if s.botoes: secBotoes = i
    elif s.informacoes.len > 0: secInfo = i
    elif s.textos.len > 0: usadas.add i
  if usadas.len == 0 and secInfo < 0: return
  # Uma lista só não precisa de rótulo visível: o nome dela é o título da janela.
  let altRotulo = if usadas.len > 1 or secBotoes >= 0 or secInfo >= 0: 22 else: 0

  proc medir(): tuple[alturas: seq[int], quadro, total: int] =
    ## Altura de cada lista (as mais altas cedem o que faltar), do quadro de botões e do conteúdo todo.
    for i in usadas: result.alturas.add max(1, secoes[i].textos.len) * ALT_LINHA + 8
    if secInfo >= 0: result.total = ALT_INFO + 34
    if secBotoes >= 0:
      let n = secoes[secBotoes].textos.len
      if n > 0: result.quadro = (n + 1) div 2 * ALT_BOTAO + 30
      result.total += result.quadro + ALT_FECHAR
    for a in result.alturas: result.total += a + altRotulo
    while result.total > ALT_MAX - 50 and result.alturas.len > 0:
      let maior = result.alturas.maxIndex
      if result.alturas[maior] - ALT_LINHA < ALT_LINHA * 4 + 8: break   # nenhuma lista fica com menos de 4 linhas
      result.alturas[maior] -= ALT_LINHA
      result.total -= ALT_LINHA

  let dlg = criarDialogoModal(pai, titulo, LARGURA, medir().total + 50)
  if dlg == 0: return
  let font = fontePadraoDialogo()
  var campoInfo: HWND
  var listas, rotulos, botoes: seq[HWND]
  var quadro, fechar: HWND
  if secInfo >= 0:
    var rc: RECT
    discard GetClientRect(dlg, rc.addr)
    campoInfo = criarCampoLeitura(dlg, secoes[secInfo].nome, textoInformacoes(secoes[secInfo].informacoes), 8, 4,
                                  rc.right.int - 16, ALT_INFO, font, variasLinhas = true).campo
  for i in usadas:
    # O rótulo vem logo antes da lista: é o nome que o leitor de tela dá a ela.
    rotulos.add (if altRotulo > 0: criarControleDlg(dlg, "STATIC", secoes[i].nome, 0, 0, 0, 10, 10, 0, font)
                 else: HWND(0))
    let lst = criarControleDlg(dlg, "LISTBOX", secoes[i].nome, WS_TABSTOP or WS_VSCROLL or LBS_NOINTEGRALHEIGHT or
      LBS_NOTIFY, 0, 0, 10, 10, 0, font, WS_EX_CLIENTEDGE)
    for t in secoes[i].textos: listaAdicionar(lst, t)
    discard SendMessageW(lst, LB_SETCURSEL, 0, 0)
    if altRotulo == 0: definirNomeAcessivel(lst, secoes[i].nome)   # sem rótulo ao lado, a lista ficava sem nome
    listas.add lst

  proc criarBotoes() =
    ## Refaz o quadro, os botões e o Fechar (nessa ordem: o leitor de tela lê o nome do quadro ao entrar nele).
    for h in botoes & @[quadro, fechar]:
      if h != 0: discard DestroyWindow(h)
    botoes.setLen(0)
    quadro = 0
    if secoes[secBotoes].textos.len > 0:
      quadro = criarControleDlg(dlg, "BUTTON", secoes[secBotoes].nome, BS_GROUPBOX, 0, 0, 10, 10, 0, font)
      for t in secoes[secBotoes].textos:
        botoes.add criarControleDlg(dlg, "BUTTON", t, WS_TABSTOP or BS_PUSHBUTTON, 0, 0, 10, 10, 0, font)
    fechar = criarControleDlg(dlg, "BUTTON", t("Fechar", "Close", "Cerrar"), WS_TABSTOP or BS_PUSHBUTTON,
                              0, 0, 10, 10, 0, font)

  proc organizar() =
    let m = medir()
    var rj, rc: RECT
    discard GetWindowRect(dlg, rj.addr)
    discard GetClientRect(dlg, rc.addr)
    if rj.bottom - rj.top != (m.total + 50).int32:   # mudou o número de botões: a janela acompanha
      discard SetWindowPos(dlg, 0, 0, 0, rj.right - rj.left, (m.total + 50).int32,
                           SWP_NOMOVE or SWP_NOZORDER or SWP_NOACTIVATE)
    let larg = rc.right
    var y = 0'i32
    if secInfo >= 0: y = ALT_INFO + 34               # o campo não muda de lugar
    for k, lst in listas:
      if rotulos[k] != 0: discard MoveWindow(rotulos[k], 8, y + 2, larg - 16, altRotulo.int32 - 4, TRUE)
      y += altRotulo.int32
      discard MoveWindow(lst, 0, y, larg, m.alturas[k].int32, TRUE)
      y += m.alturas[k].int32
    if secBotoes < 0: return
    if quadro != 0: discard MoveWindow(quadro, 6, y + 2, larg - 12, m.quadro.int32 - 4, TRUE)
    let largBotao = (larg - 36) div 2
    for n, b in botoes:
      discard MoveWindow(b, 14 + (n mod 2).int32 * (largBotao + 8), y + 20 + (n div 2).int32 * ALT_BOTAO,
                         largBotao, ALT_BOTAO - 4, TRUE)
    y += m.quadro.int32
    discard MoveWindow(fechar, larg - 106, y + 6, 100, ALT_BOTAO - 4, TRUE)

  if secBotoes >= 0: criarBotoes()
  organizar()
  let dicaTab = t(" Tab passa para a próxima parte.", " Tab moves to the next part.", " Tab pasa a la siguiente parte.")
  discard SetFocus(if campoInfo != 0: campoInfo else: listas[0])
  if campoInfo != 0: discard     # o leitor de tela já diz o título e o campo em foco; falar aqui repetiria
  elif listas.len > 1 or secBotoes >= 0:
    falar(titulo & ". " & secoes[usadas[0]].nome & ". " & secoes[usadas[0]].textos[0] & "." & dicaTab)
  else:
    falar(titulo & ". " & secoes[usadas[0]].textos[0])

  if recarregar != nil: discard SetTimer(dlg, TIMER_RECARREGAR_SECOES, 500, nil)

  proc aplicarNovosBotoes(nova: SecaoLista) =
    ## Mesma quantidade: só troca os textos. Mudou (ex.: virou admin): refaz, e o foco fica no mesmo lugar.
    let foco = GetFocus()
    let pos = botoes.find(foco)
    if nova.textos.len == secoes[secBotoes].textos.len:
      for n, b in botoes:
        if nova.textos[n] == secoes[secBotoes].textos[n]: continue
        setWinText(b, nova.textos[n])
        if n == pos: falar(nova.textos[n])
      secoes[secBotoes] = nova
      return
    secoes[secBotoes] = nova
    let noFechar = foco == fechar
    criarBotoes()
    organizar()
    darTeclas(dlg)
    if noFechar: discard SetFocus(fechar)
    elif pos >= 0: discard SetFocus(if botoes.len > 0: botoes[min(pos, botoes.len - 1)] else: fechar)

  proc aplicarNovasInfos(nova: SecaoLista) =
    ## Troca o texto mantendo o cursor onde estava; com o foco no campo, fala só as linhas que mudaram
    ## (ex.: o recado que acabou de chegar).
    var mudaram: seq[Informacao]
    for i in nova.informacoes:
      if i notin secoes[secInfo].informacoes: mudaram.add i
    if nova.informacoes == secoes[secInfo].informacoes: return
    secoes[secInfo] = nova
    var ini, fim: DWORD
    discard SendMessageW(campoInfo, EM_GETSEL, cast[WPARAM](ini.addr), cast[LPARAM](fim.addr))
    setWinText(campoInfo, comQuebras(textoInformacoes(nova.informacoes)))
    discard SendMessageW(campoInfo, EM_SETSEL, ini.WPARAM, fim.LPARAM)
    if GetFocus() == campoInfo and mudaram.len > 0: falar(textoInformacoes(mudaram))

  proc aplicarNovas(novas: seq[SecaoLista]) =
    ## Troca o conteúdo das listas que mudaram, mantendo a posição (a linha seguinte sobe para o lugar da
    ## que saiu). A linha selecionada que mudou é falada se a lista está em foco.
    if secInfo >= 0 and secInfo < novas.len: aplicarNovasInfos(novas[secInfo])
    if secBotoes >= 0 and secBotoes < novas.len: aplicarNovosBotoes(novas[secBotoes])
    for k, i in usadas:
      if i >= novas.len: continue
      var textos = novas[i].textos
      if textos.len == 0: textos = @[t("Nenhum item.", "No items.", "Ningún elemento.")]
      if novas[i].nome != secoes[i].nome:
        if rotulos[k] != 0: setWinText(rotulos[k], novas[i].nome)
        else: definirNomeAcessivel(listas[k], novas[i].nome)
        setWinText(listas[k], novas[i].nome)
      if textos == secoes[i].textos:
        secoes[i].nome = novas[i].nome
        continue
      let lst = listas[k]
      let sel = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
      let textoAntes = if sel >= 0: listaTexto(lst, sel) else: ""
      discard SendMessageW(lst, WM_SETREDRAW, 0, 0)
      discard SendMessageW(lst, LB_RESETCONTENT, 0, 0)
      for t in textos: listaAdicionar(lst, t)
      let novaSel = max(0, min(sel, textos.len - 1))
      discard SendMessageW(lst, LB_SETCURSEL, novaSel.WPARAM, 0)
      discard SendMessageW(lst, WM_SETREDRAW, 1, 0)
      discard InvalidateRect(lst, nil, TRUE)
      secoes[i] = SecaoLista(nome: novas[i].nome, textos: novas[i].textos)
      if GetFocus() == lst and textos[novaSel] != textoAntes: falar(textos[novaSel])
    organizar()

  proc acionar(foco: HWND): ResultadoTecla =
    if fechar != 0 and foco == fechar: return rtFechar
    let n = botoes.find(foco)
    if n >= 0:
      let r = aoAcionar(dlg, secBotoes, n)
      if r.fechar or IsWindow(dlg) == 0: return rtFechar
      if r.novoTexto.len > 0 and r.novoTexto != secoes[secBotoes].textos[n]:
        secoes[secBotoes].textos[n] = r.novoTexto
        setWinText(foco, r.novoTexto)
      discard SetForegroundWindow(dlg)
      discard SetFocus(foco)
      return rtConsumida
    let k = listas.find(foco)
    if k < 0: return rtConsumida
    let lst = listas[k]
    let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
    if i < 0 or i >= secoes[usadas[k]].textos.len: return rtConsumida
    let r = aoAcionar(dlg, usadas[k], i)
    if r.fechar or IsWindow(dlg) == 0: return rtFechar
    if r.novoTexto.len > 0:
      secoes[usadas[k]].textos[i] = r.novoTexto
      listaSubstituir(lst, i, r.novoTexto)
      discard SendMessageW(lst, LB_SETCURSEL, i.WPARAM, 0)
    discard SetForegroundWindow(dlg)
    discard SetFocus(lst)          # Esc num menu/diálogo da ação devolve o foco exatamente a esta linha
    rtConsumida

  proc irPara(h: HWND) =
    ## Foco na próxima parte ou botão; sem leitor de tela, fala onde chegou.
    discard SetFocus(h)
    if leitorDeTelaAtivo(): return
    let k = listas.find(h)
    if h == campoInfo: falar(secoes[secInfo].nome & ". " & textoInformacoes(secoes[secInfo].informacoes))
    elif k < 0: falar(getWinText(h) & t(", botão.", ", button.", ", botón."))
    else:
      let sel = max(0, SendMessageW(h, LB_GETCURSEL, 0, 0).int)
      falar(secoes[usadas[k]].nome & ". " & listaTexto(h, sel))

  proc vizinho(cadeia: seq[HWND], foco: HWND, passo: int) =
    let pos = cadeia.find(foco)
    if pos >= 0 and pos + passo >= 0 and pos + passo < cadeia.len: irPara(cadeia[pos + passo])

  rodarModal(pai, dlg, @[], proc (m: MSG, foco: HWND): ResultadoTecla =
    let emBotao = foco != 0 and (foco in botoes or foco == fechar)
    if m.message == WM_CHAR and m.wParam in [VK_SPACE.WPARAM, VK_RETURN.WPARAM]: return rtConsumida
    if m.message == WM_KEYDOWN and m.wParam in [VK_RETURN.WPARAM, VK_SPACE.WPARAM]:
      return (if teclaNova(m): acionar(foco) else: rtConsumida)
    if m.message == WM_LBUTTONDBLCLK and m.hwnd in listas: return acionar(m.hwnd)
    if m.message == WM_LBUTTONUP and m.hwnd != 0 and (m.hwnd in botoes or m.hwnd == fechar):
      # O clique vai antes ao botão (ele solta o mouse); vale só se o mouse foi solto em cima dele.
      let h = m.hwnd
      let apertado = (SendMessageW(h, BM_GETSTATE, 0, 0) and BST_PUSHED) != 0
      discard DispatchMessageW(m.unsafeAddr)
      return (if apertado: acionar(h) else: rtConsumida)
    if m.message == WM_KEYDOWN and m.wParam == VK_TAB:
      var cadeia = (if campoInfo != 0: @[campoInfo] else: @[]) & listas & botoes
      if fechar != 0: cadeia.add fechar
      vizinho(cadeia, foco, if GetKeyState(VK_SHIFT) < 0: -1 else: 1)
      return rtConsumida
    if m.message == WM_KEYDOWN and emBotao and
       m.wParam in [VK_UP.WPARAM, VK_LEFT.WPARAM, VK_DOWN.WPARAM, VK_RIGHT.WPARAM]:
      vizinho(botoes & @[fechar], foco, if m.wParam in [VK_UP.WPARAM, VK_LEFT.WPARAM]: -1 else: 1)
      return rtConsumida
    rtSeguir,
    proc (m: MSG) =
      if m.message == WM_TIMER and m.hwnd == dlg and m.wParam == TIMER_RECARREGAR_SECOES and recarregar != nil:
        let novas = recarregar()
        if novas.len > 0: aplicarNovas(novas)
      for lst in listas: falarItemSemLeitor(m, lst))

proc mostrarListaAcionavel*(pai: HWND, titulo: string, textosIniciais: seq[string], aoAcionar: AoAcionarLinha,
                            textoAtual: proc (i: int): string = nil) =
  ## Uma lista só (ex.: Grupos em comum): é a janela de partes com uma parte, sem rótulo.
  ## `textoAtual` (opcional): relido enquanto a janela está aberta; a linha que mudou é trocada na hora e, se
  ## for a selecionada, falada (ex.: "Recado: carregando" vira o recado quando o servidor responde).
  if textosIniciais.len == 0: return
  var atuais = textosIniciais
  var recarregar: proc (): seq[SecaoLista] = nil
  if textoAtual != nil:
    recarregar = proc (): seq[SecaoLista] =
      var mudou = false
      for i in 0 ..< atuais.len:
        let t = textoAtual(i)
        if t.len > 0 and t != atuais[i]:
          atuais[i] = t
          mudou = true
      if mudou: result = @[SecaoLista(nome: titulo, textos: atuais)]
  mostrarSecoesAcionaveis(pai, titulo, @[SecaoLista(nome: titulo, textos: textosIniciais)],
    proc (dlg: HWND, secao, i: int): tuple[fechar: bool, novoTexto: string] =
      result = aoAcionar(dlg, i)
      if result.novoTexto.len > 0 and i < atuais.len: atuais[i] = result.novoTexto,
    recarregar)

# ---------------------------------------------------------------------------------------------
# Dados do contato
# ---------------------------------------------------------------------------------------------

proc rotuloInformacao(it: ItemDadosContato): string =
  case it
  of idcNome: t("Nome", "Name", "Nombre")
  of idcNumero: t("Número de telefone", "Phone number", "Número de teléfono")
  of idcRecado: t("Recado", "About", "Info")
  else: ""

proc mostrarDadosContato*(pai: HWND, titulo: string, linhas: seq[LinhaDadosContato], aoAcionar: AoAcionarDados,
                          textoAtual: proc (it: ItemDadosContato): string = nil) =
  ## Informações num campo só de leitura; ações em botões. `textoAtual` é relido enquanto a janela está aberta:
  ## o que mudou é trocado na hora (ex.: "Carregando..." vira o recado quando o servidor responde).
  var partes: array[2, seq[LinhaDadosContato]]     # 0 = informações, 1 = ações
  for l in linhas: partes[if l.item in DADOS_INFORMACAO: 0 else: 1].add l
  proc montar(): seq[SecaoLista] =
    result = @[SecaoLista(nome: t("Informações", "Information", "Información")),
               SecaoLista(nome: t("Opções", "Options", "Opciones"), botoes: true)]
    for l in partes[0]:
      result[0].informacoes.add (rotuloInformacao(l.item), l.texto)
    for l in partes[1]: result[1].textos.add l.texto
  var recarregar: proc (): seq[SecaoLista] = nil
  if textoAtual != nil:
    recarregar = proc (): seq[SecaoLista] =
      var mudou = false
      for s in 0 .. 1:
        for l in partes[s].mitems:
          let novo = textoAtual(l.item)
          if novo.len > 0 and novo != l.texto:
            l.texto = novo
            mudou = true
      if mudou: result = montar()
  mostrarSecoesAcionaveis(pai, titulo, montar(),
    proc (dlg: HWND, secao, i: int): tuple[fechar: bool, novoTexto: string] =
      if i >= partes[secao].len: return
      result = aoAcionar(dlg, partes[secao][i].item)
      if result.novoTexto.len > 0: partes[secao][i].texto = result.novoTexto,
    recarregar)
