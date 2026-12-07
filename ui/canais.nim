## Canais: janela "Informações do canal" (descrição, seguidores, verificado, link) e janela "Procurar canais"
## (diretório do WhatsApp: digita, Enter procura, setas nos resultados, Enter segue ou deixa de seguir).
## Os dados chegam em EV_CANAL_INFO e EV_CANAIS_BUSCA (JSON), vindos de core/wpp_canais.inc.
## Padrão dos diálogos "#32770" do LiteZapp: laço próprio + IsDialogMessage.
import winim/lean
import std/[strutils, json, times]
import acessibilidade, winutil, wppapi

const
  ID_CINFO_TEXTO  = 9801
  ID_CINFO_COPIAR = 9802
  ID_CINFO_FECHAR = 9803

  ID_CBUSCA_LBL    = 9811
  ID_CBUSCA_EDIT   = 9812
  ID_CBUSCA_LBLRES = 9813
  ID_CBUSCA_LISTA  = 9814
  ID_CBUSCA_SEGUIR = 9815
  ID_CBUSCA_DESC   = 9816
  ID_CBUSCA_FECHAR = 9817

type
  CanalAchado = object
    id, nome, descricao: string
    seguidores: int
    verificado, seguindo: bool

var
  buscaLista: HWND             ## lista da janela "Procurar canais" enquanto ela está aberta
  buscaLblRes: HWND
  buscaBtnSeguir: HWND
  achados: seq[CanalAchado]

proc milhares(n: int): string =
  let s = $n
  for i, c in s:
    if i > 0 and (s.len - i) mod 3 == 0: result.add '.'
    result.add c

proc textoSeguidores(n: int): string =
  if n == 1: "1 seguidor" else: milhares(n) & " seguidores"

proc copiarTexto(dono: HWND, texto: string): bool =
  if OpenClipboard(dono) == 0: return false
  defer: discard CloseClipboard()
  discard EmptyClipboard()
  let w = utf8ToWchar(texto)
  let bytes = (w.len + 1) * 2
  let h = GlobalAlloc(GMEM_MOVEABLE, bytes.SIZE_T)
  if h == 0: return false
  let p = GlobalLock(h)
  if p == nil:
    discard GlobalFree(h)
    return false
  copyMem(p, w[0].unsafeAddr, w.len * 2)
  cast[ptr UncheckedArray[uint16]](p)[w.len] = 0
  discard GlobalUnlock(h)
  SetClipboardData(CF_UNICODETEXT, h) != 0

proc mostrarInfoCanal*(pai: HWND, dados: string) =
  ## Texto só de leitura (setas leem linha a linha), botão Copiar link e Fechar. Esc fecha.
  var j: JsonNode
  try: j = parseJson(dados)
  except CatchableError: return
  let nome = j{"nome"}.getStr("Canal")
  let link = j{"link"}.getStr
  var linhas: seq[string]
  linhas.add nome & (if j{"verificado"}.getBool: ", canal verificado" else: "")
  let seg = j{"seguidores"}.getInt(0)
  if seg > 0: linhas.add textoSeguidores(seg)
  linhas.add(if j{"silenciado"}.getBool: "Notificações: silenciado" else: "Notificações: ativadas")
  if j{"papel"}.getStr in ["admin", "owner"]: linhas.add "Você administra este canal."
  let criado = j{"criado"}.getBiggestInt(0)
  if criado > 0:
    try: linhas.add "Criado em " & fromUnix(criado).local.format("dd/MM/yyyy")
    except CatchableError: discard
  let desc = j{"descricao"}.getStr.strip()
  linhas.add ""
  linhas.add(if desc.len > 0: "Descrição: " & desc else: "Sem descrição.")
  let site = j{"site"}.getStr
  if site.len > 0: linhas.add "Site: " & site
  if link.len > 0: linhas.add "Link do canal: " & link
  let texto = linhas.join("\r\n").replace("\n", "\r\n").replace("\r\r\n", "\r\n")

  let font = fontePadraoDialogo()
  let dlg = criarDialogoModal(pai, "Informações do canal " & nome, 560, 420)
  if dlg == 0: return
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  let edt = criarControleDlg(dlg, "EDIT", texto,
    WS_TABSTOP or WS_VSCROLL or (ES_MULTILINE or ES_READONLY or ES_AUTOVSCROLL).DWORD,
    12, 12, cw - 24, ch - 70, ID_CINFO_TEXTO, font, WS_EX_CLIENTEDGE)
  let btnCopiar = criarControleDlg(dlg, "BUTTON", "Copiar link do canal", WS_TABSTOP or BS_PUSHBUTTON,
    12, ch - 46, 210, 34, ID_CINFO_COPIAR, font)
  let btnFechar = criarControleDlg(dlg, "BUTTON", "Fechar", WS_TABSTOP or BS_PUSHBUTTON,
    cw - 122, ch - 46, 110, 34, ID_CINFO_FECHAR, font)
  if link.len == 0: discard EnableWindow(btnCopiar, FALSE)
  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(edt)
  discard SendMessageW(edt, EM_SETSEL, 0, 0)
  falar("Informações do canal. " & linhas[0] & ". Setas leem linha a linha. Esc fecha.", false)

  proc copiar() =
    if link.len == 0: return
    if copiarTexto(dlg, link): falar("Link do canal copiado.")
    else: falar("Não foi possível copiar o link.")

  var msg: MSG
  while IsWindow(dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    let foco = GetFocus()
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      let repeticao = (msg.lParam and (1 shl 30)) != 0
      if (msg.wParam == VK_ESCAPE and not repeticao) or
         (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      if (msg.wParam == VK_RETURN or msg.wParam == VK_SPACE) and foco in [btnCopiar, btnFechar]:
        if repeticao: continue
        if foco == btnFechar: break
        copiar()
        continue
    if msg.message == WM_LBUTTONUP:
      if msg.hwnd == btnFechar: break
      if msg.hwnd == btnCopiar:
        copiar()
        continue
    if msg.message == WM_SYSCOMMAND and msg.wParam == SC_CLOSE: break
    if IsDialogMessage(dlg, msg.addr) != 0:
      if msg.message == WM_KEYDOWN and msg.wParam == VK_TAB and not leitorDeTelaAtivo():
        let nf = GetFocus()
        if nf == edt: falar("Informações do canal")
        elif nf in [btnCopiar, btnFechar]: falar(getWinText(nf))
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)

  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)

