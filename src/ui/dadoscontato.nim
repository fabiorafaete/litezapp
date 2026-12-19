## Janelas de dados do cabeçalho da conversa: "Dados do contato" e a base comum das janelas modais
## (laço com Tab sem dar a volta e Esc) e das listas acionáveis (uma lista ou várias partes, como em
## "Dados do grupo"), reaproveitadas pelas outras telas.
##
## "Dados do contato" abre com Enter ou clique no nome do contato no cabeçalho da conversa (ou Ctrl+I): uma
## lista vertical (foto, nome, número, recado, mídia, temporárias, trancar, grupos em comum, favoritos,
## denunciar), navegável com as setas; Enter ou Espaço aciona a linha; Esc fecha.
## Aqui fica só a tela; QUAIS linhas existem e o que cada uma faz ficam em convregras.nim e em quem chama.
import winim/lean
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
  ## lista). Tab / Shift+Tab andam por `ordem` sem dar a volta; Esc e Alt+F4 fecham.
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
# Várias listas acionáveis numa janela (ex.: Dados do grupo: Grupo, Membros, Opções)
# Setas andam dentro da lista; Tab / Shift+Tab passam para a próxima / anterior (sem dar a volta).
# ---------------------------------------------------------------------------------------------

type
  SecaoLista* = object
    nome*: string                ## rótulo da lista (o leitor de tela o lê ao entrar nela com Tab)
    textos*: seq[string]

  ## Acionar a linha `indice` da lista `secao` (índices de `secoes`, já sem as vazias contadas à parte).
  AoAcionarSecao* = proc (dlg: HWND, secao, indice: int): tuple[fechar: bool, novoTexto: string]

const TIMER_RECARREGAR_SECOES = 7402

