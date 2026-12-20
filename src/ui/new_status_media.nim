## "New status": photo or video, chosen, pasted or dropped, and its caption.

import winim/lean
import std/os
import accessibility, attachments, i18n, new_status_state, new_status_controls, question_dialog, status_rules, winutil

proc mediaDetails*(d: NewStatusDialog): string =
  let nome = extractFilename(d.midiaCaminho)
  let tamTxt = formatFileSize(d.midiaVal.tamanho)
  if d.midiaVal.tipo == tmsVideo:
    t("Detalhes da mídia: ", "Media details: ", "Detalles del archivo: ") & nome & t(", vídeo ", ", video ", ", video ") & d.midiaVal.formato & ", " &
      formatarDuracaoFalada(d.midiaVal.duracaoSeg) & ", " & tamTxt
  else:
    t("Detalhes da mídia: ", "Media details: ", "Detalles del archivo: ") & nome & t(", foto ", ", photo ", ", foto ") & d.midiaVal.formato & ", " & tamTxt

proc confirmTextToMedia(d: NewStatusDialog): bool =
  ## Media pasted over a text status: asks first, then the text becomes the caption.
  if not askQuestion(d.dlg, t("Novo status", "New status", "Nuevo estado"),
      t("Colar essa mídia muda o status para foto ou vídeo. Continuar?", "Pasting this media changes the status to photo or video. Continue?", "Pegar este archivo cambia el estado a foto o video. ¿Seguir?"),
      "", t("Continuar", "Continue", "Seguir"), t("Cancelar", "Cancel", "Cancelar")):
    discard SetFocus(d.ui.edTexto)
    return false
  let txtAtual = getWinText(d.ui.edTexto)
  if txtAtual.len > 0:
    if textoCabeNoLimite(txtAtual, MAX_LEGENDA_STATUS):
      setWinText(d.ui.edLegenda, txtAtual)
    else:
      falar(t("A legenda foi limitada a 1.024 caracteres.", "The caption was limited to 1,024 characters.", "La leyenda se limitó a 1.024 caracteres."))
      setWinText(d.ui.edLegenda, txtAtual[0 ..< min(txtAtual.len, MAX_LEGENDA_STATUS)])
  true

proc confirmReplaceMedia(d: NewStatusDialog, focoErro: HWND): bool =
  if not askQuestion(d.dlg, t("Novo status", "New status", "Nuevo estado"),
      t("Substituir a mídia atual?", "Replace the current media?", "¿Reemplazar el archivo actual?"),
      "", t("Substituir", "Replace", "Reemplazar"), t("Cancelar", "Cancel", "Cancelar")):
    if focoErro != 0: discard SetFocus(focoErro)
    return false
  true

proc mediaAddedText(val: ValidacaoMidiaStatus, caminho: string, deClipboard: bool): string =
  let nome = extractFilename(caminho)
  if deClipboard:
    (if val.tipo == tmsVideo: t("Vídeo colado, ", "Pasted video, ", "Video pegado, ") & nome & t(", adicionado ao status.", ", added to the status.", ", añadido al estado.")
     else: t("Imagem colada, ", "Pasted image, ", "Imagen pegada, ") & nome & t(", adicionada ao status.", ", added to the status.", ", añadida al estado."))
  else:
    (if val.tipo == tmsVideo: t("Vídeo adicionado, ", "Video added, ", "Video añadido, ") & nome & ", " & formatarDuracaoFalada(val.duracaoSeg) & "."
     else: t("Foto adicionada, ", "Photo added, ", "Foto añadida, ") & nome & ".")

proc useMedia*(d: NewStatusDialog, caminho: string, deClipboard: bool, focoErro: HWND) =
  if caminho.len == 0: return
  let val = validarArquivoStatus(caminho)
  if not val.ok:
    falar(val.erro)
    if focoErro != 0 and IsWindowEnabled(focoErro) != 0: discard SetFocus(focoErro)
    return

  if d.telaAtual == stTexto:
    if not d.confirmTextToMedia(): return
  elif d.midiaCaminho.len > 0 and d.telaAtual == stMidiaPronta:
    if not d.confirmReplaceMedia(focoErro): return
  elif d.telaAtual == stVoz and not d.confirmDiscard(): return

  if d.telaAtual == stVoz: d.discardRecording()
  elif d.telaAtual == stPrivacidade: discard KillTimer(d.dlg, TIMER_PRIVACY_SEARCH)
  d.midiaCaminho = caminho
  d.midiaVal = val
  setWinText(d.ui.btnMidiaDet, d.mediaDetails())
  let msgFala = mediaAddedText(val, caminho, deClipboard)
  d.telaAtual = stMidiaPronta
  d.updateScreen(d.ui.btnMidiaDet, msgFala)