proc linhaAchado(c: CanalAchado): string =
  result = c.nome
  if c.verificado: result.add ", verificado"
  result.add ", " & textoSeguidores(c.seguidores)
  if c.seguindo: result.add ", você segue"

proc atualizarBotaoSeguir() =
  if buscaBtnSeguir == 0: return
  let i = SendMessageW(buscaLista, LB_GETCURSEL, 0, 0).int
  setWinText(buscaBtnSeguir, if i >= 0 and i < achados.len and achados[i].seguindo: "Deixar de seguir" else: "Seguir")

proc receberBuscaCanais*(dados: string) =
  ## EV_CANAIS_BUSCA: preenche a lista da janela aberta (se fechou antes da resposta, ignora).
  if buscaLista == 0 or IsWindow(buscaLista) == 0: return
  achados.setLen(0)
  try:
    for c in parseJson(dados).getElems:
      let id = c{"id"}.getStr
      if id.len == 0: continue
      achados.add CanalAchado(id: id, nome: c{"nome"}.getStr("Canal"), descricao: c{"descricao"}.getStr,
                              seguidores: c{"seguidores"}.getInt(0), verificado: c{"verificado"}.getBool,
                              seguindo: c{"seguindo"}.getBool)
  except CatchableError: discard
  discard SendMessageW(buscaLista, LB_RESETCONTENT, 0, 0)
  for c in achados: listaAdicionar(buscaLista, linhaAchado(c))
  let n = achados.len
  let resumo = if n == 0: "Nenhum canal encontrado." elif n == 1: "1 canal encontrado." else: $n & " canais encontrados."
  setWinText(buscaLblRes, "Resultados: " & resumo)
  if n > 0:
    discard SendMessageW(buscaLista, LB_SETCURSEL, 0, 0)
    discard SetFocus(buscaLista)
    atualizarBotaoSeguir()
    falar(resumo & " " & linhaAchado(achados[0]), false)
  else:
    falar(resumo)

