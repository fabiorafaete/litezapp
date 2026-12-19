## Janela acessível "Nova conversa" (pesquisa de contatos salvos, botão Novo contato, editar e remover).
import winim/lean
import std/strutils
import acessibilidade, winutil, wppapi, msgmenu, contatos, convregras, i18n

const
  ID_NC_LBL_BUSCA    = 9601
  ID_NC_BUSCA        = 9602
  ID_NC_LISTA        = 9603
  ID_NC_BTN_NOVO     = 9604
  ID_NC_LBL_CONTAGEM = 9605
  ID_NC_FORM_TIT     = 9610
  ID_NC_LBL_NUM    = 9611
  ID_NC_ED_NUM     = 9612
  ID_NC_LBL_NOME   = 9613
  ID_NC_ED_NOME    = 9614
  ID_NC_LBL_SOBRE  = 9615
  ID_NC_ED_SOBRE   = 9616
  ID_NC_BTN_ADD    = 9617

  MENU_CONTATO_EDITAR     = 3301
  MENU_CONTATO_REMOVER    = 3302
  MENU_CONTATO_BLOQUEAR   = 3303
  MSG_LB_ITEMFROMPOINT    = 0x01A9.UINT
  TIMER_BUSCA_NC          = 1.UINT_PTR
  ATRASO_ANUNCIO_BUSCA_MS = 450.UINT

type
  CbAbrirChat* = proc(jid, nome: string) {.closure.}
  CbSalvarLocal* = proc(idAnterior, jid, nomeCompleto: string) {.closure.}
  CbRemoverLocal* = proc(jid: string) {.closure.}

  EntradaVisivel = object
    item: ItemContatoUi
    sintetico: bool

var
  dlgAtual: HWND = 0
  fechouPeloX = false
  procDlgAnt: LONG_PTR = 0
  itensAtuais: seq[ItemContatoUi]
  preparados: seq[ContatoPreparado]   ## itensAtuais ordenados/deduplicados para a busca
  preparadosSujos = true
  precisaRecarregar = false

proc wndProcNovaConv(hwnd: HWND, msg: UINT, wp: WPARAM, lp: LPARAM): LRESULT {.stdcall.} =
  if msg == WM_CLOSE:
    fechouPeloX = true
    return 0
  CallWindowProcW(cast[WNDPROC](procDlgAnt), hwnd, msg, wp, lp)

proc atualizarContatosNovaConversa*(novos: seq[ItemContatoUi]) =
  if dlgAtual == 0 or IsWindow(dlgAtual) == 0: return
  if novos == itensAtuais: return     # a agenda chegou igual: não refaz a lista nem anuncia de novo
  itensAtuais = novos
  preparadosSujos = true
  precisaRecarregar = true

proc notificarResultadoContato*(ok: bool, acao, jid, nome, msgErro: string) =
  if not ok and msgErro.len > 0:
    falar(msgErro)

