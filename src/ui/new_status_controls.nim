## Controls of the "New status" window: handles, ids and layout. What they do is in new_status.nim.
import winim/lean
import accessibility, winutil, status_rules, i18n, status_modal

const
  ID_NS_MENU_TEXTO*    = 9701
  ID_NS_MENU_MIDIA*    = 9702
  ID_NS_MENU_VOZ*      = 9703
  ID_NS_MENU_FECHAR*   = 9704

  ID_NS_LBL_TEXTO*     = 9710
  ID_NS_ED_TEXTO*      = 9711
  ID_NS_BTN_EMOJIS_T*  = 9712
  ID_NS_BTN_COR*       = 9713
  ID_NS_BTN_FONTE*     = 9714
  ID_NS_BTN_PRIV_T*    = 9715
  ID_NS_BTN_PUB_T*     = 9716
  ID_NS_BTN_CANC_T*    = 9717

  ID_NS_LBL_MIDIA*     = 9719
  ID_NS_BTN_ESCOLHER*  = 9720
  ID_NS_BTN_CANC_M0*   = 9721

  ID_NS_BTN_DETALHES*  = 9730
  ID_NS_LBL_LEGENDA*   = 9731
  ID_NS_ED_LEGENDA*    = 9732
  ID_NS_BTN_EMOJIS_L*  = 9733
  ID_NS_BTN_TROCAR*    = 9734
  ID_NS_BTN_REMOVER*   = 9735
  ID_NS_BTN_PRIV_M*    = 9736
  ID_NS_BTN_PUB_M*     = 9737
  ID_NS_BTN_CANC_M1*   = 9738

  ID_NS_BTN_VOZ_REC*   = 9740
  ID_NS_BTN_VOZ_PC*    = 9749
  ID_NS_BTN_VOZ_PAU*   = 9741
  ID_NS_BTN_VOZ_PAR*   = 9742
  ID_NS_BTN_VOZ_OUV*   = 9743
  ID_NS_BTN_VOZ_REG*   = 9744
  ID_NS_BTN_VOZ_DESC*  = 9745
  ID_NS_BTN_PRIV_V*    = 9746
  ID_NS_BTN_PUB_V*     = 9747
  ID_NS_BTN_CANC_V*    = 9748

  ID_NS_PRIV_TIT*      = 9750
  ID_NS_PRIV_CONT*     = 9751
  ID_NS_PRIV_EXC*      = 9752
  ID_NS_PRIV_APENAS*   = 9753
  ID_NS_PRIV_LBL_BSC*  = 9754
  ID_NS_PRIV_BUSCA*    = 9755
  ID_NS_PRIV_CONTAG*   = 9756
  ID_NS_PRIV_LISTA*    = 9757
  ID_NS_PRIV_OK*       = 9758

type
  NewStatusControls* = object
    btnMenuTexto*, btnMenuMidia*, btnMenuVoz*, btnMenuFechar*: HWND
    lblTexto*, edTexto*, btnTxtEmojis*, btnTxtCor*, btnTxtFonte*, btnTxtPriv*, btnTxtPub*, btnTxtCanc*: HWND
    lblMidiaDica*, btnMidiaEscolher*, btnMidiaCanc0*: HWND
    btnMidiaDet*, lblLegenda*, edLegenda*, btnLegEmojis*, btnMidiaTrocar*, btnMidiaRem*, btnMidiaPriv*, btnMidiaPub*, btnMidiaCanc1*: HWND
    btnVozGravar*, btnVozAudioPc*, btnVozPausar*, btnVozParar*, btnVozOuvir*, btnVozRegravar*, btnVozDesc*, btnVozPriv*, btnVozPub*, btnVozCanc*: HWND
    lblPrivTit*, chkPrivCont*, chkPrivExc*, chkPrivApenas*, lblPrivBusca*, edPrivBusca*, lblPrivContag*, lstPrivCont*, btnPrivOk*: HWND
    checksPriv*: array[3, HWND]     ## the three privacy check boxes, in order
    todosControles*: seq[HWND]