proc handlePaste*(d: NewStatusDialog, focoAtual: HWND): bool =
  let emCampoTexto = (focoAtual == d.ui.edTexto) or (focoAtual == d.ui.edLegenda) or (focoAtual == d.ui.edPrivBusca)
  var arqs = arquivosDaAreaDeTransferencia()
  if arqs.len == 0 and pastasIgnoradas > 0:
    falar(t("Pastas não são compatíveis com o status do WhatsApp. Use fotos em JPG, PNG ou WebP, ou vídeos em MP4 ou 3GP.",
      "Folders are not supported in WhatsApp status. Use JPG, PNG, or WebP photos, or MP4 or 3GP videos.",
      "Las carpetas no sirven para el estado de WhatsApp. Usa fotos JPG, PNG o WebP, o videos MP4 o 3GP."))
    return true
  var arqEscolhido = if arqs.len > 0: arqs[0] else: ""
  if arqEscolhido.len == 0:
    let temTxt = textoDaAreaDeTransferencia().len > 0
    if not temTxt: arqEscolhido = imagemClipboardParaTemp()
    if arqEscolhido.len == 0:
      if not emCampoTexto:
        falar(t("Nenhuma foto ou vídeo encontrado na área de transferência. Copie um arquivo, arraste ou pressione Enter para procurar no computador.",
          "No photo or video found on the clipboard. Copy a file, drag it, or press Enter to browse the computer.",
          "No hay foto ni video en el portapapeles. Copia un archivo, arrástralo o pulsa Enter para buscar en el computador."))
        return true
      return false
  d.useMedia(arqEscolhido, deClipboard = true,
                       focoErro = (if focoAtual == d.ui.edLegenda: d.ui.edLegenda elif d.midiaCaminho.len > 0: d.ui.btnMidiaTrocar else: focoAtual))
  true

proc openMediaScreen*(d: NewStatusDialog) =
  d.telaAtual = if d.midiaCaminho.len > 0: stMidiaPronta else: stMidiaEscolher
  let alvo = if d.telaAtual == stMidiaPronta: d.ui.btnMidiaDet else: d.ui.btnMidiaEscolher
  let falaEnt = if d.telaAtual == stMidiaPronta: d.mediaDetails()
                else: t("Escolha um arquivo ou arraste para cá. Pressione Enter para procurar ou Ctrl+V para colar.",
                  "Choose a file or drag it here. Press Enter to browse or Ctrl+V to paste.",
                  "Elige un archivo o arrástralo aquí. Pulsa Enter para buscar o Ctrl+V para pegar.")
  d.updateScreen(alvo, falaEnt)

proc chooseFile*(d: NewStatusDialog, id: int) =
  let alvoFoco = if id == ID_NS_BTN_TROCAR: d.ui.btnMidiaTrocar else: d.ui.btnMidiaEscolher
  let esc = escolherArquivoUnico(d.dlg, "StatusMidia")
  if esc.len > 0: d.useMedia(esc, deClipboard = false, focoErro = alvoFoco)
  else: discard SetFocus(alvoFoco)

proc removeMedia*(d: NewStatusDialog) =
  d.midiaCaminho = ""
  d.midiaVal = ValidacaoMidiaStatus()
  d.telaAtual = stMidiaEscolher
  d.updateScreen(d.ui.btnMidiaEscolher,
    t("Mídia removida. Escolha um arquivo ou arraste para cá. Pressione Enter para procurar ou Ctrl+V para colar.",
      "Media removed. Choose a file or drag it here. Press Enter to browse or Ctrl+V to paste.",
      "Archivo quitado. Elige un archivo o arrástralo aquí. Pulsa Enter para buscar o Ctrl+V para pegar."))
