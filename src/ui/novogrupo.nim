## Telas "Novo grupo" e "Nova comunidade" (Mais opções da tela inicial), no fluxo do WhatsApp, e o seletor
## com pesquisa e marcação que elas usam (também o de "Adicionar membros" de um grupo existente):
##   Novo grupo:       escolher membros (pesquisa + lista) -> nome do grupo -> Criar grupo.
##   Nova comunidade:  nome e descrição -> grupos a incluir (opcional) -> Criar comunidade.
## Aqui fica só a interface: as regras (limites, mínimo de membros, quais grupos entram) estão em
## gruporegras.nim e o envio ao servidor em grupoacoes.nim (quem chama decide o que fazer com o resultado).
##
## Teclado: Tab / Shift+Tab andam pelos controles (sem dar a volta); na lista, Espaço marca ou desmarca;
## Enter avança; seta para baixo na pesquisa vai à lista e seta para cima no 1º item volta à pesquisa;
## Esc no 1º passo cancela e no 2º volta ao anterior. Nada é enviado antes do último botão (Criar grupo /
## Criar comunidade).
import winim/lean
import std/strutils
import acessibilidade, winutil, dadoscontato, gruporegras, contatos, mencoes

type
  ItemMarcavel* = object
    id*: string                  ## o que volta para quem chamou (número do contato ou id do grupo)
    texto*: string               ## o que a lista mostra e o leitor de tela lê
    busca: string                ## texto normalizado (nome sem acento + dígitos) para a pesquisa

  ResultadoTela = enum
    rtlAvancar, rtlVoltar, rtlCancelar

const
  ID_NG_BUSCA = 7501
  ID_NG_LISTA = 7502
  ID_NG_AVANCAR = 7503
  ID_NG_VOLTAR = 7504
  ID_NG_NOME = 7505
  ID_NG_DESCRICAO = 7506
  PREFIXO_MARCADO = "Selecionado, "

proc itemMarcavel*(id, texto: string, digitos = ""): ItemMarcavel =
  ItemMarcavel(id: id, texto: texto, busca: normalizarTextoBusca(texto) & " " & digitos)

# ---------------------------------------------------------------------------------------------
# Lista com pesquisa e marcação (membros do grupo, grupos da comunidade)
# ---------------------------------------------------------------------------------------------

