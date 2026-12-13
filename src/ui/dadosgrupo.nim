## Tela "Dados do grupo" (Enter ou clique no cabeçalho de um grupo, Ctrl+I ou "Dados do grupo" no Mais opções),
## o menu de cada membro, a janela "Permissões do grupo" e a caixa de texto de nome/descrição/etiqueta.
## Só a interface: o QUE aparece vem de gruporegras.nim (ViewModels e flags); o que precisa do resto do
## programa (conversar, ligar, adicionar membros, sair...) volta para quem chamou pelos callbacks.
##
## Teclado: a tela tem três listas, uma embaixo da outra: Grupo (nome, descrição, temporárias...), Membros e
## Opções (Sair e Denunciar). Setas andam dentro da lista; Tab / Shift+Tab passam para a próxima / anterior;
## Enter (ou Espaço) aciona; Esc fecha e quem chamou devolve o foco à origem. As janelinhas (texto,
## permissões) usam a base modal de dadoscontato.nim: Tab / Shift+Tab sem dar a volta, Esc cancela.
## O que vai ao servidor (nome, descrição, permissões, temporárias, link) sai por grupoacoes.nim.
import winim/lean
import std/strutils
import acessibilidade, winutil, msgmenu, gruporegras, dadoscontato, grupoacoes, convmenu

type
  AcoesDadosGrupo* = object
    ## Cada proc devolve true para fechar a tela antes de seguir (ex.: abrir outra conversa ou outro diálogo).
    adicionarMembros*: proc (dlg: HWND): bool
    sairDoGrupo*: proc (dlg: HWND): bool
    membro*: proc (dlg: HWND, acao: AcaoMembro, p: ParticipanteGrupoUI): bool

const
  ID_TXT_EDIT = 7201
  ID_TXT_OK = 7202
  ID_TXT_CANCEL = 7203
  ID_PERM_BASE = 7300
  ID_PERM_OK = 7310
  ID_PERM_CANCEL = 7311
  BASE_MEMBRO = 3600

# ---------------------------------------------------------------------------------------------
# Caixa de texto curta (nome do grupo, descrição, etiqueta de membro)
# ---------------------------------------------------------------------------------------------

proc pedirTextoCurto*(pai: HWND, titulo, rotulo, inicial: string, limite: int, texto: var string,
                      multilinha = false): bool =
  ## Rótulo, campo (com limite de caracteres), Salvar e Cancelar. Enter no campo salva; Esc cancela.
  ## `multilinha` (descrição do grupo): Enter quebra a linha e Tab vai para Salvar.
  let altCampo = if multilinha: 110 else: 28
  let dlg = criarDialogoModal(pai, titulo, 460, 142 + altCampo)
  if dlg == 0: return false
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let font = fontePadraoDialogo()
  discard criarControleDlg(dlg, "STATIC", rotulo, 0, 12, 12, cw - 24, 20, 0, font)
  let estilo = if multilinha: WS_TABSTOP or WS_VSCROLL or (ES_MULTILINE or ES_WANTRETURN or ES_AUTOVSCROLL).DWORD
               else: WS_TABSTOP or ES_AUTOHSCROLL.DWORD
  let ed = criarControleDlg(dlg, "EDIT", (if multilinha: inicial.replace("\r\n", "\n").replace("\n", "\r\n") else: inicial),
                            estilo, 12, 36, cw - 24, altCampo, ID_TXT_EDIT, font, WS_EX_CLIENTEDGE)
  discard SendMessageW(ed, EM_LIMITTEXT, limite.WPARAM, 0)
  discard SendMessageW(ed, EM_SETSEL, 0, -1)
  let larg = (cw - 36) div 2
  let yBtn = 52 + altCampo
  let btnOk = criarControleDlg(dlg, "BUTTON", "Salvar", WS_TABSTOP or BS_PUSHBUTTON, 12, yBtn, larg, 34, ID_TXT_OK, font)
  let btnCancel = criarControleDlg(dlg, "BUTTON", "Cancelar", WS_TABSTOP or BS_PUSHBUTTON,
                                   24 + larg, yBtn, larg, 34, ID_TXT_CANCEL, font)
  discard SetFocus(ed)
  falar(titulo & ". " & rotulo & (if inicial.len > 0: ": " & inicial else: ", vazio") & "." &
        (if multilinha: " Enter quebra a linha; Tab vai para Salvar." else: ""))

  var salvar = false
  var lido = ""                      # lido antes de a janela ser destruída
  proc fechar(comSalvar: bool): ResultadoTecla =
    salvar = comSalvar
    if comSalvar: lido = getWinText(ed).replace("\r\n", "\n").strip()
    rtFechar
  rodarModal(pai, dlg, @[ed, btnOk, btnCancel], proc (m: MSG, foco: HWND): ResultadoTecla =
    if multilinha and foco == ed and m.message in [WM_CHAR.UINT, WM_KEYDOWN.UINT] and m.wParam == VK_RETURN.WPARAM:
      return rtSeguir                # o campo de várias linhas recebe o Enter (nova linha)
    if m.message == WM_CHAR and m.wParam == VK_RETURN.WPARAM: return rtConsumida
    if m.message == WM_KEYDOWN and (m.wParam == VK_RETURN or (m.wParam == VK_SPACE and foco != ed)):
      if not teclaNova(m): return rtConsumida
      if foco == btnCancel: return fechar(false)
      return fechar(true)          # Enter no campo ou em Salvar
    if m.message == WM_LBUTTONUP and (m.hwnd == btnOk or m.hwnd == btnCancel):
      return fechar(m.hwnd == btnOk)
    rtSeguir)
  if salvar: texto = lido
  else: falar("Cancelado.")
  salvar

