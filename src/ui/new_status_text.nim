## "New status": text, background color, font and emojis.

import winim/lean
import std/strutils
import accessibility, emoji_picker, i18n, new_status_state, new_status_controls, status_rules, winutil

proc syncTextState*(d: NewStatusDialog) =
  if d.telaAtual != stTexto: return
  let t = getWinText(d.ui.edTexto)
  if t == d.textoAnterior: return
  d.textoAnterior = t
  let n = contarCaracteresStatus(t)
  discard EnableWindow(d.ui.btnTxtPub, if t.strip().len > 0: TRUE else: FALSE)
  if n < MAX_TEXTO_STATUS: d.avisou700 = false   # reaching the limit again is announced again
  if n < AVISO_CONTADOR_TEXTO_STATUS:
    d.avisou650 = false
  elif n >= MAX_TEXTO_STATUS:
    if not d.avisou700:
      d.avisou700 = true
      d.avisou650 = true
      falar(i18n.t("700 de 700 caracteres. Limite atingido.", "700 of 700 characters. Limit reached.", "700 de 700 caracteres. Límite alcanzado."), false)
  elif not d.avisou650:
    d.avisou650 = true
    falar(i18n.t("650 de 700 caracteres.", "650 of 700 characters.", "650 de 700 caracteres."), false)

proc openEmojisFor*(d: NewStatusDialog, edAlvo: HWND) =
  if edAlvo == 0: return
  abrirSeletorEmojisParaEdit(d.dlg, d.hFont, edAlvo)
  d.syncTextState()

proc nextColorOrFont*(d: NewStatusDialog, ehCor: bool, delta: int) =
  if ehCor:
    d.corIdx = nextIndex(d.corIdx, delta, CORES_FUNDO_STATUS.len)
    let r = t("Cor de fundo, ", "Background color, ", "Color de fondo, ") & statusColorName(d.corIdx)
    setWinText(d.ui.btnTxtCor, r)
    falar(r & ".")
  else:
    d.fonteIdx = nextIndex(d.fonteIdx, delta, FONTES_STATUS.len)
    let r = t("Fonte, ", "Font, ", "Fuente, ") & statusFontName(d.fonteIdx)
    setWinText(d.ui.btnTxtFonte, r)
    falar(r & ".")
