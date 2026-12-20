## Tela "Dados do grupo" (Enter ou clique no cabeçalho de um grupo, Ctrl+I ou "Dados do grupo" no Mais opções),
## o menu de cada membro, a janela "Permissões do grupo" e a caixa de texto de nome/descrição/etiqueta.
## Só a interface: o QUE aparece vem de group_rules.nim (ViewModels e flags); o que precisa do resto do
## programa (conversar, ligar, adicionar membros, sair...) volta para quem chamou pelos callbacks.
##
## Teclado: a tela tem duas listas, Grupo (nome e descrição) e Membros, e embaixo os botões de Opções (editar,
## adicionar membros, temporárias, sair...) e Fechar. Setas andam dentro da parte; Tab / Shift+Tab passam adiante;
## Enter (ou Espaço) aciona; Esc fecha e quem chamou devolve o foco à origem. As janelinhas (texto,
## permissões) usam a base modal de contact_details.nim: Tab / Shift+Tab sem dar a volta, Esc cancela.
## O que vai ao servidor (nome, descrição, permissões, temporárias, link) sai por group_actions.nim.
import winim/lean
import std/strutils
import accessibility, winutil, message_popup, group_rules, contact_details, group_actions, chat_menus, join_requests, i18n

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
                      multilinha = false, rotuloOk = "", senha = false): bool =
  ## Rótulo, campo (com limite de caracteres), Salvar e Cancelar. Enter no campo salva; Esc cancela.
  ## `multilinha` (descrição do grupo): Enter quebra a linha e Tab vai para Salvar.
  ## `rotuloOk`: outro nome para o botão Salvar (ex.: "Abrir"); vazio = Salvar.
  let altCampo = if multilinha: 110 else: 28
  let dlg = criarDialogoModal(pai, titulo, 460, 142 + altCampo)
  if dlg == 0: return false
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let font = fontePadraoDialogo()
  discard criarControleDlg(dlg, "STATIC", rotulo, 0, 12, 12, cw - 24, 20, 0, font)
  let estilo = if multilinha: WS_TABSTOP or WS_VSCROLL or (ES_MULTILINE or ES_WANTRETURN or ES_AUTOVSCROLL or ES_AUTOHSCROLL).DWORD
               elif senha: WS_TABSTOP or (ES_AUTOHSCROLL or ES_PASSWORD).DWORD   # o leitor não lê o que se digita
               else: WS_TABSTOP or ES_AUTOHSCROLL.DWORD
  let ed = criarControleDlg(dlg, "EDIT", (if multilinha: inicial.replace("\r\n", "\n").replace("\n", "\r\n") else: inicial),
                            estilo, 12, 36, cw - 24, altCampo, ID_TXT_EDIT, font, WS_EX_CLIENTEDGE)
  discard SendMessageW(ed, EM_LIMITTEXT, limite.WPARAM, 0)
  discard SendMessageW(ed, EM_SETSEL, 0, -1)
  let larg = (cw - 36) div 2
  let yBtn = 52 + altCampo
  let btnOk = criarControleDlg(dlg, "BUTTON", (if rotuloOk.len > 0: rotuloOk else: t("Salvar", "Save", "Guardar")),
                               WS_TABSTOP or BS_PUSHBUTTON, 12, yBtn, larg, 34, ID_TXT_OK, font)
  let btnCancel = criarControleDlg(dlg, "BUTTON", t("Cancelar", "Cancel", "Cancelar"), WS_TABSTOP or BS_PUSHBUTTON,
                                   24 + larg, yBtn, larg, 34, ID_TXT_CANCEL, font)
  discard SetFocus(ed)
  falar(titulo & ". " & rotulo & (if inicial.len > 0: ": " & inicial else: t(", vazio", ", empty", ", vacío")) & "." &
        (if multilinha: t(" Enter quebra a linha; Tab vai para Salvar.", " Enter starts a new line; Tab goes to Save.", " Enter salta de línea; Tab va a Guardar.") else: ""))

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
  else: falar(t("Cancelado.", "Cancelled.", "Cancelado."))
  salvar

# ---------------------------------------------------------------------------------------------
# Permissões do grupo
# ---------------------------------------------------------------------------------------------