# ---------------------------------------------------------------------------------------------
# Permissões do grupo
# ---------------------------------------------------------------------------------------------

proc editarPermissoesGrupo*(pai: HWND, perm: var PermissoesGrupoUI): bool =
  ## Como no WhatsApp: "Os membros podem" (3 caixas) e "Os admins podem" (1 caixa). Espaço marca/desmarca,
  ## Salvar aplica, Esc ou Cancelar descartam. Devolve true se salvou (perm fica com os valores novos).
  let dlg = criarDialogoModal(pai, "Permissões do grupo", 480, 300)
  if dlg == 0: return false
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let font = fontePadraoDialogo()
  discard criarControleDlg(dlg, "STATIC", "Os membros podem:", 0, 12, 10, cw - 24, 20, 0, font)
  let chkEditar = mkCheck(dlg, "Editar configurações do grupo", 12, 32, cw - 24, 26, ID_PERM_BASE,
                          perm.membrosEditamConfig, font)
  let chkEnviar = mkCheck(dlg, "Enviar mensagens", 12, 60, cw - 24, 26, ID_PERM_BASE + 1,
                          perm.membrosEnviamMensagens, font)
  let chkAdicionar = mkCheck(dlg, "Adicionar outros membros", 12, 88, cw - 24, 26, ID_PERM_BASE + 2,
                             perm.membrosAdicionam, font)
  discard criarControleDlg(dlg, "STATIC", "Os admins podem:", 0, 12, 124, cw - 24, 20, 0, font)
  let chkAprovar = mkCheck(dlg, "Aprovar novos membros", 12, 146, cw - 24, 26, ID_PERM_BASE + 3,
                           perm.aprovarNovos, font)
  let larg = (cw - 36) div 2
  let btnOk = criarControleDlg(dlg, "BUTTON", "Salvar", WS_TABSTOP or BS_PUSHBUTTON, 12, 196, larg, 36, ID_PERM_OK, font)
  let btnCancel = criarControleDlg(dlg, "BUTTON", "Cancelar", WS_TABSTOP or BS_PUSHBUTTON,
                                   24 + larg, 196, larg, 36, ID_PERM_CANCEL, font)
  discard SetFocus(chkEditar)
  falar("Permissões do grupo. " & (if perm.conhecidas: "" else:
        "As configurações atuais ainda não foram carregadas; as caixas mostram o padrão. ") &
        (if perm.extrasConhecidas: "" else: "Adicionar outros membros e Aprovar novos membros mostram o padrão; " &
         "só serão alterados se você mudar a caixa. ") & "Os membros podem:")

  var salvar = false
  var lido: PermissoesGrupoUI        # lido antes de a janela ser destruída
  let (conhecidas, extras) = (perm.conhecidas, perm.extrasConhecidas)   # `perm` (var) não entra no closure
  proc fechar(comSalvar: bool): ResultadoTecla =
    salvar = comSalvar
    if comSalvar:
      lido = PermissoesGrupoUI(membrosEditamConfig: isChecked(chkEditar), membrosEnviamMensagens: isChecked(chkEnviar),
                               membrosAdicionam: isChecked(chkAdicionar), aprovarNovos: isChecked(chkAprovar),
                               conhecidas: conhecidas, extrasConhecidas: extras)
    rtFechar
  rodarModal(pai, dlg, @[chkEditar, chkEnviar, chkAdicionar, chkAprovar, btnOk, btnCancel],
    proc (m: MSG, foco: HWND): ResultadoTecla =
      if m.message == WM_KEYDOWN and m.wParam == VK_RETURN:
        if not teclaNova(m): return rtConsumida
        return fechar(foco != btnCancel)      # Enter numa caixa ou em Salvar: salva
      if m.message == WM_KEYDOWN and m.wParam == VK_SPACE and (foco == btnOk or foco == btnCancel):
        if not teclaNova(m): return rtConsumida
        return fechar(foco == btnOk)
      if m.message == WM_LBUTTONUP and (m.hwnd == btnOk or m.hwnd == btnCancel):
        return fechar(m.hwnd == btnOk)
      rtSeguir)
  if salvar: perm = lido
  else: falar("Cancelado.")
  salvar

