## "New status": who can view it. The rules are in status_audience.nim.

import winim/lean
import accessibility, contact_rules, i18n, new_status_state, new_status_controls, status_audience, winutil

const
  LBN_SELCHANGE_NS = 1

proc fillPrivacyList*(d: NewStatusDialog, jidFocar: string = "") =
  let q = getWinText(d.ui.edPrivBusca)
  let selAntes = SendMessageW(d.ui.lstPrivCont, LB_GETCURSEL, 0, 0).int
  let jidAlvo = if jidFocar.len > 0: jidFocar
                elif selAntes >= 0 and selAntes < d.contatosPrivVisiveis.len: d.contatosPrivVisiveis[selAntes].jid
                else: ""
  let chAlvo = chaveCanonicaContato(jidAlvo)
  d.contatosPrivVisiveis = filtrarContatosSalvos(d.audience.contatosPrivTodos, q)
  discard SendMessageW(d.ui.lstPrivCont, WM_SETREDRAW, 0, 0)
  discard SendMessageW(d.ui.lstPrivCont, LB_RESETCONTENT, 0, 0)
  var selNova = 0
  for i, c in d.contatosPrivVisiveis:
    if chAlvo.len > 0 and chaveCanonicaContato(c.jid) == chAlvo: selNova = i
    listaAdicionar(d.ui.lstPrivCont, (if d.audience.contatoMarcado(c): t("Marcado, ", "Checked, ", "Marcado, ") else: "") & c.nomeCompleto)
  if d.contatosPrivVisiveis.len > 0:
    discard SendMessageW(d.ui.lstPrivCont, LB_SETCURSEL, selNova.WPARAM, 0)
  setWinText(d.ui.lblPrivContag, textoContagemContatos(d.contatosPrivVisiveis.len))
  discard SendMessageW(d.ui.lstPrivCont, WM_SETREDRAW, 1, 0)
  discard InvalidateRect(d.ui.lstPrivCont, nil, TRUE)

proc choosePrivacyMode*(d: NewStatusDialog, alvo: HWND, manterMarcado: bool = true) =
  let mudouFoco = GetFocus() != alvo
  if manterMarcado:
    for c in d.ui.checksPriv: setChecked(c, c == alvo)
  elif isChecked(alvo):
    for c in d.ui.checksPriv:
      if c != alvo: setChecked(c, false)
  d.audience.modoPriv =
    if isChecked(d.ui.chkPrivExc): mpsExceto
    elif isChecked(d.ui.chkPrivApenas): mpsApenas
    else: mpsContatos
  d.fillPrivacyList()
  d.updateScreen(alvo)
  anunciarCheckboxPriv(alvo, sempre = not mudouFoco)

proc focusPrivacyList*(d: NewStatusDialog) =
  if d.contatosPrivVisiveis.len > 0 and IsWindowEnabled(d.ui.lstPrivCont) != 0:
    discard SetFocus(d.ui.lstPrivCont)
    discard SendMessageW(d.ui.lstPrivCont, LB_SETCURSEL, 0, 0)
    if not leitorDeTelaAtivo(): falar(listaTexto(d.ui.lstPrivCont, 0))
  else:
    falar(t("Nenhum contato encontrado.", "No contact found.", "Ningún contacto encontrado."))

proc toggleSelectedContact*(d: NewStatusDialog) =
  let sel = SendMessageW(d.ui.lstPrivCont, LB_GETCURSEL, 0, 0).int
  if sel < 0 or sel >= d.contatosPrivVisiveis.len: return
  let c = d.contatosPrivVisiveis[sel]
  let marcado = not d.audience.contatoMarcado(c)
  d.audience.definirContatoMarcado(c, marcado)
  discard SendMessageW(d.ui.lstPrivCont, WM_SETREDRAW, 0, 0)
  listaSubstituir(d.ui.lstPrivCont, sel, (if marcado: t("Marcado, ", "Checked, ", "Marcado, ") else: "") & c.nomeCompleto)
  discard SendMessageW(d.ui.lstPrivCont, LB_SETCURSEL, sel.WPARAM, 0)
  discard SendMessageW(d.ui.lstPrivCont, WM_SETREDRAW, 1, 0)
  discard InvalidateRect(d.ui.lstPrivCont, nil, TRUE)
  falar((if marcado: t("Marcado, ", "Checked, ", "Marcado, ") else: t("Desmarcado, ", "Unchecked, ", "Desmarcado, ")) & c.nomeCompleto)