proc editarPermissoesGrupo*(pai: HWND, perm: var PermissoesGrupoUI): bool =
  ## Como no WhatsApp: "Os membros podem" (3 caixas) e "Os admins podem" (1 caixa). Espaço marca/desmarca,
  ## Salvar aplica, Esc ou Cancelar descartam. Devolve true se salvou (perm fica com os valores novos).
  let dlg = criarDialogoModal(pai, t("Permissões do grupo", "Group permissions", "Permisos del grupo"), 480, 300)
  if dlg == 0: return false
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let font = fontePadraoDialogo()
  # Quadros: o leitor de tela diz o nome deles ao entrar nas caixas.
  discard criarControleDlg(dlg, "BUTTON", t("Os membros podem", "Members can", "Los miembros pueden"), BS_GROUPBOX, 6, 10, cw - 12, 108, 0, font)
  let chkEditar = mkCheck(dlg, t("Editar configurações do grupo", "Edit group settings", "Editar ajustes del grupo"), 12, 32, cw - 24, 26, ID_PERM_BASE,
                          perm.membrosEditamConfig, font)
  let chkEnviar = mkCheck(dlg, t("Enviar mensagens", "Send messages", "Enviar mensajes"), 12, 60, cw - 24, 26, ID_PERM_BASE + 1,
                          perm.membrosEnviamMensagens, font)
  let chkAdicionar = mkCheck(dlg, t("Adicionar outros membros", "Add other members", "Añadir otros miembros"), 12, 88, cw - 24, 26, ID_PERM_BASE + 2,
                             perm.membrosAdicionam, font)
  discard criarControleDlg(dlg, "BUTTON", t("Os admins podem", "Admins can", "Los admins pueden"), BS_GROUPBOX, 6, 124, cw - 12, 56, 0, font)
  let chkAprovar = mkCheck(dlg, t("Aprovar novos membros", "Approve new members", "Aprobar nuevos miembros"), 12, 146, cw - 24, 26, ID_PERM_BASE + 3,
                           perm.aprovarNovos, font)
  let larg = (cw - 36) div 2
  let btnOk = criarControleDlg(dlg, "BUTTON", t("Salvar", "Save", "Guardar"), WS_TABSTOP or BS_PUSHBUTTON, 12, 196, larg, 36, ID_PERM_OK, font)
  let btnCancel = criarControleDlg(dlg, "BUTTON", t("Cancelar", "Cancel", "Cancelar"), WS_TABSTOP or BS_PUSHBUTTON,
                                   24 + larg, 196, larg, 36, ID_PERM_CANCEL, font)
  discard SetFocus(chkEditar)
  falar(t("Permissões do grupo. ", "Group permissions. ", "Permisos del grupo. ") & (if perm.conhecidas: "" else:
        t("As configurações atuais ainda não foram carregadas; as caixas mostram o padrão. ",
          "Current settings are not loaded yet; the boxes show the default. ",
          "Los ajustes actuales aún no se cargaron; las casillas muestran el valor predeterminado. ")) &
        (if perm.extrasConhecidas: "" else: t("Adicionar outros membros e Aprovar novos membros mostram o padrão; ",
         "Add other members and Approve new members show the default; ",
         "Añadir otros miembros y Aprobar nuevos miembros muestran el valor predeterminado; ") &
         t("só serão alterados se você mudar a caixa. ",
           "they change only if you change the box. ",
           "solo cambian si modificas la casilla. ")) &
        (if leitorDeTelaAtivo(): "" else: t("Os membros podem:", "Members can:", "Los miembros pueden:")))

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
  else: falar(t("Cancelado.", "Cancelled.", "Cancelado."))
  salvar

# ---------------------------------------------------------------------------------------------
# Menu de um membro (Enter sobre ele na lista)
# ---------------------------------------------------------------------------------------------

proc rotuloAcaoMembro(a: AcaoMembro): string =
  case a
  of ambConversar: t("Conversar", "Message", "Chatear")
  of ambLigar: t("Ligar", "Call", "Llamar")
  of ambVideo: t("Vídeo", "Video", "Video")
  of ambDados: t("Dados do contato", "Contact info", "Datos del contacto")
  of ambAdicionarContato: t("Adicionar aos contatos", "Add to contacts", "Añadir a contactos")
  of ambTornarAdmin: t("Tornar admin do grupo", "Make group admin", "Hacer admin del grupo")
  of ambRemoverAdmin: t("Remover da lista de admins", "Dismiss as admin", "Quitar de la lista de admins")
  of ambRemoverDoGrupo: t("Remover do grupo", "Remove from group", "Quitar del grupo")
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
  falar(t("Opções do membro ", "Member options ", "Opciones del miembro ") & nome & numero & ".")
  let cmd = mostrarPopup(pai, hMenu, ancora, semVolta = true)
  if cmd > BASE_MEMBRO and cmd <= BASE_MEMBRO + ord(high(AcaoMembro)): AcaoMembro(cmd - BASE_MEMBRO)
  else: ambNenhuma