# ---------------------------------------------------------------------------------------------
# Menu de um membro (Enter sobre ele na lista)
# ---------------------------------------------------------------------------------------------

proc rotuloAcaoMembro(a: AcaoMembro): string =
  case a
  of ambConversar: "Conversar"
  of ambLigar: "Ligar"
  of ambVideo: "Vídeo"
  of ambDados: "Dados do contato"
  of ambAdicionarContato: "Adicionar aos contatos"
  of ambTornarAdmin: "Tornar admin do grupo"
  of ambRemoverAdmin: "Remover da lista de admins"
  of ambRemoverDoGrupo: "Remover do grupo"
  of ambNenhuma: ""

proc escolherAcaoMembro*(pai, ancora: HWND, ui: GrupoPerfilUI, p: ParticipanteGrupoUI): AcaoMembro =
  ## Só as ações permitidas; nome e número do membro são falados ao abrir (linhas informativas desabilitadas
  ## eram lidas como "indisponível" pelo leitor de tela). Esc = ambNenhuma.
  let acoes = acoesMembro(ui, p)
  if acoes.len == 0: return ambNenhuma
  let hMenu = CreatePopupMenu()
  let nome = nomeDoMembro(p)
  for a in acoes:
    discard AppendMenuW(hMenu, MF_STRING, (BASE_MEMBRO + ord(a)).UINT_PTR, rotuloAcaoMembro(a))
  let numero = if p.numeroFormatado.len > 0 and p.numeroFormatado notin nome: ", " & p.numeroFormatado else: ""
  falar("Opções do membro " & nome & numero & ".")
  let cmd = mostrarPopup(pai, hMenu, ancora, semVolta = true)
  if cmd > BASE_MEMBRO and cmd <= BASE_MEMBRO + ord(high(AcaoMembro)): AcaoMembro(cmd - BASE_MEMBRO)
  else: ambNenhuma

# ---------------------------------------------------------------------------------------------
# Tela "Dados do grupo"
# ---------------------------------------------------------------------------------------------

proc textoTopo(ui: GrupoPerfilUI, it: ItemTopoGrupo): string =
  case it
  of itgNome: ui.nome
  of itgEditarNome: "Editar nome"
  of itgSubtitulo: "Grupo · " & textoContagemMembros(ui.participantes.len)
  of itgDescricao: "Descrição: " & ui.descricao.replace("\r\n", " ").replace('\n', ' ')
  of itgEditarDescricao:
    if ui.descricaoCarregada and ui.descricao.strip().len == 0: "Adicionar descrição ao grupo" else: "Editar descrição"
  of itgStatus: "Status"
  of itgCompartilhar: "Compartilhar link de convite"
  of itgTemporarias:
    "Mensagens temporárias" & (if ui.temporaria != dtNenhuma: ": " & textoTemporaria(ui.temporaria) else: "")
  of itgPermissoes: "Permissões do grupo"

proc textoRodape(it: ItemRodapeGrupo): string =
  case it
  of irgSairGrupo: "Sair do grupo"
  of irgDenunciarGrupo: "Denunciar grupo"

proc textoLinhaMembro(ui: GrupoPerfilUI, l: LinhaMembro): string =
  case l.tipo
  of tlmAdicionarMembros: "Adicionar membros"
  of tlmMembro: textoMembro(ui.participantes[l.indice])
  of tlmEtiquetaVoce: textoEtiquetaVoce(ui.participantes[l.indice])

proc textoLinhaGrupo(ui: GrupoPerfilUI, l: LinhaDadosGrupo): string =
  case l.tipo
  of ldgTopo: textoTopo(ui, l.topo)
  of ldgTituloMembros:
    if ui.participantes.len > 0: textoContagemMembros(ui.participantes.len) else: "Membros: carregando..."
  of ldgMembro: textoLinhaMembro(ui, l.membro)
  of ldgRodape: textoRodape(l.rodape)

type AtualizacaoGrupo* = proc (): tuple[mudou: bool, ui: GrupoPerfilUI]
  ## Relida enquanto a tela está aberta: mudou = true quando o servidor mandou o grupo de novo.

