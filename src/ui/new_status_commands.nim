## "New status": what each button does.

import winim/lean
import accessibility, i18n, new_status_media, new_status_posting, new_status_privacy, new_status_state,
  new_status_text, new_status_voice, new_status_controls

const
  EN_CHANGE_NS = 0x0300

proc handleCommand*(d: NewStatusDialog, id, code: int) =
  case id
  of ID_NS_ED_TEXTO:
    if code == EN_CHANGE_NS: d.syncTextState()
  of ID_NS_PRIV_BUSCA:
    if code == EN_CHANGE_NS and d.telaAtual == stPrivacidade: d.handlePrivacySearch()
  of ID_NS_PRIV_LISTA: d.handlePrivacyList(code)
  of ID_NS_MENU_TEXTO:
    d.telaAtual = stTexto
    d.updateScreen(d.ui.edTexto, t("Texto do status, limite de 700 caracteres.", "Status text, 700 character limit.", "Texto del estado, límite de 700 caracteres."))
  of ID_NS_MENU_MIDIA: d.openMediaScreen()
  of ID_NS_MENU_VOZ:
    d.telaAtual = stVoz
    d.updateScreen(d.ui.btnVozGravar, t("Status de voz. Mensagem de voz.", "Voice status. Voice message.", "Estado de voz. Mensaje de voz."))
  of ID_NS_MENU_FECHAR, ID_NS_BTN_CANC_T, ID_NS_BTN_CANC_M0, ID_NS_BTN_CANC_M1, ID_NS_BTN_CANC_V:
    if d.confirmDiscard(): d.encerrarDlg = true
  of ID_NS_BTN_EMOJIS_T: d.openEmojisFor(d.ui.edTexto)
  of ID_NS_BTN_EMOJIS_L: d.openEmojisFor(d.ui.edLegenda)
  of ID_NS_BTN_COR:   d.nextColorOrFont(true, 1)
  of ID_NS_BTN_FONTE: d.nextColorOrFont(false, 1)
  of ID_NS_BTN_PRIV_T, ID_NS_BTN_PRIV_M, ID_NS_BTN_PRIV_V: d.openPrivacyScreen(id)
  of ID_NS_PRIV_CONT: d.choosePrivacyMode(d.ui.chkPrivCont, manterMarcado = false)
  of ID_NS_PRIV_EXC:  d.choosePrivacyMode(d.ui.chkPrivExc, manterMarcado = false)
  of ID_NS_PRIV_APENAS: d.choosePrivacyMode(d.ui.chkPrivApenas, manterMarcado = false)
  of ID_NS_PRIV_OK:   d.confirmPrivacy()
  of ID_NS_BTN_ESCOLHER, ID_NS_BTN_TROCAR: d.chooseFile(id)
  of ID_NS_BTN_REMOVER: d.removeMedia()
  of ID_NS_BTN_DETALHES:
    falar(d.mediaDetails())
  of ID_NS_BTN_VOZ_REC, ID_NS_BTN_VOZ_PAR:
    d.toggleRecording()
  of ID_NS_BTN_VOZ_PC:
    d.openAudioMenu()
  of ID_NS_BTN_VOZ_PAU:
    d.toggleRecordingPause()
  of ID_NS_BTN_VOZ_OUV: d.togglePreview()
  of ID_NS_BTN_VOZ_REG:
    d.discardRecording()
    d.toggleRecording()
  of ID_NS_BTN_VOZ_DESC:
    d.discardRecording()
    d.updateScreen(d.ui.btnVozGravar, t("Gravação descartada.", "Recording discarded.", "Grabación descartada."))
  of ID_NS_BTN_PUB_T, ID_NS_BTN_PUB_M, ID_NS_BTN_PUB_V:
    d.postNow()
  else: discard