proc abrirNovaConversaDialogo*(pai: HWND, hFont: HFONT,
                               contatosIniciais: seq[ItemContatoUi],
                               aoAbrir: CbAbrirChat,
                               aoSalvarLocal: CbSalvarLocal,
                               aoRemoverLocal: CbRemoverLocal,
                               ddiPadrao: string = "+55",
                               diretoNovoContato: bool = false,
                               numeroInicialDireto: string = "",
                               nomePerfilDireto: string = "") =
  if pai == 0: return
  if dlgAtual != 0 and IsWindow(dlgAtual) != 0:
    discard SetForegroundWindow(dlgAtual)
    return

  let focoPaiAntes = GetFocus()
  let ddiPref = if ddiPadrao.len > 0: ddiPadrao else: "+55"
  itensAtuais = contatosIniciais
  preparadosSujos = true
  precisaRecarregar = false
  fechouPeloX = false

  let dlg = criarDialogoModal(pai, (if diretoNovoContato: t("Adicionar aos contatos", "Add to contacts", "Añadir a contactos")
                                    else: t("Nova conversa", "New chat", "Nuevo chat")),
                              500, (if diretoNovoContato: 330 else: 440))
  if dlg == 0: return
  dlgAtual = dlg
  let ant = SetWindowLongPtrW(dlg, GWLP_WNDPROC, cast[LONG_PTR](wndProcNovaConv))
  if procDlgAnt == 0: procDlgAnt = ant

  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  let font = fontePadraoDialogo(hFont)

  let lblBusca = criarControleDlg(dlg, "STATIC", t("Pesquisar contatos", "Search contacts", "Buscar contactos"), SS_LEFT,
    14, 12, cw - 28, 22, ID_NC_LBL_BUSCA, font)
  let edBusca = criarControleDlg(dlg, "EDIT", "",
    WS_TABSTOP or ES_AUTOHSCROLL, 14, 36, cw - 28, 28, ID_NC_BUSCA, font, WS_EX_CLIENTEDGE)
  let lblContagem = criarControleDlg(dlg, "STATIC", "", SS_LEFT,
    14, 68, cw - 28, 20, ID_NC_LBL_CONTAGEM, font)
  let lstContatos = criarControleDlg(dlg, "LISTBOX", "",
    WS_TABSTOP or WS_VSCROLL or LBS_NOINTEGRALHEIGHT,
    14, 92, cw - 28, ch - 146, ID_NC_LISTA, font, WS_EX_CLIENTEDGE)
  definirNomeAcessivel(lstContatos, t("Contatos", "Contacts", "Contactos"))
  let btnNovoContato = criarControleDlg(dlg, "BUTTON", t("Novo contato", "New contact", "Nuevo contacto"),
    WS_TABSTOP or BS_PUSHBUTTON, 14, ch - 44, 160, 32, ID_NC_BTN_NOVO, font)

  let lblFormTit = criarControleDlg(dlg, "STATIC", t("Novo contato", "New contact", "Nuevo contacto"), SS_LEFT,
    14, 14, cw - 28, 24, ID_NC_FORM_TIT, font)
  let lblNum = criarControleDlg(dlg, "STATIC", t("Número (", "Number (", "Número (") & ddiPref &
    t(" ou código do país e número)", " or country code and number)", " o código del país y número)"), SS_LEFT,
    14, 48, cw - 28, 22, ID_NC_LBL_NUM, font)
  let edNum = criarControleDlg(dlg, "EDIT", "",
    WS_TABSTOP or ES_AUTOHSCROLL, 14, 72, cw - 28, 28, ID_NC_ED_NUM, font, WS_EX_CLIENTEDGE)
  let lblNome = criarControleDlg(dlg, "STATIC", t("Nome", "First name", "Nombre"), SS_LEFT,
    14, 112, cw - 28, 22, ID_NC_LBL_NOME, font)
  let edNome = criarControleDlg(dlg, "EDIT", "",
    WS_TABSTOP or ES_AUTOHSCROLL, 14, 136, cw - 28, 28, ID_NC_ED_NOME, font, WS_EX_CLIENTEDGE)
  let lblSobre = criarControleDlg(dlg, "STATIC", t("Sobrenome", "Last name", "Apellido"), SS_LEFT,
    14, 176, cw - 28, 22, ID_NC_LBL_SOBRE, font)
  let edSobre = criarControleDlg(dlg, "EDIT", "",
    WS_TABSTOP or ES_AUTOHSCROLL, 14, 200, cw - 28, 28, ID_NC_ED_SOBRE, font, WS_EX_CLIENTEDGE)
  let btnAdd = criarControleDlg(dlg, "BUTTON", t("Adicionar", "Add", "Añadir"),
    WS_TABSTOP or BS_DEFPUSHBUTTON, 14, 246, 150, 34, ID_NC_BTN_ADD, font)

  let controlesBusca = [lblBusca, edBusca, lblContagem, lstContatos, btnNovoContato]
  let controlesForm = [lblFormTit, lblNum, edNum, lblNome, edNome, lblSobre, edSobre, btnAdd]
  let ordemForm = [edNum, edNome, edSobre, btnAdd]

  var emFormulario, editando, encerrado = false
  var idEdicao, escJid, escNome, msgConfDireto = ""
  var focoAnterior: HWND = edBusca
  var visiveis: seq[EntradaVisivel]

  proc alternarGrupo(hs: openArray[HWND], ativo: bool) =
    let cmd = (if ativo: SW_SHOW else: SW_HIDE).int32
    let en: WINBOOL = if ativo: TRUE else: FALSE
    for h in hs:
      discard EnableWindow(h, en)
      discard ShowWindow(h, cmd)
    darTeclas(dlg)

  alternarGrupo(controlesForm, false)

  proc anunciarItemLista() =
    if leitorDeTelaAtivo(): return
    let i = SendMessageW(lstContatos, LB_GETCURSEL, 0, 0).int
    if i >= 0: falar(listaTexto(lstContatos, i))

  proc preencherLista(jidPreferido: string = "") =
    let qRaw = getWinText(edBusca).strip()
    var qDig = ""
    for ch in qRaw:
      if ch in Digits: qDig.add ch

    let selAntes = SendMessageW(lstContatos, LB_GETCURSEL, 0, 0).int
    let jidAlvo = if jidPreferido.len > 0: jidPreferido
                  elif selAntes >= 0 and selAntes < visiveis.len: visiveis[selAntes].item.jid
                  else: ""
    let chAlvo = chaveCanonicaContato(jidAlvo)

    if preparadosSujos:
      preparados = prepararContatosSalvos(itensAtuais)
      preparadosSujos = false
    let filtrados = filtrarPreparados(preparados, qRaw)
    discard SendMessageW(lstContatos, WM_SETREDRAW, 0, 0)
    discard SendMessageW(lstContatos, LB_RESETCONTENT, 0, 0)
    discard SendMessageW(lstContatos, LB_INITSTORAGE, WPARAM(filtrados.len + 1), LPARAM((filtrados.len + 1) * 64))
    visiveis.setLen(0)
    var selNova = 0
    for it in filtrados:
      let ch = chaveCanonicaContato(it.jid)
      if chAlvo.len > 0 and ch == chAlvo: selNova = visiveis.len
      listaAdicionar(lstContatos, it.nomeCompleto)
      visiveis.add EntradaVisivel(item: it, sintetico: false)

    if qDig.len >= 8:
      let chNum = chaveCanonicaContato(qDig & "@c.us")
      var jaTem = false
      for v in visiveis:
        if chaveCanonicaContato(v.item.jid) == chNum:
          jaTem = true
          break
      if not jaTem:
        let rotNum = "+" & qDig
        listaAdicionar(lstContatos, rotNum)
        visiveis.add EntradaVisivel(
          item: ItemContatoUi(jid: qDig & "@c.us", digitos: qDig, nomeCompleto: rotNum),
          sintetico: true)

    if visiveis.len > 0:
      discard SendMessageW(lstContatos, LB_SETCURSEL, selNova.WPARAM, 0)
    setWinText(lblContagem, textoContagemContatos(visiveis.len))
    discard SendMessageW(lstContatos, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(lstContatos, nil, TRUE)

  proc textoFocoForm(h: HWND): string =
    if h == edNum: t("Número: ", "Number: ", "Número: ") & getWinText(edNum)
    elif h == edNome: t("Nome: ", "First name: ", "Nombre: ") & getWinText(edNome)
    elif h == edSobre: t("Sobrenome: ", "Last name: ", "Apellido: ") & getWinText(edSobre)
    elif h == btnAdd: getWinText(btnAdd)
    else: ""

  proc abrirFormulario(modoEdicao: bool, alvo: ItemContatoUi = ItemContatoUi()) =
    let f = GetFocus()
    if f in [lstContatos, edBusca]: focoAnterior = f
    discard KillTimer(dlg, TIMER_BUSCA_NC)
    emFormulario = true
    editando = modoEdicao
    idEdicao = if modoEdicao: alvo.jid else: ""
    alternarGrupo(controlesBusca, false)
    alternarGrupo(controlesForm, true)

    if modoEdicao:
      setWinText(lblFormTit, t("Editar contato", "Edit contact", "Editar contacto"))
      setWinText(btnAdd, t("Salvar", "Save", "Guardar"))
      let (nm, sb) = if alvo.nome.len > 0: (alvo.nome, alvo.sobrenome)
                     else: dividirNomeSobrenome(alvo.nomeCompleto)
      setWinText(edNum, if alvo.digitos.len > 0: "+" & alvo.digitos else: alvo.jid)
      setWinText(edNome, nm)
      setWinText(edSobre, sb)
    else:
      setWinText(lblFormTit, t("Novo contato", "New contact", "Nuevo contacto"))
      setWinText(btnAdd, t("Adicionar", "Add", "Añadir"))
      setWinText(edNum, numeroInicialNovoContato(getWinText(edBusca), ddiPref))
      setWinText(edNome, "")
      setWinText(edSobre, "")

    discard SetFocus(edNum)
    discard SendMessageW(edNum, EM_SETSEL, getWinText(edNum).len.WPARAM, getWinText(edNum).len.LPARAM)
    if not leitorDeTelaAtivo():
      falar((if modoEdicao: t("Editar contato. ", "Edit contact. ", "Editar contacto. ")
             else: t("Novo contato. ", "New contact. ", "Nuevo contacto. ")) &
            t("Número", "Number", "Número"))

  proc fecharFormularioDevolvendoFoco(jidSel: string = "") =
    emFormulario = false
    editando = false
    idEdicao = ""
    alternarGrupo(controlesForm, false)
    alternarGrupo(controlesBusca, true)
    preencherLista(jidSel)
    let destino = if focoAnterior == lstContatos and visiveis.len > 0: lstContatos else: edBusca
    discard SetFocus(destino)
    if not leitorDeTelaAtivo():
      if destino == lstContatos: anunciarItemLista() else: falar(t("Pesquisar contatos", "Search contacts", "Buscar contactos"))

  proc salvarFormulario() =
    let val = validarCamposContato(getWinText(edNum), getWinText(edNome), getWinText(edSobre))
    if not val.ok:
      falar(val.erro)
      discard SetFocus(if val.campoInvalido == "nome": edNome else: edNum)
      return

    let modoStr = if editando: "e" else: "a"
    let novoItem = ItemContatoUi(jid: val.jid, digitos: val.digitos, nomeCompleto: val.nomeCompleto,
                                 nome: val.nome, sobrenome: val.sobrenome, salvo: true)
    if editando and idEdicao.len > 0 and chaveCanonicaContato(idEdicao) != chaveCanonicaContato(val.jid):
      let ixAnt = acharIndiceContato(itensAtuais, idEdicao)
      if ixAnt >= 0: itensAtuais.delete(ixAnt)
    let ix = acharIndiceContato(itensAtuais, val.jid)
    if ix >= 0: itensAtuais[ix] = novoItem else: itensAtuais.add novoItem
    preparadosSujos = true

    if aoSalvarLocal != nil: aoSalvarLocal(idEdicao, val.jid, val.nomeCompleto)
    enviarComando(CMD_SALVAR_CONTATO,
      idEdicao & SEP_CAMPO & val.jid & SEP_CAMPO & val.nome & SEP_CAMPO & val.sobrenome & SEP_CAMPO & modoStr)

    let msgConf = (if editando: t("Contato atualizado: ", "Contact updated: ", "Contacto actualizado: ")
                   else: t("Contato adicionado: ", "Contact added: ", "Contacto añadido: ")) & val.nomeCompleto & "."
    if diretoNovoContato:
      msgConfDireto = msgConf
      encerrado = true
    else:
      fecharFormularioDevolvendoFoco(val.jid)
      falar(msgConf)

  proc contatoAtual(ent: var EntradaVisivel): bool =
    let idx = SendMessageW(lstContatos, LB_GETCURSEL, 0, 0).int
    if idx < 0 or idx >= visiveis.len: return false
    ent = visiveis[idx]
    true

  proc confirmarContato() =
    var ent: EntradaVisivel
    if contatoAtual(ent):
      escJid = ent.item.jid
      escNome = ent.item.nomeCompleto
      encerrado = true
    else:
      falar(t("Nenhum contato selecionado.", "No contact selected.", "Ningún contacto seleccionado."))

  proc removerContatoSelecionado() =
    var ent: EntradaVisivel
    if not contatoAtual(ent) or ent.sintetico: return
    if MessageBoxW(dlg, t("Remover o contato ", "Remove the contact ", "Quitar el contacto ") &
                   ent.item.nomeCompleto & t(" da agenda?", " from your contacts?", " de la agenda?"),
                   t("Remover contato", "Remove contact", "Quitar contacto"), (MB_YESNO or MB_ICONQUESTION).UINT) != IDYES:
      discard SetFocus(lstContatos)
      return
    # O foco fica no contato seguinte (ou no anterior, se era o último), não volta ao topo da lista.
    let sel = SendMessageW(lstContatos, LB_GETCURSEL, 0, 0).int
    var vizinho = ""
    for k in [sel + 1, sel - 1]:
      if k >= 0 and k < visiveis.len and not visiveis[k].sintetico:
        vizinho = visiveis[k].item.jid
        break
    let ix = acharIndiceContato(itensAtuais, ent.item.jid)
    if ix >= 0: itensAtuais.delete(ix)
    preparadosSujos = true
    if aoRemoverLocal != nil: aoRemoverLocal(ent.item.jid)
    enviarComando(CMD_REMOVER_CONTATO, ent.item.jid)
    preencherLista(vizinho)
    falar(t("Contato removido: ", "Contact removed: ", "Contacto quitado: ") & ent.item.nomeCompleto & ".")
    discard SetFocus(if visiveis.len > 0: lstContatos else: edBusca)
    anunciarItemLista()

  proc abrirMenuContato() =
    var ent: EntradaVisivel
    if not contatoAtual(ent) or ent.sintetico: return
    let hMenu = CreatePopupMenu()
    discard AppendMenuW(hMenu, MF_STRING, MENU_CONTATO_EDITAR.UINT_PTR, t("Editar contato", "Edit contact", "Editar contacto"))
    discard AppendMenuW(hMenu, MF_STRING, MENU_CONTATO_REMOVER.UINT_PTR, t("Remover contato", "Remove contact", "Quitar contacto"))
    discard AppendMenuW(hMenu, MF_STRING, MENU_CONTATO_BLOQUEAR.UINT_PTR,
                        if contatoBloqueado(ent.item.jid): t("Desbloquear contato", "Unblock contact", "Desbloquear contacto")
                        else: t("Bloquear contato", "Block contact", "Bloquear contacto"))
    falar(t("Opções do contato.", "Contact options.", "Opciones del contacto."))
    case mostrarPopup(dlg, hMenu)
    of MENU_CONTATO_EDITAR: abrirFormulario(true, ent.item)
    of MENU_CONTATO_REMOVER: removerContatoSelecionado()
    of MENU_CONTATO_BLOQUEAR:
      alternarBloqueioContato(dlg, ent.item.jid, ent.item.nomeCompleto)
      discard SetFocus(lstContatos)
    else: discard SetFocus(lstContatos)

  proc avancarTabPrincipal(focoAtual: HWND, voltar: bool) =
    if focoAtual in [edBusca, lstContatos]:
      focoAnterior = focoAtual
      discard SetFocus(btnNovoContato)
      if not leitorDeTelaAtivo(): falar(t("Novo contato", "New contact", "Nuevo contacto"))
    else:
      let destino = if voltar and visiveis.len > 0: lstContatos else: edBusca
      discard SetFocus(destino)
      if not leitorDeTelaAtivo():
        if destino == lstContatos: anunciarItemLista() else: falar(t("Pesquisar contatos", "Search contacts", "Buscar contactos"))

  proc avancarTabFormulario(voltar: bool) =
    var ix = ordemForm.find(GetFocus())
    ix = if ix < 0: 0
         elif voltar: (ix + ordemForm.len - 1) mod ordemForm.len
         else: (ix + 1) mod ordemForm.len
    discard SetFocus(ordemForm[ix])
    if not leitorDeTelaAtivo(): falar(textoFocoForm(ordemForm[ix]))

  var ultimoTotalAnunciado = -1
  if diretoNovoContato:
    emFormulario = true
    alternarGrupo(controlesBusca, false)
    alternarGrupo(controlesForm, true)
    setWinText(lblFormTit, t("Adicionar aos contatos", "Add to contacts", "Añadir a contactos"))
    setWinText(btnAdd, t("Adicionar", "Add", "Añadir"))
    let numPref = if numeroInicialDireto.strip().len > 0: numeroInicialDireto.strip() else: ddiPref
    let (nm, sb) = dividirNomeSobrenome(nomePerfilDireto)
    setWinText(edNum, numPref)
    setWinText(edNome, nm)
    setWinText(edSobre, sb)
    discard EnableWindow(pai, FALSE)
    discard SetForegroundWindow(dlg)
    let campoFoco = if numeroInicialDireto.strip().len > 0: edNome else: edNum
    discard SetFocus(campoFoco)
    discard SendMessageW(campoFoco, EM_SETSEL, getWinText(campoFoco).len.WPARAM, getWinText(campoFoco).len.LPARAM)
    if not leitorDeTelaAtivo():
      falar(t("Adicionar aos contatos. ", "Add to contacts. ", "Añadir a contactos. ") & textoFocoForm(campoFoco))
  else:
    preencherLista()
    discard EnableWindow(pai, FALSE)
    discard SetForegroundWindow(dlg)
    discard SetFocus(edBusca)
    ultimoTotalAnunciado = if visiveis.len > 0: visiveis.len else: -1
    if visiveis.len > 0:
      if leitorDeTelaAtivo():
        falar(textoContagemContatos(visiveis.len))
      else:
        falar(t("Nova conversa. Pesquisar contatos. ", "New chat. Search contacts. ", "Nuevo chat. Buscar contactos. ") & textoContagemContatos(visiveis.len))
    elif not leitorDeTelaAtivo():
      falar(t("Nova conversa. Pesquisar contatos", "New chat. Search contacts", "Nuevo chat. Buscar contactos"))

  var ultimoFiltro = getWinText(edBusca)
  proc sincronizarFiltro() =
    if emFormulario: return
    let atual = getWinText(edBusca)
    if atual != ultimoFiltro:
      ultimoFiltro = atual
      preencherLista()
      ultimoTotalAnunciado = visiveis.len
      discard SetTimer(dlg, TIMER_BUSCA_NC, ATRASO_ANUNCIO_BUSCA_MS, nil)

  var msg: MSG
  darTeclas(dlg)
  while not encerrado and not fechouPeloX and IsWindow(dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    traduzirTeclaAcesso(dlg, msg)
    traduzirShiftF10(msg)
    if msg.message == WM_TIMER and msg.hwnd == dlg and msg.wParam == TIMER_BUSCA_NC:
      discard KillTimer(dlg, TIMER_BUSCA_NC)
      if not emFormulario:
        falar(textoContagemContatos(visiveis.len))
      continue

    if precisaRecarregar and not emFormulario:
      precisaRecarregar = false
      preencherLista()
      if ultimoFiltro.strip().len == 0 and visiveis.len != ultimoTotalAnunciado:
        ultimoTotalAnunciado = visiveis.len
        falar(textoContagemContatos(visiveis.len))

    let foco = GetFocus()
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      let repetida = (msg.lParam and (1 shl 30)) != 0
      let shiftOn = (GetKeyState(VK_SHIFT) and 0x8000) != 0
      let ctrlOn = (GetKeyState(VK_CONTROL) and 0x8000) != 0
      let altOn = (GetKeyState(VK_MENU) and 0x8000) != 0

      if msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4:
        encerrado = true
        break
      if msg.wParam == VK_ESCAPE and not repetida:
        if emFormulario and not diretoNovoContato:
          fecharFormularioDevolvendoFoco()
          continue
        encerrado = true
        break

      if not emFormulario:
        if msg.wParam == VK_TAB and not ctrlOn and not altOn:
          if not repetida: avancarTabPrincipal(foco, shiftOn)
          continue
        if foco == edBusca and msg.wParam == VK_DOWN:
          if visiveis.len > 0:
            discard SetFocus(lstContatos)
            discard SendMessageW(lstContatos, LB_SETCURSEL, 0, 0)
            anunciarItemLista()
          else:
            falar(t("Nenhum contato encontrado.", "No contact found.", "Ningún contacto encontrado."))
          continue
        if foco == lstContatos and msg.wParam == VK_UP and SendMessageW(lstContatos, LB_GETCURSEL, 0, 0).int <= 0:
          discard SetFocus(edBusca)
          if not leitorDeTelaAtivo(): falar(t("Pesquisar contatos", "Search contacts", "Buscar contactos"))
          continue
        if foco == btnNovoContato and (msg.wParam == VK_RETURN or msg.wParam == VK_SPACE) and not repetida:
          abrirFormulario(false)
          continue
        if msg.wParam == VK_RETURN and not repetida:
          confirmarContato()
          continue
        if foco == lstContatos and not repetida:
          if msg.wParam == VK_APPS:
            abrirMenuContato()
            continue
          if msg.wParam == VK_F2:
            var ent: EntradaVisivel
            if contatoAtual(ent) and not ent.sintetico: abrirFormulario(true, ent.item)
            continue
          if msg.wParam == VK_DELETE:
            removerContatoSelecionado()
            continue
      else:
        if msg.wParam == VK_TAB and not ctrlOn and not altOn:
          if not repetida: avancarTabFormulario(shiftOn)
          continue
        if (msg.wParam == VK_RETURN or (foco == btnAdd and msg.wParam == VK_SPACE)) and not repetida:
          salvarFormulario()
          continue

    if msg.message == WM_LBUTTONDBLCLK and not emFormulario and msg.hwnd == lstContatos:
      confirmarContato()
      continue
    if msg.message == WM_RBUTTONUP and not emFormulario and msg.hwnd == lstContatos:
      let resPt = SendMessageW(lstContatos, MSG_LB_ITEMFROMPOINT, 0, msg.lParam)
      let ixPt = int(resPt and 0xFFFF)
      if ((resPt shr 16) and 0xFFFF) == 0 and ixPt >= 0 and ixPt < visiveis.len:
        discard SendMessageW(lstContatos, LB_SETCURSEL, ixPt.WPARAM, 0)
      abrirMenuContato()
      continue
    if msg.message == WM_LBUTTONUP and not emFormulario and msg.hwnd == btnNovoContato:
      abrirFormulario(false)
      continue
    if msg.message == WM_LBUTTONUP and emFormulario and msg.hwnd == btnAdd:
      salvarFormulario()
      continue

    if IsDialogMessage(dlg, msg.addr) != 0:
      sincronizarFiltro()
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)
    sincronizarFiltro()
    if not emFormulario and msg.message == WM_KEYDOWN and
       msg.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM, VK_HOME.WPARAM, VK_END.WPARAM] and
       foco == lstContatos:
      anunciarItemLista()

  dlgAtual = 0
  if IsWindow(dlg) != 0:
    discard KillTimer(dlg, TIMER_BUSCA_NC)
    discard EnableWindow(pai, TRUE)
    discard DestroyWindow(dlg)
  else:
    discard EnableWindow(pai, TRUE)
  discard SetForegroundWindow(pai)
  if escJid.len > 0 and aoAbrir != nil:
    aoAbrir(escJid, escNome)
  elif focoPaiAntes != 0 and IsWindow(focoPaiAntes) != 0 and
       IsWindowVisible(focoPaiAntes) != 0 and IsWindowEnabled(focoPaiAntes) != 0:
    discard SetFocus(focoPaiAntes)
  if msgConfDireto.len > 0:
    falar(msgConfDireto)