# ---------------------------------------------------------------------------------------------
# Tela "Dados do grupo"
# ---------------------------------------------------------------------------------------------

proc textoTopo(ui: GrupoPerfilUI, it: ItemTopoGrupo): string =
  case it
  of itgNome: ui.nome
  of itgEditarNome: t("Editar nome", "Edit name", "Editar nombre")
  of itgSubtitulo: t("Grupo · ", "Group · ", "Grupo · ") & textoContagemMembros(ui.participantes.len)
  of itgDescricao:
    if ui.descricao.strip().len > 0: ui.descricao
    elif ui.descricaoCarregada: t("Sem descrição", "No description", "Sin descripción")
    else: t("Carregando...", "Loading...", "Cargando...")
  of itgEditarDescricao:
    if ui.descricaoCarregada and ui.descricao.strip().len == 0:
      t("Adicionar descrição ao grupo", "Add group description", "Añadir descripción al grupo")
    else: t("Editar descrição", "Edit description", "Editar descripción")
  of itgStatus: t("Status", "Status", "Estado")
  of itgCompartilhar: t("Compartilhar link de convite", "Share invite link", "Compartir enlace de invitación")
  of itgTemporarias:
    t("Mensagens temporárias", "Disappearing messages", "Mensajes temporales") &
      (if ui.temporaria != dtNenhuma: ": " & textoTemporaria(ui.temporaria) else: "")
  of itgPermissoes: t("Permissões do grupo", "Group permissions", "Permisos del grupo")
  of itgJoinRequests: t("Pedidos para entrar", "Join requests", "Solicitudes de ingreso")

proc textoRodape(it: ItemRodapeGrupo): string =
  case it
  of irgSairGrupo: t("Sair do grupo", "Leave group", "Salir del grupo")

proc textoLinhaMembro(ui: GrupoPerfilUI, l: LinhaMembro): string =
  case l.tipo
  of tlmAdicionarMembros: t("Adicionar membros", "Add members", "Añadir miembros")
  of tlmMembro: textoMembro(ui.participantes[l.indice])
  of tlmEtiquetaVoce: textoEtiquetaVoce(ui.participantes[l.indice])

proc textoLinhaGrupo(ui: GrupoPerfilUI, l: LinhaDadosGrupo): string =
  case l.tipo
  of ldgTopo: textoTopo(ui, l.topo)
  of ldgTituloMembros:
    if ui.participantes.len > 0: textoContagemMembros(ui.participantes.len)
    else: t("Membros: carregando...", "Members: loading...", "Miembros: cargando...")
  of ldgMembro: textoLinhaMembro(ui, l.membro)
  of ldgRodape: textoRodape(l.rodape)

type AtualizacaoGrupo* = proc (): tuple[mudou: bool, ui: GrupoPerfilUI]
  ## Relida enquanto a tela está aberta: mudou = true quando o servidor mandou o grupo de novo.