proc procurarCanais*(pai: HWND) =
  ## Diretório de canais do WhatsApp. Enter no campo procura; na lista, Enter segue ou deixa de seguir,
  ## D lê a descrição. A lista da aba Canais é atualizada logo depois de seguir.
  let font = fontePadraoDialogo()
  let dlg = criarDialogoModal(pai, "Procurar canais", 620, 500)
  if dlg == 0: return
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  discard criarControleDlg(dlg, "STATIC", "Nome ou assunto do canal", SS_LEFT, 12, 10, cw - 24, 20, ID_CBUSCA_LBL, font)
  let edt = criarControleDlg(dlg, "EDIT", "", WS_TABSTOP or ES_AUTOHSCROLL,
    12, 32, cw - 24, 28, ID_CBUSCA_EDIT, font, WS_EX_CLIENTEDGE)
  let lblRes = criarControleDlg(dlg, "STATIC", "Resultados", SS_LEFT, 12, 70, cw - 24, 20, ID_CBUSCA_LBLRES, font)
  let lst = criarControleDlg(dlg, "LISTBOX", "", WS_TABSTOP or WS_VSCROLL or LBS_NOINTEGRALHEIGHT or LBS_NOTIFY,
    12, 92, cw - 24, ch - 150, ID_CBUSCA_LISTA, font, WS_EX_CLIENTEDGE)
  let btnSeguir = criarControleDlg(dlg, "BUTTON", "Seguir", WS_TABSTOP or BS_PUSHBUTTON,
    12, ch - 46, 170, 34, ID_CBUSCA_SEGUIR, font)
  let btnDesc = criarControleDlg(dlg, "BUTTON", "Ler descrição", WS_TABSTOP or BS_PUSHBUTTON,
    192, ch - 46, 150, 34, ID_CBUSCA_DESC, font)
  let btnFechar = criarControleDlg(dlg, "BUTTON", "Fechar", WS_TABSTOP or BS_PUSHBUTTON,
    cw - 122, ch - 46, 110, 34, ID_CBUSCA_FECHAR, font)
  buscaLista = lst
  buscaLblRes = lblRes
  buscaBtnSeguir = btnSeguir
  achados.setLen(0)

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(edt)
  falar("Procurar canais. Digite o nome ou o assunto e aperte Enter. Nos resultados, Enter segue o canal " &
        "e a letra D lê a descrição.", false)

  proc procurar() =
    let t = getWinText(edt).strip()
    if t.len < 2:
      falar("Digite pelo menos 2 letras.")
      return
    setWinText(lblRes, "Resultados: procurando...")
    falar("Procurando " & t & ".")
    enviarComando(CMD_CANAL_PROCURAR, t)

  proc atual(): int =
    let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
    if i >= 0 and i < achados.len: i else: -1

  proc seguirAtual() =
    let i = atual()
    if i < 0:
      falar(if achados.len == 0: "Procure primeiro: digite e aperte Enter." else: "Escolha um canal.")
      return
    let seguir = not achados[i].seguindo
    enviarComando(CMD_CANAL_SEGUIR, achados[i].id & SEP_CAMPO & (if seguir: "1" else: "0"))
    falar(if seguir: "Seguindo " & achados[i].nome & "." else: "Deixando de seguir " & achados[i].nome & ".", false)
    achados[i].seguindo = seguir      # o WPP confirma (ou fala o erro) logo depois
    discard SendMessageW(lst, LB_DELETESTRING, i.WPARAM, 0)
    var w = utf8ToWchar(linhaAchado(achados[i]))
    discard SendMessageW(lst, LB_INSERTSTRING, i.WPARAM, cast[LPARAM](w[0].addr))
    discard SendMessageW(lst, LB_SETCURSEL, i.WPARAM, 0)
    atualizarBotaoSeguir()

  proc lerDescricao() =
    let i = atual()
    if i < 0: return
    let d = achados[i].descricao.strip()
    falar(if d.len > 0: d else: "Este canal não tem descrição.")

  var msg: MSG
  while IsWindow(dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    let foco = GetFocus()
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      let repeticao = (msg.lParam and (1 shl 30)) != 0
      if (msg.wParam == VK_ESCAPE and not repeticao) or
         (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      if msg.wParam == VK_RETURN or (msg.wParam == VK_SPACE and foco in [btnSeguir, btnDesc, btnFechar]):
        if repeticao: continue
        if foco == btnFechar: break
        if foco == edt: procurar()
        elif foco == btnDesc: lerDescricao()
        else: seguirAtual()
        continue
      if msg.message == WM_KEYDOWN and foco == lst and msg.wParam == ord('D').WPARAM:
        lerDescricao()
        continue
    if msg.message == WM_LBUTTONUP:
      if msg.hwnd == btnFechar: break
      if msg.hwnd == btnSeguir:
        seguirAtual()
        continue
      if msg.hwnd == btnDesc:
        lerDescricao()
        continue
    if msg.message == WM_LBUTTONDBLCLK and msg.hwnd == lst:
      seguirAtual()
      continue
    if msg.message == WM_SYSCOMMAND and msg.wParam == SC_CLOSE: break
    if IsDialogMessage(dlg, msg.addr) != 0:
      if msg.message == WM_KEYDOWN and foco == lst and
         msg.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM, VK_HOME.WPARAM, VK_END.WPARAM, VK_PRIOR.WPARAM, VK_NEXT.WPARAM]:
        atualizarBotaoSeguir()
        if not leitorDeTelaAtivo():
          let i = atual()
          if i >= 0: falar(linhaAchado(achados[i]))
      elif msg.message == WM_KEYDOWN and msg.wParam == VK_TAB and not leitorDeTelaAtivo():
        let nf = GetFocus()
        if nf == edt: falar("Nome ou assunto do canal")
        elif nf == lst:
          let i = atual()
          falar(if i >= 0: linhaAchado(achados[i]) else: getWinText(lblRes))
        elif nf in [btnSeguir, btnDesc, btnFechar]: falar(getWinText(nf))
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)

  buscaLista = 0
  buscaLblRes = 0
  buscaBtnSeguir = 0
  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)
