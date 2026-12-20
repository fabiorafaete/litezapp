## LiteZapp — tela "Detalhes da ligação" (Enter numa ligação da guia Ligações).
##
## De cima para baixo, e na ordem do Tab: botão principal (recebe o foco), botão secundário se houver, o resumo
## (só em grupo), a lista de participantes (ou, na de duas pessoas, as informações num campo só de leitura) e Voltar. As setas percorrem a tela inteira: na lista,
## andam pelas linhas e, na primeira ou na última, passam para o item de cima ou de baixo; nos campos, leem o texto. Esc ou Voltar fecha.
## A tela acompanha a ligação: se ela termina, "Entrar na chamada" vira "Ligar novamente" sem fechar.
## Só monta e mostra: os textos vêm de call_log.nim e a ação escolhida é feita por quem chama.
import winim/lean
from std/times import epochTime
from std/strutils import join
import accessibility, winutil, call_log, contact_details, i18n

const
  TIMER_DETALHES = 7403
  LARG = 460
  ALT_LISTA = 260
  ALT_BOTAO = 34
  PROTECAO_TROCA_SEG = 1.0   ## logo após a troca do botão, Enter não aciona: era para o botão anterior

proc mostrarDetalhesLigacao*(pai: HWND, atual: proc (): DetalheLigacao): AcaoLigacao =
  ## `atual` é relido a cada 0,5 s enquanto a tela está aberta. Devolve o botão acionado ou alNenhuma.
  var d = atual()
  let dlg = criarDialogoModal(pai, d.titulo, LARG, if d.informacoes: 300 else: ALT_LISTA + 230)
  if dlg == 0: return alNenhuma
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let font = fontePadraoDialogo()
  let larg = rc.right.int - 24
  let largBotao = (larg - (d.acoes.len - 1) * 12) div d.acoes.len
  var botoes: seq[HWND]
  for i, a in d.acoes:
    botoes.add criarControleDlg(dlg, "BUTTON", rotulo(a), WS_TABSTOP or (if i == 0: BS_DEFPUSHBUTTON else: BS_PUSHBUTTON).DWORD,
                                12 + i * (largBotao + 12), 12, largBotao, ALT_BOTAO, 0, font)
  let nomeResumo = t("Resumo da ligação", "Call summary", "Resumen de la llamada")
  let resumo = if d.resumo.len == 0: HWND(0)
               else: criarCampoLeitura(dlg, nomeResumo, d.resumo, 12, 52, larg, 24, font).campo
  let yLista = if resumo != 0: 106 else: 56
  let informacoes = d.informacoes                 # informações: campo só de leitura no lugar da lista
  # O rótulo vem logo antes da lista: é o nome que o leitor de tela dá a ela.
  let rotuloLista = criarControleDlg(dlg, "STATIC", d.nomeLista, 0, 12, yLista, larg, 18, 0, font)
  let altLista = if informacoes: 110 else: ALT_LISTA
  let lista = if informacoes: criarControleDlg(dlg, "EDIT", comQuebras(d.linhas.join("\n")), WS_TABSTOP or WS_VSCROLL or
                                (ES_MULTILINE or ES_READONLY or ES_AUTOVSCROLL or ES_AUTOHSCROLL).DWORD, 12, yLista + 20, larg, altLista, 0, font, WS_EX_CLIENTEDGE)
              else: criarControleDlg(dlg, "LISTBOX", d.nomeLista, WS_TABSTOP or WS_VSCROLL or LBS_NOINTEGRALHEIGHT or LBS_NOTIFY,
                                     12, yLista + 20, larg, altLista, 0, font, WS_EX_CLIENTEDGE)
  if not informacoes:
    for l in d.linhas: listaAdicionar(lista, l)
    discard SendMessageW(lista, LB_SETCURSEL, 0, 0)
  let voltar = criarControleDlg(dlg, "BUTTON", t("Voltar", "Back", "Volver"), WS_TABSTOP or BS_PUSHBUTTON, 12, yLista + 32 + altLista, larg,
                                ALT_BOTAO, 0, font)
  let ordem = botoes & (if resumo != 0: @[resumo] else: @[]) & @[lista, voltar]
  var escolhida = alNenhuma
  var trocouEm = 0.0

  proc falarFoco(h: HWND) =
    ## Sem leitor de tela, o controle que recebeu o foco é falado aqui (com leitor, ele mesmo lê).
    if leitorDeTelaAtivo(): return
    if h == lista and informacoes: falar(d.nomeLista & ". " & d.linhas.join(". "))
    elif h == lista: falar(d.nomeLista & ". " & listaTexto(lista, max(0, SendMessageW(lista, LB_GETCURSEL, 0, 0).int)))
    elif h == resumo: falar(nomeResumo & ". " & d.resumo)
    else: falar(getWinText(h) & t(", botão.", ", button.", ", botón."))

  proc andar(de: HWND, passo: int) =
    let i = ordem.find(de) + passo
    if ordem.find(de) >= 0 and i in 0 .. ordem.high:
      discard SetFocus(ordem[i])
      falarFoco(ordem[i])

  proc acionar(h: HWND): ResultadoTecla =
    if h == voltar: return rtFechar
    let i = botoes.find(h)
    if i < 0 or epochTime() - trocouEm < PROTECAO_TROCA_SEG: return rtConsumida
    escolhida = d.acoes[i]
    rtFechar

  proc atualizar() =
    let novo = atual()
    if novo == d: return
    let antes = d
    d = novo
    if d.titulo != antes.titulo: setWinText(dlg, d.titulo)
    if d.acoes.len == antes.acoes.len:
      for i, a in d.acoes:
        if a != antes.acoes[i]: setWinText(botoes[i], rotulo(a))
      darTeclas(dlg)
    if resumo != 0 and d.resumo != antes.resumo:
      setWinText(resumo, d.resumo)
    if d.nomeLista != antes.nomeLista:
      setWinText(rotuloLista, d.nomeLista)
      if not informacoes: setWinText(lista, d.nomeLista)
    if informacoes:
      if d.linhas != antes.linhas: setWinText(lista, comQuebras(d.linhas.join("\n")))
    elif d.linhas != antes.linhas:
      # Quem estava selecionado continua selecionado; se saiu, fica a pessoa que ocupou o lugar.
      let sel = max(0, SendMessageW(lista, LB_GETCURSEL, 0, 0).int)
      let textoSel = if sel < antes.linhas.len: antes.linhas[sel] else: ""
      var nova = d.linhas.find(textoSel)
      if nova < 0: nova = min(sel, d.linhas.high)
      discard SendMessageW(lista, WM_SETREDRAW, 0, 0)
      discard SendMessageW(lista, LB_RESETCONTENT, 0, 0)
      for l in d.linhas: listaAdicionar(lista, l)
      discard SendMessageW(lista, LB_SETCURSEL, nova.WPARAM, 0)
      discard SendMessageW(lista, WM_SETREDRAW, 1, 0)
      discard InvalidateRect(lista, nil, TRUE)
    if d.acoes != antes.acoes:
      trocouEm = epochTime()
      falar(d.resumo & t(". Botão principal agora: ", ". Main button is now: ", ". Botón principal ahora: ") & rotulo(d.acoes[0]) & ".")
    elif d.resumo != antes.resumo: falar(d.resumo, false)

  discard SetFocus(botoes[0])      # o leitor de tela diz sozinho o título e o botão
  discard SetTimer(dlg, TIMER_DETALHES, 500, nil)
  rodarModal(pai, dlg, ordem, proc (m: MSG, foco: HWND): ResultadoTecla =
    if m.message == WM_CHAR and m.wParam in [VK_RETURN.WPARAM, VK_SPACE.WPARAM]: return rtConsumida
    if m.message == WM_LBUTTONUP and (m.hwnd == voltar or m.hwnd in botoes): return acionar(m.hwnd)
    if m.message != WM_KEYDOWN: return rtSeguir
    case m.wParam.int
    of VK_RETURN, VK_SPACE:
      return (if teclaNova(m): acionar(foco) else: rtConsumida)
    of VK_TAB:                       # o mesmo caminho das setas, mas dando a volta
      let target = nextTabStop(ordem, foco, backwards = GetKeyState(VK_SHIFT) < 0)
      if target != 0 and target != foco:
        discard SetFocus(target)
        falarFoco(target)
      return rtConsumida
    of VK_UP, VK_DOWN, VK_LEFT, VK_RIGHT:
      if foco == resumo or (foco == lista and informacoes): return rtSeguir   # as setas leem o texto do campo
      let passo = if m.wParam.int in [VK_UP, VK_LEFT]: -1 else: 1
      if foco == lista:
        let alvo = SendMessageW(lista, LB_GETCURSEL, 0, 0).int + passo
        # Tecla mantida para na ponta da lista; só um toque novo sai dela.
        if alvo in 0 ..< d.linhas.len or not teclaNova(m): return rtSeguir
      andar(foco, passo)
      return rtConsumida
    else: return rtSeguir,
    proc (m: MSG) =
      if m.message == WM_TIMER and m.hwnd == dlg and m.wParam == TIMER_DETALHES: atualizar()
      falarItemSemLeitor(m, lista))
  escolhida