proc mostrarDadosGrupo*(pai: HWND, uiInicial: GrupoPerfilUI, acoes: AcoesDadosGrupo,
                        atualizado: AtualizacaoGrupo = nil) =
  ## Nome e descrição num campo só de leitura, a lista de membros e, em botões, as Opções: não é preciso passar por todos os membros até chegar a Sair.
  ## A contagem de membros vira o nome da lista de membros. Linhas sem permissão não são criadas.
  ## Com `atualizado`, a tela acompanha o servidor (membro removido/adicionado, admin, nome...) sem fechar.
  var ui = uiInicial
  var linhasSecao: array[SecaoDadosGrupo, seq[LinhaDadosGrupo]]
  var nomeMembros = ""
  proc montarSecoes(): seq[SecaoLista] =
    for s in SecaoDadosGrupo: linhasSecao[s].setLen(0)
    for l in linhasDadosGrupo(ui):
      if not linhaNaTela(l): continue
      linhasSecao[secaoDaLinha(l)].add l
    nomeMembros = if ui.participantes.len > 0: textoContagemMembros(ui.participantes.len)
                  else: t("Membros: carregando...", "Members: loading...", "Miembros: cargando...")
    for s in SecaoDadosGrupo:
      var sec = SecaoLista(nome: (case s
                                  of sdgGrupo: t("Informações", "Information", "Información")
                                  of sdgMembros: nomeMembros
                                  of sdgOpcoes: t("Opções", "Options", "Opciones")))
      sec.botoes = s == sdgOpcoes
      if s == sdgGrupo:                          # a descrição aparece sempre: pode chegar depois
        sec.informacoes = @[(rotulo: t("Nome do grupo", "Group name", "Nombre del grupo"), texto: textoTopo(ui, itgNome)),
                       (rotulo: t("Descrição do grupo", "Group description", "Descripción del grupo"),
                                    texto: textoTopo(ui, itgDescricao))]
      else:
        for l in linhasSecao[s]: sec.textos.add textoLinhaGrupo(ui, l)
      if s == sdgMembros and sec.textos.len == 0: sec.textos.add t("Carregando...", "Loading...", "Cargando...")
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
    of itgNome, itgSubtitulo, itgDescricao: discard                    # ficam no campo só de leitura
    of itgEditarNome:
      if pedirTextoCurto(dlg, t("Editar nome", "Edit name", "Editar nombre"),
                         t("Nome do grupo", "Group name", "Nombre del grupo"), ui.nome, LIMITE_NOME_GRUPO, novo):
        salvarNomeGrupo(ui.id, novo)
    of itgEditarDescricao:
      if podeEditarDescricaoAgora(ui) and pedirTextoCurto(dlg, textoTopo(ui, itgEditarDescricao),
                         t("Descrição do grupo", "Group description", "Descripción del grupo"), ui.descricao,
                         LIMITE_DESCRICAO_GRUPO, novo, multilinha = true):
        salvarDescricaoGrupo(ui.id, novo)
    of itgCompartilhar: compartilharLinkGrupo(ui.id)
    of itgTemporarias:
      if not ui.podeEditarDadosGrupo:
        falar(textoTopo(ui, it) & t(". Só admins podem mudar neste grupo.",
          ". Only admins can change this in this group.",
          ". Solo los admins pueden cambiar esto en este grupo."))
      else:
        let d = escolherDuracaoTemporaria(dlg, GetFocus(), ui.temporaria)
        if d != dtNenhuma: definirMensagensTemporarias(ui.id, d)
    of itgPermissoes:
      var perm = ui.permissoes
      let antes = perm
      if editarPermissoesGrupo(dlg, perm): salvarPermissoesGrupo(ui.id, antes, perm)
    of itgJoinRequests: askJoinRequests(dlg, ui.id)
    of itgStatus: executarTopoGrupoPendente(it)

  proc acionarMembro(dlg: HWND, l: LinhaMembro): bool =
    case l.tipo
    of tlmAdicionarMembros: return acoes.adicionarMembros(dlg)
    of tlmEtiquetaVoce:
      var novo = ""
      let p = ui.participantes[l.indice]
      if pedirTextoCurto(dlg, t("Etiqueta de membro", "Member tag", "Etiqueta de miembro"),
                         t("Etiqueta (até ", "Tag (up to ", "Etiqueta (hasta ") & $LIMITE_ETIQUETA_MEMBRO &
                         t(" caracteres; vazia remove)", " characters; empty removes it)", " caracteres; vacía la quita)"),
                         p.etiqueta, LIMITE_ETIQUETA_MEMBRO, novo):
        salvarEtiquetaMembro(ui.id, novo)
    of tlmMembro:
      let p = ui.participantes[l.indice]
      if p.ehVoce:
        falar(textoMembro(p))
        return false
      let acao = escolherAcaoMembro(dlg, GetFocus(), ui, p)
      if acao != ambNenhuma: return acoes.membro(dlg, acao, p)
    false

  mostrarSecoesAcionaveis(pai, t("Dados do grupo", "Group info", "Datos del grupo"), secoes,
    proc (dlg: HWND, secao, i: int): tuple[fechar: bool, novoTexto: string] =
      if i >= linhasSecao[SecaoDadosGrupo(secao)].len: return
      let l = linhasSecao[SecaoDadosGrupo(secao)][i]
      case l.tipo
      of ldgTopo: acionarTopo(dlg, l.topo)
      of ldgTituloMembros: falar(nomeMembros)
      of ldgMembro: result.fechar = acionarMembro(dlg, l.membro)
      of ldgRodape:
        case l.rodape
        of irgSairGrupo: result.fechar = acoes.sairDoGrupo(dlg),
    recarregar)