proc mostrarDadosGrupo*(pai: HWND, uiInicial: GrupoPerfilUI, acoes: AcoesDadosGrupo,
                        atualizado: AtualizacaoGrupo = nil) =
  ## Três listas (Grupo, Membros, Opções), para não ter de passar por todos os membros até chegar a Sair.
  ## A contagem de membros vira o nome da lista de membros. Linhas sem permissão não são criadas.
  ## Com `atualizado`, a tela acompanha o servidor (membro removido/adicionado, admin, nome...) sem fechar.
  var ui = uiInicial
  var linhasSecao: array[SecaoDadosGrupo, seq[LinhaDadosGrupo]]
  var nomeMembros = ""
  proc montarSecoes(): seq[SecaoLista] =
    for s in SecaoDadosGrupo: linhasSecao[s].setLen(0)
    for l in linhasDadosGrupo(ui):
      if l.tipo == ldgTituloMembros: continue
      linhasSecao[secaoDaLinha(l)].add l
    nomeMembros = if ui.participantes.len > 0: textoContagemMembros(ui.participantes.len) else: "Membros: carregando..."
    for s in SecaoDadosGrupo:
      var sec = SecaoLista(nome: (case s
                                  of sdgGrupo: "Grupo"
                                  of sdgMembros: nomeMembros
                                  of sdgOpcoes: "Opções"))
      for l in linhasSecao[s]: sec.textos.add textoLinhaGrupo(ui, l)
      result.add sec
  let secoes = montarSecoes()
  var recarregar: proc (): seq[SecaoLista] = nil
  if atualizado != nil:
    recarregar = proc (): seq[SecaoLista] =
      let a = atualizado()
      if not a.mudou: return
      ui = a.ui
      montarSecoes()

  proc acionarTopo(dlg: HWND, it: ItemTopoGrupo) =
    var novo = ""
    case it
    of itgNome, itgSubtitulo, itgDescricao: falar(textoTopo(ui, it))   # só leitura
    of itgEditarNome:
      if pedirTextoCurto(dlg, "Editar nome", "Nome do grupo", ui.nome, LIMITE_NOME_GRUPO, novo):
        salvarNomeGrupo(ui.id, novo)
    of itgEditarDescricao:
      if podeEditarDescricaoAgora(ui) and pedirTextoCurto(dlg, textoTopo(ui, itgEditarDescricao), "Descrição do grupo", ui.descricao,
                         LIMITE_DESCRICAO_GRUPO, novo, multilinha = true):
        salvarDescricaoGrupo(ui.id, novo)
    of itgCompartilhar: compartilharLinkGrupo(ui.id)
    of itgTemporarias:
      if not ui.podeEditarDadosGrupo:
        falar(textoTopo(ui, it) & ". Só admins podem mudar neste grupo.")
      else:
        let d = escolherDuracaoTemporaria(dlg, GetFocus(), ui.temporaria)
        if d != dtNenhuma: definirMensagensTemporarias(ui.id, d)
    of itgPermissoes:
      var perm = ui.permissoes
      let antes = perm
      if editarPermissoesGrupo(dlg, perm): salvarPermissoesGrupo(ui.id, antes, perm)
    of itgStatus: executarTopoGrupoPendente(it)

  proc acionarMembro(dlg: HWND, l: LinhaMembro): bool =
    case l.tipo
    of tlmAdicionarMembros: return acoes.adicionarMembros(dlg)
    of tlmEtiquetaVoce:
      var novo = ""
      let p = ui.participantes[l.indice]
      if pedirTextoCurto(dlg, "Etiqueta de membro", "Etiqueta (até " & $LIMITE_ETIQUETA_MEMBRO &
                         " caracteres; vazia remove)", p.etiqueta, LIMITE_ETIQUETA_MEMBRO, novo):
        salvarEtiquetaMembro(ui.id, novo)
    of tlmMembro:
      let p = ui.participantes[l.indice]
      if p.ehVoce:
        falar(textoMembro(p))
        return false
      let acao = escolherAcaoMembro(dlg, GetFocus(), ui, p)
      if acao != ambNenhuma: return acoes.membro(dlg, acao, p)
    false

  mostrarSecoesAcionaveis(pai, "Dados do grupo", secoes,
    proc (dlg: HWND, secao, i: int): tuple[fechar: bool, novoTexto: string] =
      if i >= linhasSecao[SecaoDadosGrupo(secao)].len: return
      let l = linhasSecao[SecaoDadosGrupo(secao)][i]
      case l.tipo
      of ldgTopo: acionarTopo(dlg, l.topo)
      of ldgTituloMembros: falar(nomeMembros)
      of ldgMembro: result.fechar = acionarMembro(dlg, l.membro)
      of ldgRodape:
        case l.rodape
        of irgSairGrupo: result.fechar = acoes.sairDoGrupo(dlg)
        of irgDenunciarGrupo: denunciarGrupo(ui.id),
    recarregar)
