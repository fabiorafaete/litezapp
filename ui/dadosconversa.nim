## Janela "Dados da conversa" (Enter em "Dados da conversa" no cabeçalho da conversa).
## Abas: Geral, Mídia, Áudios, Documentos, Links, Favoritas e, em grupo, Participantes. Ctrl+Tab e
## Ctrl+Shift+Tab trocam de aba; setas na lista; Enter faz a ação principal; Aplicativos ou Shift+F10 abre as
## opções do item; Ctrl+C copia; Esc fecha.
## Mídia, áudios, documentos e links vêm do banco local (abre na hora, sem rede). Geral, favoritas e
## participantes chegam do servidor em EV_CONVERSA_DADOS (receberDadosConversa) e a janela se atualiza sozinha.
## Padrão dos diálogos "#32770" do LiteZapp: laço próprio + IsDialogMessage.
import winim/lean
import std/[strutils, json, tables]
import acessibilidade, winutil, wppapi, dados, dadosregras, linkregras, msgacoes, msgmenu

type
  AcaoDadosConversa* = enum
    adcNenhuma, adcIrMensagem, adcConversar

  ResultadoDadosConversa* = object
    acao*: AcaoDadosConversa
    msgId*: string           ## adcIrMensagem
    participante*: string    ## adcConversar: id do participante
    nome*: string            ## adcConversar: nome para a conversa

  ItemAbaDlg = object   # TCITEMW
    mask: UINT
    dwState: DWORD
    dwStateMask: DWORD
    pszText: pointer
    cchTextMax: int32
    iImage: int32
    lParam: LPARAM

const
  ID_DADOS_ABAS = 9951
  ID_DADOS_LBL = 9952
  ID_DADOS_LISTA = 9953
  ID_DADOS_BTN_A = 9954
  ID_DADOS_BTN_B = 9955
  ID_DADOS_BTN_FECHAR = 9956
  ABA_INSERIR = 0x133E   # TCM_INSERTITEMW
  ABA_LER_SEL = 0x130B   # TCM_GETCURSEL
  ABA_POR_SEL = 0x130C   # TCM_SETCURSEL

var
  idDadosAberto = ""            ## conversa da janela aberta ("" = nenhuma)
  dadosServidor: JsonNode = nil ## último EV_CONVERSA_DADOS desta conversa
  dadosChegaram = false         ## a janela precisa remontar as listas

proc initCommonControlsDados() {.stdcall, dynlib: "comctl32", importc: "InitCommonControls".}

proc receberDadosConversa*(s: string) =
  ## EV_CONVERSA_DADOS (main.nim). Só vale para a conversa da janela aberta.
  var j: JsonNode
  try: j = parseJson(s)
  except CatchableError: return
  if idDadosAberto.len == 0 or j{"id"}.getStr != idDadosAberto: return
  dadosServidor = j
  dadosChegaram = true

proc textoQtdItens(n: int): string = (if n == 1: "1 item" else: $n & " itens")