proc createMenuControls(ui: var NewStatusControls, dlg: HWND, cw: int, font: WPARAM) =
  ui.btnMenuTexto = criarBotaoNs(dlg, t("Texto", "Text", "Texto"), 18, 22, cw - 36, 40, ID_NS_MENU_TEXTO, font)
  ui.btnMenuMidia = criarBotaoNs(dlg, t("Foto ou vídeo", "Photo or video", "Foto o video"), 18, 72, cw - 36, 40, ID_NS_MENU_MIDIA, font)
  ui.btnMenuVoz = criarBotaoNs(dlg, t("Voz", "Voice", "Voz"), 18, 122, cw - 36, 40, ID_NS_MENU_VOZ, font)
  ui.btnMenuFechar = criarBotaoNs(dlg, t("Fechar", "Close", "Cerrar"), 18, 182, 160, 36, ID_NS_MENU_FECHAR, font)

proc createTextControls(ui: var NewStatusControls, dlg: HWND, cw: int, font: WPARAM) =
  ui.lblTexto = criarControleDlg(dlg, "STATIC", t("Texto do status, limite de 700 caracteres", "Status text, 700 character limit", "Texto del estado, límite de 700 caracteres"), SS_LEFT,
    18, 14, cw - 36, 22, ID_NS_LBL_TEXTO, font)
  ui.edTexto = criarControleDlg(dlg, "EDIT", "",
    WS_TABSTOP or ES_MULTILINE or ES_AUTOVSCROLL or ES_AUTOHSCROLL or ES_WANTRETURN or WS_VSCROLL,
    18, 38, cw - 36, 156, ID_NS_ED_TEXTO, font, WS_EX_CLIENTEDGE)
  discard SendMessageW(ui.edTexto, EM_LIMITTEXT, MAX_TEXTO_STATUS.WPARAM, 0)
  ui.btnTxtEmojis = criarBotaoNs(dlg, t("Emojis", "Emoji", "Emojis"), 18, 204, cw - 36, 32, ID_NS_BTN_EMOJIS_T, font)
  ui.btnTxtCor = criarBotaoNs(dlg, t("Cor de fundo, verde-escuro", "Background color, dark green", "Color de fondo, verde oscuro"), 18, 244, cw - 36, 32, ID_NS_BTN_COR, font)
  ui.btnTxtFonte = criarBotaoNs(dlg, t("Fonte, padrão", "Font, default", "Fuente, predeterminada"), 18, 284, cw - 36, 32, ID_NS_BTN_FONTE, font)
  ui.btnTxtPriv = criarBotaoNs(dlg, t("Quem pode ver, meus contatos", "Who can view, my contacts", "Quién puede ver, mis contactos"), 18, 324, cw - 36, 32, ID_NS_BTN_PRIV_T, font)
  ui.btnTxtPub = criarBotaoNs(dlg, t("Publicar", "Post", "Publicar"), 18, 366, 160, 36, ID_NS_BTN_PUB_T, font)
  ui.btnTxtCanc = criarBotaoNs(dlg, t("Cancelar", "Cancel", "Cancelar"), 190, 366, 160, 36, ID_NS_BTN_CANC_T, font)