proc escolherMarcados(pai: HWND, titulo, rotuloLista, rotuloAvancar, rotuloVoltar: string,
                      itens: seq[ItemMarcavel], marcados: var seq[string],
                      erroQtd: proc (n: int): string, escVolta: bool): ResultadoTela =
  ## `marcados` (ids) entra e sai: voltar da tela seguinte reabre com a mesma escolha.
  ## `erroQtd` (opcional) recusa o avanço com a quantidade marcada. `escVolta`: Esc = Voltar (2º passo).
  let dlg = criarDialogoModal(pai, titulo, 480, 470)
  if dlg == 0: return rtlCancelar
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  let font = fontePadraoDialogo()
  discard criarControleDlg(dlg, "STATIC", "Pesquisar nome ou número", 0, 12, 10, cw - 24, 20, 0, font)
  let edBusca = criarControleDlg(dlg, "EDIT", "", WS_TABSTOP or ES_AUTOHSCROLL.DWORD,
                                 12, 32, cw - 24, 28, ID_NG_BUSCA, font, WS_EX_CLIENTEDGE)
  let lblLista = criarControleDlg(dlg, "STATIC", rotuloLista, 0, 12, 68, cw - 24, 20, 0, font)
  let lst = criarControleDlg(dlg, "LISTBOX", rotuloLista, WS_TABSTOP or WS_VSCROLL or LBS_NOINTEGRALHEIGHT or
                             LBS_NOTIFY, 12, 90, cw - 24, ch - 180, ID_NG_LISTA, font, WS_EX_CLIENTEDGE)
  let lblQtd = criarControleDlg(dlg, "STATIC", "", 0, 12, ch - 84, cw - 24, 20, 0, font)
  let larg = (cw - 36) div 2
  let btnAvancar = criarControleDlg(dlg, "BUTTON", rotuloAvancar, WS_TABSTOP or BS_PUSHBUTTON,
                                    12, ch - 56, larg, 36, ID_NG_AVANCAR, font)
  let btnVoltar = criarControleDlg(dlg, "BUTTON", rotuloVoltar, WS_TABSTOP or BS_PUSHBUTTON,
                                   24 + larg, ch - 56, larg, 36, ID_NG_VOLTAR, font)
  discard lblLista

  var visiveis: seq[int]                     # índices em `itens` na ordem da lista
  var marc = newSeq[bool](itens.len)
  for i, it in itens:
    if it.id in marcados: marc[i] = true

  proc qtd(): int =
    for b in marc:
      if b: inc result

  proc linha(i: int): string = (if marc[i]: PREFIXO_MARCADO else: "") & itens[i].texto

  proc atualizarQtd() = setWinText(lblQtd, textoSelecionados(qtd()))

  proc preencher() =
    let q = normalizarTextoBusca(getWinText(edBusca).strip())
    var qDig = ""
    for c in getWinText(edBusca):
      if c in Digits: qDig.add c
    visiveis.setLen(0)
    discard SendMessageW(lst, WM_SETREDRAW, 0, 0)
    discard SendMessageW(lst, LB_RESETCONTENT, 0, 0)
    for i, it in itens:
      if q.len > 0 and q notin it.busca and (qDig.len < 3 or qDig notin it.busca): continue
      visiveis.add i
      listaAdicionar(lst, linha(i))
    if visiveis.len == 0:
      # Nunca vazia (o leitor de tela diria "desconhecido"): linha só informativa.
      listaAdicionar(lst, if itens.len == 0: "Nenhum item disponível." else: "Nenhum resultado.")
    discard SendMessageW(lst, LB_SETCURSEL, 0, 0)
    discard SendMessageW(lst, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(lst, nil, TRUE)

  proc alternarAtual() =
    let r = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
    if r < 0 or r >= visiveis.len: return
    let i = visiveis[r]
    marc[i] = not marc[i]
    listaSubstituir(lst, r, linha(i))
    discard SendMessageW(lst, LB_SETCURSEL, r.WPARAM, 0)
    atualizarQtd()
    falar((if marc[i]: "Selecionado, " else: "Desmarcado, ") & itens[i].texto)

  var resultado = rtlCancelar
  proc tentarAvancar(): ResultadoTecla =
    let erro = if erroQtd != nil: erroQtd(qtd()) else: ""
    if erro.len > 0:
      falar(erro)
      return rtConsumida
    resultado = rtlAvancar
    rtFechar

  preencher()
  atualizarQtd()
  discard SetFocus(edBusca)
  if not leitorDeTelaAtivo(): falar(titulo & ". Pesquisar nome ou número.")
  var buscaAntes = ""

  rodarModal(pai, dlg, @[edBusca, lst, btnAvancar, btnVoltar], proc (m: MSG, foco: HWND): ResultadoTecla =
    if m.message == WM_CHAR and m.wParam in [VK_RETURN.WPARAM, 10.WPARAM]: return rtConsumida
    if m.message == WM_CHAR and m.wParam == VK_SPACE.WPARAM and foco == lst: return rtConsumida
    if escVolta and m.message == WM_KEYDOWN and m.wParam == VK_ESCAPE:
      resultado = rtlVoltar
      return rtFechar
    if m.message == WM_KEYDOWN:
      if foco == edBusca and m.wParam == VK_DOWN:
        if visiveis.len > 0: discard SetFocus(lst)
        else: falar("Nenhum resultado.")
        return rtConsumida
      if foco == lst and m.wParam == VK_UP and SendMessageW(lst, LB_GETCURSEL, 0, 0).int <= 0:
        discard SetFocus(edBusca)
        return rtConsumida
      if foco == lst and m.wParam == VK_SPACE:
        if teclaNova(m): alternarAtual()
        return rtConsumida
      if m.wParam == VK_RETURN or (m.wParam == VK_SPACE and foco in [btnAvancar, btnVoltar]):
        if not teclaNova(m): return rtConsumida
        if foco == btnVoltar:
          resultado = rtlVoltar
          return rtFechar
        return tentarAvancar()
    if m.message == WM_LBUTTONDBLCLK and m.hwnd == lst:
      alternarAtual()
      return rtConsumida
    if m.message == WM_LBUTTONUP and m.hwnd == btnAvancar: return tentarAvancar()
    if m.message == WM_LBUTTONUP and m.hwnd == btnVoltar:
      resultado = rtlVoltar
      return rtFechar
    rtSeguir,
    proc (m: MSG) =
      let atual = getWinText(edBusca)
      if atual != buscaAntes:                # pesquisa mudou: refiltra e diz quantos sobraram
        buscaAntes = atual
        preencher()
        if not leitorDeTelaAtivo():          # com leitor, a seta para baixo já diz se há resultado
          falar(if visiveis.len == 1: "1 resultado." elif visiveis.len == 0: "Nenhum resultado."
                else: $visiveis.len & " resultados.")
      falarItemSemLeitor(m, lst))

  marcados.setLen(0)
  for i, b in marc:
    if b: marcados.add itens[i].id
  resultado

proc escolherVarios*(pai: HWND, titulo, rotuloLista, rotuloConfirmar: string, itens: seq[ItemMarcavel],
                     erroQtd: proc (n: int): string): seq[string] =
  ## Um passo só (ex.: "Adicionar membros" de um grupo existente): ids marcados, ou vazio se cancelou.
  var marcados: seq[string]
  if escolherMarcados(pai, titulo, rotuloLista, rotuloConfirmar, "Cancelar", itens, marcados, erroQtd,
                      escVolta = false) == rtlAvancar:
    result = marcados

# ---------------------------------------------------------------------------------------------
# Formulário curto: nome (e descrição, na comunidade)
# ---------------------------------------------------------------------------------------------

proc pedirNomeEDescricao(pai: HWND, titulo, rotuloNome: string, limiteNome: int, nome, descricao: var string,
                         comDescricao: bool, rotuloAvancar, rotuloVoltar, oQue: string,
                         escVolta: bool): ResultadoTela =
  ## Nome (obrigatório) e, se `comDescricao`, descrição opcional de várias linhas (Enter quebra a linha nela).
  let altDesc = if comDescricao: 120 else: 0
  let dlg = criarDialogoModal(pai, titulo, 460, 150 + altDesc + (if comDescricao: 28 else: 0))
  if dlg == 0: return rtlCancelar
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let font = fontePadraoDialogo()
  discard criarControleDlg(dlg, "STATIC", rotuloNome, 0, 12, 10, cw - 24, 20, 0, font)
  let edNome = criarControleDlg(dlg, "EDIT", nome, WS_TABSTOP or ES_AUTOHSCROLL.DWORD,
                                12, 32, cw - 24, 28, ID_NG_NOME, font, WS_EX_CLIENTEDGE)
  discard SendMessageW(edNome, EM_LIMITTEXT, limiteNome.WPARAM, 0)
  var edDesc: HWND = 0
  var y = 70
  if comDescricao:
    discard criarControleDlg(dlg, "STATIC", "Descrição (opcional)", 0, 12, y, cw - 24, 20, 0, font)
    edDesc = criarControleDlg(dlg, "EDIT", descricao.replace("\n", "\r\n"),
                              WS_TABSTOP or WS_VSCROLL or (ES_MULTILINE or ES_WANTRETURN or ES_AUTOVSCROLL).DWORD,
                              12, y + 22, cw - 24, altDesc, ID_NG_DESCRICAO, font, WS_EX_CLIENTEDGE)
    discard SendMessageW(edDesc, EM_LIMITTEXT, LIMITE_DESCRICAO_COMUNIDADE.WPARAM, 0)
    y += 22 + altDesc + 8
  let larg = (cw - 36) div 2
  let btnAvancar = criarControleDlg(dlg, "BUTTON", rotuloAvancar, WS_TABSTOP or BS_PUSHBUTTON,
                                    12, y + 10, larg, 36, ID_NG_AVANCAR, font)
  let btnVoltar = criarControleDlg(dlg, "BUTTON", rotuloVoltar, WS_TABSTOP or BS_PUSHBUTTON,
                                   24 + larg, y + 10, larg, 36, ID_NG_VOLTAR, font)
  discard SetFocus(edNome)
  discard SendMessageW(edNome, EM_SETSEL, 0, -1)
  if not leitorDeTelaAtivo(): falar(titulo & ". " & rotuloNome & ".")

  var resultado = rtlCancelar
  var lidoNome, lidoDesc = ""
  proc tentarAvancar(): ResultadoTecla =
    let n = getWinText(edNome).strip()
    let erro = erroNomeNovo(n, oQue)
    if erro.len > 0:
      falar(erro)
      discard SetFocus(edNome)
      return rtConsumida
    lidoNome = n
    if edDesc != 0: lidoDesc = getWinText(edDesc).replace("\r\n", "\n").strip()
    resultado = rtlAvancar
    rtFechar

  var ordem = @[edNome]
  if edDesc != 0: ordem.add edDesc
  ordem.add btnAvancar
  ordem.add btnVoltar
  rodarModal(pai, dlg, ordem, proc (m: MSG, foco: HWND): ResultadoTecla =
    if edDesc != 0 and foco == edDesc and m.message in [WM_CHAR.UINT, WM_KEYDOWN.UINT] and
       m.wParam == VK_RETURN.WPARAM:
      return rtSeguir                        # descrição: Enter quebra a linha
    if escVolta and m.message == WM_KEYDOWN and m.wParam == VK_ESCAPE:
      resultado = rtlVoltar
      return rtFechar
    if m.message == WM_CHAR and m.wParam in [VK_RETURN.WPARAM, 10.WPARAM]: return rtConsumida
    if m.message == WM_KEYDOWN and (m.wParam == VK_RETURN or
                                    (m.wParam == VK_SPACE and foco in [btnAvancar, btnVoltar])):
      if not teclaNova(m): return rtConsumida
      if foco == btnVoltar:
        resultado = rtlVoltar
        return rtFechar
      return tentarAvancar()
    if m.message == WM_LBUTTONUP and m.hwnd == btnAvancar: return tentarAvancar()
    if m.message == WM_LBUTTONUP and m.hwnd == btnVoltar:
      resultado = rtlVoltar
      return rtFechar
    rtSeguir)
  if resultado == rtlAvancar:
    nome = lidoNome
    descricao = lidoDesc
  resultado

# ---------------------------------------------------------------------------------------------
# Fluxos
# ---------------------------------------------------------------------------------------------

proc fluxoNovoGrupo*(pai: HWND, contatos: seq[ItemContatoUi]): tuple[ok: bool, nome: string, membros: seq[string]] =
  ## Membros -> nome. "Voltar" no nome reabre os membros com a mesma escolha. Nada é enviado aqui.
  var itens: seq[ItemMarcavel]
  for c in prepararContatosSalvos(contatos):
    let id = if c.item.digitos.len >= 8: c.item.digitos else: c.item.jid
    if id.len > 0: itens.add itemMarcavel(id, c.item.nomeCompleto, c.item.digitos)
  if itens.len == 0:
    falar("Nenhum contato salvo carregado ainda. Tente de novo em instantes.")
    return
  var marcados: seq[string]
  var nome = ""
  var desc = ""
  while true:
    if escolherMarcados(pai, "Novo grupo: adicionar membros", "Contatos", "Avançar", "Cancelar",
                        itens, marcados, erroMembrosNovoGrupo, escVolta = false) != rtlAvancar:
      return
    let titulo = "Novo grupo, " & (if marcados.len == 1: "1 membro" else: $marcados.len & " membros")
    case pedirNomeEDescricao(pai, titulo, "Nome do grupo", LIMITE_NOME_GRUPO, nome, desc, false,
                             "Criar grupo", "Voltar", "do grupo", escVolta = true)
    of rtlAvancar: return (true, nome, marcados)
    of rtlVoltar: continue
    of rtlCancelar: return

proc fluxoNovaComunidade*(pai: HWND, grupos: seq[tuple[id, nome: string]]):
    tuple[ok: bool, nome, descricao: string, grupos: seq[string]] =
  ## Nome e descrição -> grupos a incluir (opcional; só grupos de que você é admin). Sem grupos que possam
  ## entrar, o primeiro passo já cria a comunidade.
  var itens: seq[ItemMarcavel]
  for g in grupos: itens.add itemMarcavel(g.id, g.nome)
  var nome, desc = ""
  var marcados: seq[string]
  while true:
    let r = pedirNomeEDescricao(pai, "Nova comunidade", "Nome da comunidade", LIMITE_NOME_COMUNIDADE, nome, desc,
                                true, (if itens.len > 0: "Avançar" else: "Criar comunidade"), "Cancelar",
                                "da comunidade", escVolta = false)
    if r != rtlAvancar: return
    if itens.len == 0: return (true, nome, desc, marcados)
    case escolherMarcados(pai, "Nova comunidade: adicionar grupos existentes", "Grupos de que você é admin",
                          "Criar comunidade", "Voltar", itens, marcados, nil, escVolta = true)
    of rtlAvancar: return (true, nome, desc, marcados)
    of rtlVoltar: continue
    of rtlCancelar: return