proc mostrarDadosConversaCompleta*(pai: HWND, chatId, nome, telefone: string,
                                   grupo: bool): ResultadoDadosConversa =
  result.acao = adcNenhuma
  if chatId.len == 0: return
  idDadosAberto = chatId
  dadosServidor = nil
  dadosChegaram = false
  enviarComando(CMD_CONVERSA_DADOS, chatId)

  # Mídia, áudios, documentos e links: banco local, na hora.
  let msgs = mensagensComArquivoLocal(chatId)
  let locais = itensDasMensagens(msgs)
  var porId = initTable[string, MsgInfo]()
  for (m, _) in msgs:
    if m.id.len > 0: porId[m.id] = m
  var contagem: array[adMidia .. adLinks, int]
  for a in adMidia .. adLinks: contagem[a] = locais[a].len
  let abas = abasDe(grupo)
  var itens: array[AbaDados, seq[ItemDados]]
  for a in adMidia .. adLinks: itens[a] = locais[a]

  proc remontarServidor() =
    itens[adFavoritas] = itensFavoritas(if dadosServidor.isNil: nil else: dadosServidor{"favoritas"}, porId, grupo)
    itens[adParticipantes] = itensParticipantes(dadosServidor)
    itens[adGeral] = itensGerais(dadosServidor, nome, telefone, grupo, contagem, itens[adFavoritas].len)
  remontarServidor()

  initCommonControlsDados()
  let font = fontePadraoDialogo()
  let dlg = criarDialogoModal(pai, "Dados da conversa com " & (if nome.len > 0: nome else: chatId.split('@')[0]),
                              640, 520)
  if dlg == 0:
    idDadosAberto = ""
    return
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  let hAbas = criarControleDlg(dlg, "SysTabControl32", "Seções dos dados da conversa", WS_TABSTOP,
    12, 10, cw - 24, 30, ID_DADOS_ABAS, font)
  for i, a in abas:
    var w = utf8ToWchar(nomeAba(a))
    var item: ItemAbaDlg
    item.mask = 0x0001   # TCIF_TEXT
    item.pszText = cast[pointer](w[0].addr)
    discard SendMessageW(hAbas, ABA_INSERIR, i.WPARAM, cast[LPARAM](item.addr))
  let lbl = criarControleDlg(dlg, "STATIC", "Geral", SS_LEFT, 12, 48, cw - 24, 20, ID_DADOS_LBL, font)
  let lst = criarControleDlg(dlg, "LISTBOX", "", WS_TABSTOP or WS_VSCROLL or WS_HSCROLL or
    LBS_NOINTEGRALHEIGHT or LBS_NOTIFY, 12, 70, cw - 24, ch - 128, ID_DADOS_LISTA, font, WS_EX_CLIENTEDGE)
  let btnA = criarControleDlg(dlg, "BUTTON", "Copiar", WS_TABSTOP or BS_PUSHBUTTON,
    12, ch - 46, 190, 34, ID_DADOS_BTN_A, font)
  let btnB = criarControleDlg(dlg, "BUTTON", "Abrir arquivo", WS_TABSTOP or BS_PUSHBUTTON,
    212, ch - 46, 190, 34, ID_DADOS_BTN_B, font)
  let btnFechar = criarControleDlg(dlg, "BUTTON", "Fechar", WS_TABSTOP or BS_PUSHBUTTON,
    cw - 122, ch - 46, 110, 34, ID_DADOS_BTN_FECHAR, font)
  discard SendMessageW(lst, LB_SETHORIZONTALEXTENT, 3000, 0)

  var abaAtual = 0
  var res = result

  proc aba(): AbaDados = abas[abaAtual]

  proc rotulosBotoes(): tuple[a, b: string] =
    case aba()
    of adGeral: ("Copiar", "")
    of adMidia, adAudios, adDocumentos: ("Ir para a mensagem", "Abrir arquivo")
    of adLinks: ("Abrir link", "Ir para a mensagem")
    of adFavoritas: ("Ir para a mensagem", "Copiar texto")
    of adParticipantes: ("Conversar", "Mais opções")

  proc preencher(manterSel: bool) =
    let antes = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
    discard SendMessageW(lst, LB_RESETCONTENT, 0, 0)
    let lista = itens[aba()]
    for it in lista: listaAdicionar(lst, it.linha)
    if lista.len == 0 and aba() != adGeral: listaAdicionar(lst, textoVazio(aba()))
    let n = SendMessageW(lst, LB_GETCOUNT, 0, 0).int
    if n > 0:
      discard SendMessageW(lst, LB_SETCURSEL, (if manterSel and antes >= 0 and antes < n: antes else: 0).WPARAM, 0)
    setWinText(lbl, nomeAba(aba()) & ": " & textoQtdItens(lista.len))
    let (ra, rb) = rotulosBotoes()
    setWinText(btnA, ra)
    setWinText(btnB, rb)
    discard ShowWindow(btnB, if rb.len > 0: SW_SHOW else: SW_HIDE)

  proc itemAtual(): int =
    let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
    if i < 0 or i >= itens[aba()].len: -1 else: i

  proc mudarAba(nova: int, falarTudo: bool) =
    abaAtual = (nova + abas.len) mod abas.len
    discard SendMessageW(hAbas, ABA_POR_SEL, abaAtual.WPARAM, 0)
    preencher(false)
    let n = itens[aba()].len
    var fala = nomeAba(aba()) & ", " & (if n == 0 and aba() != adGeral: textoVazio(aba()) else: textoQtdItens(n))
    if falarTudo and n > 0: fala.add ". " & itens[aba()][0].linha
    falar(fala)

  proc copiarItem() =
    let i = itemAtual()
    if i < 0:
      falar("Nada para copiar.")
      return
    let t = if itens[aba()][i].copiar.len > 0: itens[aba()][i].copiar else: itens[aba()][i].linha
    if paraAreaDeTransferencia(dlg, t): falar("Copiado.") else: falar("Não foi possível copiar.")

  proc abrirArquivoItem() =
    let i = itemAtual()
    if i < 0: return
    let arq = itens[aba()][i].arquivo
    if arq.len == 0:
      falar("Este arquivo ainda não foi baixado. Use Ir para a mensagem e abra ou baixe por lá.")
      return
    let r = abrirArquivoBaixado(dlg, arq)
    if r.ok: falar("Abrindo.") else: falar(r.mensagem)

  proc irParaMsg(): bool =
    let i = itemAtual()
    if i < 0 or itens[aba()][i].msgId.len == 0:
      falar("Escolha um item da lista.")
      return false
    res.acao = adcIrMensagem
    res.msgId = itens[aba()][i].msgId
    true

  proc conversar(): bool =
    let i = itemAtual()
    if i < 0: return false
    let it = itens[aba()][i]
    if it.eu:
      falar("Esse participante é você.")
      return false
    res.acao = adcConversar
    res.participante = it.participante
    res.nome = it.linha.split(',')[0]
    true

  proc acaoParticipante(acao, pergunta: string) =
    let i = itemAtual()
    if i < 0: return
    let it = itens[aba()][i]
    if pergunta.len > 0:
      let w = utf8ToWchar(pergunta)
      let t = utf8ToWchar("Dados da conversa")
      if MessageBoxW(dlg, cast[LPCWSTR](w[0].unsafeAddr), cast[LPCWSTR](t[0].unsafeAddr),
                     MB_YESNO or MB_ICONQUESTION or MB_DEFBUTTON2) != IDYES:
        falar("Cancelado.")
        return
    enviarComando(CMD_PARTICIPANTE_ACAO, chatId & SEP_CAMPO & it.participante & SEP_CAMPO & acao)
    falar("Enviando.", false)

  proc opcoesItem(): bool =
    ## Aplicativos / Shift+F10 / Mais opções. true = fecha a janela (a ação continua na conversa).
    let i = itemAtual()
    if i < 0:
      falar("Nenhum item selecionado.")
      return false
    let it = itens[aba()][i]
    var nomes: seq[string]
    var codigos: seq[string]
    template opc(n, c: string) =
      nomes.add n
      codigos.add c
    case aba()
    of adGeral: opc("Copiar", "copiar")
    of adMidia, adAudios, adDocumentos:
      opc("Ir para a mensagem", "ir")
      opc("Abrir arquivo", "abrir")
      opc("Copiar descrição", "copiar")
    of adLinks:
      opc("Abrir link", "link")
      opc("Ir para a mensagem", "ir")
      opc("Copiar link", "copiar")
    of adFavoritas:
      opc("Ir para a mensagem", "ir")
      opc("Copiar texto", "copiar")
    of adParticipantes:
      if not it.eu: opc("Conversar", "conversar")
      opc("Copiar número", "copiar")
      let souAdmin = not dadosServidor.isNil and dadosServidor{"grupo", "euAdmin"}.getBool
      if souAdmin and not it.eu and not it.dono:
        if it.admin: opc("Tirar admin", "rebaixar") else: opc("Tornar admin", "promover")
        opc("Remover do grupo", "remover")
    let k = escolherNaLista(dlg, "Opções", nomes, "Opções do item.")
    discard SetFocus(lst)
    if k < 0 or k >= codigos.len: return false
    case codigos[k]
    of "copiar": copiarItem()
    of "abrir": abrirArquivoItem()
    of "link": discard abrirLinkComAviso(dlg, it.url)
    of "ir": return irParaMsg()
    of "conversar": return conversar()
    of "promover": acaoParticipante("promover", "")
    of "rebaixar": acaoParticipante("rebaixar", "")
    of "remover": acaoParticipante("remover", "Remover " & it.linha.split(',')[0] & " do grupo?")
    else: discard
    false

  proc botaoA(): bool =
    ## true = fecha a janela.
    case aba()
    of adGeral:
      copiarItem()
      false
    of adMidia, adAudios, adDocumentos, adFavoritas: irParaMsg()
    of adLinks:
      let i = itemAtual()
      if i >= 0: discard abrirLinkComAviso(dlg, itens[adLinks][i].url)
      discard SetFocus(lst)
      false
    of adParticipantes: conversar()

  proc botaoB(): bool =
    case aba()
    of adMidia, adAudios, adDocumentos:
      abrirArquivoItem()
      false
    of adLinks: irParaMsg()
    of adFavoritas:
      copiarItem()
      false
    of adParticipantes: opcoesItem()
    of adGeral: false

  preencher(false)
  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(lst)
  var nomesAbas: seq[string]
  for a in abas: nomesAbas.add nomeAba(a)
  falar("Dados da conversa. Control Tab troca de aba: " & nomesAbas.join(", ") & ". Geral, " &
        textoQtdItens(itens[adGeral].len) & ". " & itens[adGeral][0].linha, false)

  var fechar = false
  var msg: MSG
  while not fechar and IsWindow(dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    let foco = GetFocus()
    var tratada = false
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      let repeticao = (msg.lParam and (1 shl 30)) != 0
      let ctrl = GetKeyState(VK_CONTROL) < 0
      let shift = GetKeyState(VK_SHIFT) < 0
      if (msg.wParam == VK_ESCAPE and not repeticao) or (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      if ctrl and (msg.wParam == VK_TAB or msg.wParam == VK_NEXT or msg.wParam == VK_PRIOR):
        let volta = (msg.wParam == VK_TAB and shift) or msg.wParam == VK_PRIOR
        mudarAba(abaAtual + (if volta: -1 else: 1), true)
        if foco != hAbas: discard SetFocus(lst)
        tratada = true
      elif foco == lst and ctrl and msg.wParam == ord('C').WPARAM:
        copiarItem()
        tratada = true
      elif foco == lst and (msg.wParam == VK_APPS or (shift and msg.wParam == VK_F10)):
        if not repeticao: fechar = opcoesItem()
        tratada = true
      elif msg.wParam == VK_RETURN or (msg.wParam == VK_SPACE and foco in [btnA, btnB, btnFechar]):
        if not repeticao:
          if foco == btnFechar: fechar = true
          elif foco == btnB: fechar = botaoB()
          elif foco == lst or foco == btnA: fechar = botaoA()
          elif foco == hAbas: discard SetFocus(lst)
        tratada = true
    elif msg.message == WM_LBUTTONUP:
      if msg.hwnd == btnFechar: fechar = true
      elif msg.hwnd == btnA: fechar = botaoA()
      elif msg.hwnd == btnB: fechar = botaoB()
    elif msg.message == WM_LBUTTONDBLCLK and msg.hwnd == lst:
      fechar = botaoA()
      tratada = true
    elif msg.message == WM_SYSCOMMAND and msg.wParam == SC_CLOSE:
      break
    if fechar: break
    if not tratada:
      if IsDialogMessage(dlg, msg.addr) == 0:
        discard TranslateMessage(msg.addr)
        discard DispatchMessage(msg.addr)
      elif msg.message == WM_KEYDOWN and not leitorDeTelaAtivo():
        let nf = GetFocus()
        if msg.wParam == VK_TAB:
          if nf == lst:
            let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
            falar(getWinText(lbl) & (if i >= 0: ". " & listaTexto(lst, i) else: ""))
          elif nf in [btnA, btnB, btnFechar]: falar(getWinText(nf))
          elif nf == hAbas: falar("Abas. " & nomeAba(aba()))
        elif nf == lst and msg.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM, VK_HOME.WPARAM, VK_END.WPARAM,
                                          VK_PRIOR.WPARAM, VK_NEXT.WPARAM]:
          let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
          if i >= 0: falar(listaTexto(lst, i))
    # Setas no controle de abas mudam a aba sem passar pelo Ctrl+Tab.
    let sel = SendMessageW(hAbas, ABA_LER_SEL, 0, 0).int
    if sel >= 0 and sel != abaAtual:
      abaAtual = sel
      preencher(false)
      let n = itens[aba()].len
      falar((if leitorDeTelaAtivo(): "" else: nomeAba(aba()) & ", ") &
            (if n == 0 and aba() != adGeral: textoVazio(aba()) else: textoQtdItens(n)), false)
    # Dados do servidor chegaram (ou foram relidos depois de uma ação de admin).
    if dadosChegaram:
      dadosChegaram = false
      remontarServidor()
      if aba() in {adGeral, adFavoritas, adParticipantes}:
        preencher(true)
      if not dadosServidor{"ok"}.getBool:
        falar(if dadosServidor{"codigo"}.getStr == "offline": "Sem conexão: recado, descrição e favoritas aparecem quando o WhatsApp conectar."
              else: "Não foi possível carregar os dados do WhatsApp agora.", false)

  idDadosAberto = ""
  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)
  res