proc createMediaControls(ui: var NewStatusControls, dlg: HWND, cw: int, font: WPARAM) =
  ui.lblMidiaDica = criarControleDlg(dlg, "STATIC",
    t("Escolha um arquivo do computador, arraste e solte aqui ou cole com Ctrl+V (JPG, PNG, WebP, MP4 ou 3GP).",
      "Choose a file from the computer, drag and drop it here, or paste with Ctrl+V (JPG, PNG, WebP, MP4, or 3GP).",
      "Elige un archivo del computador, arrástralo aquí o pégalo con Ctrl+V (JPG, PNG, WebP, MP4 o 3GP)."),
    SS_LEFT, 18, 16, cw - 36, 38, ID_NS_LBL_MIDIA, font)
  ui.btnMidiaEscolher = criarBotaoNs(dlg, t("Escolher arquivo do computador", "Choose a file from the computer", "Elegir archivo del computador"), 18, 62, cw - 36, 44, ID_NS_BTN_ESCOLHER, font)
  ui.btnMidiaCanc0 = criarBotaoNs(dlg, t("Cancelar", "Cancel", "Cancelar"), 18, 118, 160, 36, ID_NS_BTN_CANC_M0, font)

  ui.btnMidiaDet = criarBotaoNs(dlg, t("Detalhes da mídia", "Media details", "Detalles del archivo"), 18, 14, cw - 36, 36, ID_NS_BTN_DETALHES, font)
  ui.lblLegenda = criarControleDlg(dlg, "STATIC", t("Legenda opcional, limite de 1.024 caracteres", "Optional caption, 1,024 character limit", "Leyenda opcional, límite de 1.024 caracteres"), SS_LEFT,
    18, 58, cw - 36, 22, ID_NS_LBL_LEGENDA, font)
  ui.edLegenda = criarControleDlg(dlg, "EDIT", "",
    WS_TABSTOP or ES_MULTILINE or ES_AUTOVSCROLL or ES_AUTOHSCROLL or ES_WANTRETURN or WS_VSCROLL,
    18, 82, cw - 36, 108, ID_NS_ED_LEGENDA, font, WS_EX_CLIENTEDGE)
  discard SendMessageW(ui.edLegenda, EM_LIMITTEXT, MAX_LEGENDA_STATUS.WPARAM, 0)
  ui.btnLegEmojis = criarBotaoNs(dlg, t("Emojis", "Emoji", "Emojis"), 18, 198, cw - 36, 30, ID_NS_BTN_EMOJIS_L, font)
  ui.btnMidiaTrocar = criarBotaoNs(dlg, t("Trocar arquivo", "Change file", "Cambiar archivo"), 18, 234, (cw - 44) div 2, 32, ID_NS_BTN_TROCAR, font)
  ui.btnMidiaRem = criarBotaoNs(dlg, t("Remover mídia", "Remove media", "Quitar archivo"), 26 + (cw - 44) div 2, 234, (cw - 44) div 2, 32, ID_NS_BTN_REMOVER, font)
  ui.btnMidiaPriv = criarBotaoNs(dlg, t("Quem pode ver, meus contatos", "Who can view, my contacts", "Quién puede ver, mis contactos"), 18, 274, cw - 36, 32, ID_NS_BTN_PRIV_M, font)
  ui.btnMidiaPub = criarBotaoNs(dlg, t("Publicar", "Post", "Publicar"), 18, 316, 160, 36, ID_NS_BTN_PUB_M, font)
  ui.btnMidiaCanc1 = criarBotaoNs(dlg, t("Cancelar", "Cancel", "Cancelar"), 190, 316, 160, 36, ID_NS_BTN_CANC_M1, font)