proc openPrivacyScreen*(d: NewStatusDialog, id: int) =
  d.telaOrigemPriv = d.telaAtual
  d.btnOrigemPriv = if id == ID_NS_BTN_PRIV_T: d.ui.btnTxtPriv elif id == ID_NS_BTN_PRIV_M: d.ui.btnMidiaPriv else: d.ui.btnVozPriv
  d.telaAtual = stPrivacidade
  setChecked(d.ui.chkPrivCont, d.audience.modoPriv == mpsContatos)
  setChecked(d.ui.chkPrivExc, d.audience.modoPriv == mpsExceto)
  setChecked(d.ui.chkPrivApenas, d.audience.modoPriv == mpsApenas)
  setWinText(d.ui.edPrivBusca, "")
  d.fillPrivacyList()
  let fIni = if d.audience.modoPriv == mpsExceto: d.ui.chkPrivExc elif d.audience.modoPriv == mpsApenas: d.ui.chkPrivApenas else: d.ui.chkPrivCont
  d.updateScreen(fIni, t("Quem pode ver. ", "Who can view. ", "Quién puede ver. ") & getWinText(fIni) & t(", marcado.", ", checked.", ", marcado."))

proc leavePrivacyScreen*(d: NewStatusDialog) =
  discard KillTimer(d.dlg, TIMER_PRIVACY_SEARCH)
  d.telaAtual = d.telaOrigemPriv
  d.updateScreen(d.btnOrigemPriv, t("Quem pode ver, ", "Who can view, ", "Quién puede ver, ") & d.audience.rotuloPrivacidade() & ".")

proc confirmPrivacy*(d: NewStatusDialog) =
  if not d.ui.algumModoPrivMarcado():
    falar(t("Marque uma opção com a barra de espaço ou Enter.", "Check an option with Space or Enter.", "Marca una opción con la barra espaciadora o Enter."))
    discard SetFocus(d.ui.chkPrivCont)
    return
  var audOk = true
  var audErr = ""
  d.audience.preencherPrivacidadePayload(nil, audOk, audErr)
  if not audOk:
    falar(audErr & t(" Use a barra de espaço na lista para marcar.", " Use Space in the list to check.", " Usa la barra espaciadora en la lista para marcar."))
    if IsWindowEnabled(d.ui.lstPrivCont) != 0: discard SetFocus(d.ui.lstPrivCont)
    elif IsWindowEnabled(d.ui.edPrivBusca) != 0: discard SetFocus(d.ui.edPrivBusca)
  else:
    d.leavePrivacyScreen()

proc handlePrivacySearch*(d: NewStatusDialog) =
  ## The search text changed.
  d.fillPrivacyList()
  mostrarCtrl(d.ui.lstPrivCont, d.audience.modoPriv != mpsContatos and d.contatosPrivVisiveis.len > 0)
  discard SetTimer(d.dlg, TIMER_PRIVACY_SEARCH, 450, nil)

proc handlePrivacyList*(d: NewStatusDialog, code: int) =
  if code == LBN_SELCHANGE_NS and not leitorDeTelaAtivo():
    let sel = SendMessageW(d.ui.lstPrivCont, LB_GETCURSEL, 0, 0).int
    if sel >= 0: falar(listaTexto(d.ui.lstPrivCont, sel))
  elif code == 2: # LBN_DBLCLK
    d.toggleSelectedContact()