proc mostrarSecoesAcionaveis*(pai: HWND, titulo: string, secoesIniciais: seq[SecaoLista], aoAcionar: AoAcionarSecao,
                              recarregar: proc (): seq[SecaoLista] = nil) =
  ## Uma lista por seção, uma embaixo da outra, cada uma com o seu rótulo. Seção vazia não é criada.
  ## Enter / Espaço / duplo clique acionam a linha da lista em foco; Esc fecha.
  ## `recarregar` (opcional): relido a cada 0,5 s; devolve as seções novas quando algo mudou no servidor
  ## (ex.: membro removido) ou vazio quando nada mudou. A tela troca as linhas na hora, sem fechar.
  var secoes = secoesIniciais
  var usadas: seq[int]                       # índice em `secoes` de cada lista criada
  for i, s in secoes:
    if s.textos.len > 0: usadas.add i
  if usadas.len == 0: return
  # Uma lista só não precisa de rótulo visível: o nome dela é o título da janela.
  let altRotulo = if usadas.len > 1: 22 else: 0
  const ALT_LINHA = 24
  const ALT_MAX = 560
  # Altura de cada lista: a de mais linhas (membros) fica com o que sobra.
  var alturas = newSeq[int](usadas.len)
  var maior = 0
  for k, i in usadas:
    alturas[k] = secoes[i].textos.len * ALT_LINHA + 8
    if alturas[k] > alturas[maior]: maior = k
  var total = 0
  for a in alturas: total += a + altRotulo
  if total > ALT_MAX - 50:
    alturas[maior] = max(ALT_LINHA * 4 + 8, alturas[maior] - (total - (ALT_MAX - 50)))
    total = 0
    for a in alturas: total += a + altRotulo
  let dlg = criarDialogoModal(pai, titulo, 460, total + 50)
  if dlg == 0: return
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let font = fontePadraoDialogo()
  var listas, rotulos: seq[HWND]
  var y = 0
  for k, i in usadas:
    # O rótulo vem logo antes da lista: é o nome que o leitor de tela dá a ela.
    rotulos.add (if altRotulo > 0: criarControleDlg(dlg, "STATIC", secoes[i].nome, 0, 8, y + 2, rc.right - 16,
                                                    altRotulo - 4, 0, font) else: HWND(0))
    y += altRotulo
    let lst = criarControleDlg(dlg, "LISTBOX", secoes[i].nome, WS_TABSTOP or WS_VSCROLL or LBS_NOINTEGRALHEIGHT or
      LBS_NOTIFY, 0, y, rc.right, alturas[k], 0, font, WS_EX_CLIENTEDGE)
    for t in secoes[i].textos: listaAdicionar(lst, t)
    discard SendMessageW(lst, LB_SETCURSEL, 0, 0)
    if altRotulo == 0: definirNomeAcessivel(lst, secoes[i].nome)   # sem rótulo ao lado, a lista ficava sem nome
    listas.add lst
    y += alturas[k]
  discard SetFocus(listas[0])
  if listas.len > 1:
    falar(titulo & ". " & secoes[usadas[0]].nome & ". " & secoes[usadas[0]].textos[0] &
          t(". Tab passa para a próxima parte.", ". Tab moves to the next part.", ". Tab pasa a la siguiente parte."))
  else:
    falar(titulo & ". " & secoes[usadas[0]].textos[0])

  if recarregar != nil: discard SetTimer(dlg, TIMER_RECARREGAR_SECOES, 500, nil)

  proc aplicarNovas(novas: seq[SecaoLista]) =
    ## Troca o conteúdo das listas que mudaram, mantendo a posição (a linha seguinte sobe para o lugar da
    ## que saiu). A linha selecionada que mudou é falada se a lista está em foco.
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

  proc acionar(foco: HWND): ResultadoTecla =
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

  rodarModal(pai, dlg, listas, proc (m: MSG, foco: HWND): ResultadoTecla =
    if m.message == WM_CHAR and m.wParam in [VK_SPACE.WPARAM, VK_RETURN.WPARAM]: return rtConsumida
    if m.message == WM_KEYDOWN and m.wParam in [VK_RETURN.WPARAM, VK_SPACE.WPARAM]:
      return (if teclaNova(m): acionar(foco) else: rtConsumida)
    if m.message == WM_LBUTTONDBLCLK and m.hwnd in listas: return acionar(m.hwnd)
    if m.message == WM_KEYDOWN and m.wParam == VK_TAB:
      # Troca de parte; sem leitor de tela, fala o nome da parte e a linha selecionada.
      let k = listas.find(foco)
      let prox = if GetKeyState(VK_SHIFT) < 0: k - 1 else: k + 1
      if k >= 0 and prox >= 0 and prox < listas.len:
        discard SetFocus(listas[prox])
        if not leitorDeTelaAtivo():
          let sel = max(0, SendMessageW(listas[prox], LB_GETCURSEL, 0, 0).int)
          falar(secoes[usadas[prox]].nome & ". " & listaTexto(listas[prox], sel))
      return rtConsumida
    rtSeguir,
    proc (m: MSG) =
      if m.message == WM_TIMER and m.hwnd == dlg and m.wParam == TIMER_RECARREGAR_SECOES and recarregar != nil:
        let novas = recarregar()
        if novas.len > 0: aplicarNovas(novas)
      for lst in listas: falarItemSemLeitor(m, lst))

proc mostrarListaAcionavel*(pai: HWND, titulo: string, textosIniciais: seq[string], aoAcionar: AoAcionarLinha,
                            textoAtual: proc (i: int): string = nil) =
  ## Uma lista só (ex.: Dados do contato, Grupos em comum): é a janela de partes com uma parte, sem rótulo.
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

proc mostrarDadosContato*(pai: HWND, titulo: string, linhas: seq[LinhaDadosContato], aoAcionar: AoAcionarDados,
                          textoAtual: proc (it: ItemDadosContato): string = nil) =
  var textos: seq[string]
  for l in linhas: textos.add l.texto
  var atual: proc (i: int): string = nil
  if textoAtual != nil:
    atual = proc (i: int): string = textoAtual(linhas[i].item)
  mostrarListaAcionavel(pai, titulo, textos, proc (dlg: HWND, i: int): tuple[fechar: bool, novoTexto: string] =
    aoAcionar(dlg, linhas[i].item), atual)