proc createVoiceControls(ui: var NewStatusControls, dlg: HWND, cw: int, font: WPARAM) =
  ui.btnVozGravar = criarBotaoNs(dlg, t("Mensagem de voz", "Voice message", "Mensaje de voz"), 18, 16, cw - 36, 40, ID_NS_BTN_VOZ_REC, font)
  ui.btnVozAudioPc = criarBotaoNs(dlg, t("Gravar áudio do sistema", "Record system audio", "Grabar audio del sistema"), 18, 62, cw - 36, 40, ID_NS_BTN_VOZ_PC, font)
  definirNomeAcessivel(ui.btnVozAudioPc, rotuloAudioSistema(false))
  ui.btnVozPausar = criarBotaoNs(dlg, t("Pausar", "Pause", "Pausar"), 18, 24, (cw - 44) div 2, 40, ID_NS_BTN_VOZ_PAU, font)
  ui.btnVozParar = criarBotaoNs(dlg, t("Parar", "Stop", "Detener"), 26 + (cw - 44) div 2, 24, (cw - 44) div 2, 40, ID_NS_BTN_VOZ_PAR, font)
  ui.btnVozOuvir = criarBotaoNs(dlg, t("Ouvir", "Play", "Escuchar"), 18, 24, (cw - 44) div 2, 38, ID_NS_BTN_VOZ_OUV, font)
  ui.btnVozRegravar = criarBotaoNs(dlg, t("Regravar", "Record again", "Grabar de nuevo"), 26 + (cw - 44) div 2, 24, (cw - 44) div 2, 38, ID_NS_BTN_VOZ_REG, font)
  ui.btnVozDesc = criarBotaoNs(dlg, t("Descartar", "Discard", "Descartar"), 18, 74, cw - 36, 34, ID_NS_BTN_VOZ_DESC, font)
  ui.btnVozPriv = criarBotaoNs(dlg, t("Quem pode ver, meus contatos", "Who can view, my contacts", "Quién puede ver, mis contactos"), 18, 114, cw - 36, 34, ID_NS_BTN_PRIV_V, font)
  ui.btnVozPub = criarBotaoNs(dlg, t("Publicar", "Post", "Publicar"), 18, 160, 160, 36, ID_NS_BTN_PUB_V, font)
  ui.btnVozCanc = criarBotaoNs(dlg, t("Cancelar", "Cancel", "Cancelar"), 190, 160, 160, 36, ID_NS_BTN_CANC_V, font)

proc createPrivacyControls(ui: var NewStatusControls, dlg: HWND, cw, ch: int, font: WPARAM) =
  # Quadro das três caixas: o leitor de tela diz "Quem pode ver" ao entrar nelas.
  ui.lblPrivTit = criarControleDlg(dlg, "BUTTON", t("Quem pode ver", "Who can view", "Quién puede ver"), BS_GROUPBOX, 10, 12, cw - 20, 114, ID_NS_PRIV_TIT, font)
  ui.chkPrivCont = mkCheck(dlg, t("Meus contatos", "My contacts", "Mis contactos"), 18, 36, cw - 36, 26, ID_NS_PRIV_CONT, true, font)
  ui.chkPrivExc = mkCheck(dlg, t("Meus contatos, exceto...", "My contacts, except...", "Mis contactos, excepto..."), 18, 66, cw - 36, 26, ID_NS_PRIV_EXC, false, font)
  ui.chkPrivApenas = mkCheck(dlg, t("Compartilhar apenas com...", "Share only with...", "Compartir solo con..."), 18, 96, cw - 36, 26, ID_NS_PRIV_APENAS, false, font)
  ui.lblPrivBusca = criarControleDlg(dlg, "STATIC", t("Pesquisar contatos", "Search contacts", "Buscar contactos"), SS_LEFT, 18, 128, cw - 36, 20, ID_NS_PRIV_LBL_BSC, font)
  ui.edPrivBusca = criarControleDlg(dlg, "EDIT", "", WS_TABSTOP or ES_AUTOHSCROLL, 18, 150, cw - 36, 26, ID_NS_PRIV_BUSCA, font, WS_EX_CLIENTEDGE)
  ui.lblPrivContag = criarControleDlg(dlg, "STATIC", "", SS_LEFT, 18, 180, cw - 36, 18, ID_NS_PRIV_CONTAG, font)
  ui.lstPrivCont = criarControleDlg(dlg, "LISTBOX", "", WS_TABSTOP or WS_VSCROLL or LBS_NOTIFY or LBS_NOINTEGRALHEIGHT,
    18, 200, cw - 36, ch - 256, ID_NS_PRIV_LISTA, font, WS_EX_CLIENTEDGE)
  definirNomeAcessivel(ui.lstPrivCont, t("Contatos", "Contacts", "Contactos"))
  ui.btnPrivOk = criarBotaoNs(dlg, t("Concluído", "Done", "Listo"), 18, ch - 46, 160, 34, ID_NS_PRIV_OK, font)
  ui.checksPriv = [ui.chkPrivCont, ui.chkPrivExc, ui.chkPrivApenas]

proc createNewStatusControls*(dlg: HWND, hFont: HFONT): NewStatusControls =
  ## Creates the controls of every screen. The order matters: each label comes right before its field.
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  let font = fontePadraoDialogo(hFont)
  result.createMenuControls(dlg, cw, font)
  result.createTextControls(dlg, cw, font)
  result.createMediaControls(dlg, cw, font)
  result.createVoiceControls(dlg, cw, font)
  result.createPrivacyControls(dlg, cw, ch, font)
  result.todosControles = @[
    result.btnMenuTexto, result.btnMenuMidia, result.btnMenuVoz, result.btnMenuFechar,
    result.lblTexto, result.edTexto, result.btnTxtEmojis, result.btnTxtCor, result.btnTxtFonte, result.btnTxtPriv, result.btnTxtPub, result.btnTxtCanc,
    result.lblMidiaDica, result.btnMidiaEscolher, result.btnMidiaCanc0,
    result.btnMidiaDet, result.lblLegenda, result.edLegenda, result.btnLegEmojis, result.btnMidiaTrocar, result.btnMidiaRem, result.btnMidiaPriv, result.btnMidiaPub, result.btnMidiaCanc1,
    result.btnVozGravar, result.btnVozAudioPc, result.btnVozPausar, result.btnVozParar, result.btnVozOuvir, result.btnVozRegravar, result.btnVozDesc, result.btnVozPriv, result.btnVozPub, result.btnVozCanc,
    result.lblPrivTit, result.chkPrivCont, result.chkPrivExc, result.chkPrivApenas, result.lblPrivBusca, result.edPrivBusca, result.lblPrivContag, result.lstPrivCont, result.btnPrivOk
  ]

proc mostrarCtrl*(h: HWND, ativo: bool) =
  if h == 0: return
  discard EnableWindow(h, if ativo: TRUE else: FALSE)
  discard ShowWindow(h, if ativo: SW_SHOW else: SW_HIDE)

proc algumModoPrivMarcado*(ui: NewStatusControls): bool =
  isChecked(ui.chkPrivCont) or isChecked(ui.chkPrivExc) or isChecked(ui.chkPrivApenas)

proc anunciarCheckboxPriv*(h: HWND, sempre: bool = true) =
  if h == 0 or (not sempre and leitorDeTelaAtivo()): return
  falar(getWinText(h) & (if isChecked(h): t(", marcado", ", checked", ", marcado") else: t(", desmarcado", ", unchecked", ", desmarcado")))

proc textoFocoAtual*(ui: NewStatusControls, h: HWND): string =
  if h == ui.edTexto: getWinText(ui.lblTexto) & ". " & getWinText(ui.edTexto)
  elif h == ui.edLegenda: getWinText(ui.lblLegenda) & ". " & getWinText(ui.edLegenda)
  elif h == ui.edPrivBusca: t("Pesquisar contatos", "Search contacts", "Buscar contactos")
  elif h == ui.lstPrivCont:
    let s = SendMessageW(ui.lstPrivCont, LB_GETCURSEL, 0, 0).int
    if s >= 0: listaTexto(ui.lstPrivCont, s) else: t("Contatos", "Contacts", "Contactos")
  elif h == ui.btnVozAudioPc: rotuloAudioSistema(false)
  elif h in ui.checksPriv: getWinText(h) & (if isChecked(h): t(", marcado", ", checked", ", marcado") else: t(", desmarcado", ", unchecked", ", desmarcado"))
  else: getWinText(h)
