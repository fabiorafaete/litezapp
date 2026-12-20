## Settings, Media storage and Playback pages: downloaded files, clearing chats, and videos from links.

import winim/lean
import accessibility, config, i18n, media_storage, settings_controls, winutil
from attachment_rules import formatFileSize
from chat_menus import EscolhaLimparTodas, perguntarLimparTodas
from chat_menu_actions import limparTodasConversas

const
  ID_BTN_ABRIR_PASTA_MIDIA = 500
  ID_BTN_LIMPAR_MIDIA      = 501
  ID_CHK_BAIXAR_MIDIAS     = 502   ## desmarcado por padrão: mídia só baixa quando o usuário abre
  ID_BTN_LIMPAR_TODAS      = 503   ## acts at once, does not wait for OK
  ID_CHK_VIDEO_LINK        = 550   ## desmarcado por padrão: vídeo de link tocado dentro da conversa

var
  hwndChkVideoLink, hwndChkBaixarMidias, hwndLblMidia, hwndEditMidia: HWND

type MediaSnapshot* = object
  autoDownload, linkVideo: bool

proc loadValues*() =
  setChecked(hwndChkBaixarMidias, config.baixarMidiasAuto())
  setChecked(hwndChkVideoLink, config.videoNaConversa())

proc applyTexts*() =
  if hwndChkBaixarMidias == 0: return
  if hwndChkBaixarMidias != 0: setWinText(hwndChkBaixarMidias, t("Baixar mídias automaticamente", "Download media automatically", "Descargar archivos automáticamente"))
  if hwndChkVideoLink != 0: setWinText(hwndChkVideoLink, t("Tentar reproduzir vídeos pelo link (YouTube, TikTok e outros)", "Try to play videos from links (YouTube, TikTok, and others)", "Intentar reproducir videos desde el enlace (YouTube, TikTok y otros)"))
  if hwndLblMidia != 0: setWinText(hwndLblMidia, t(
    "Onde ficam as mídias baixadas do WhatsApp",
    "Where media downloaded from WhatsApp is kept",
    "Dónde se guardan los archivos descargados de WhatsApp"))
  let btnAbrir = GetDlgItem(settingsWindow, ID_BTN_ABRIR_PASTA_MIDIA)
  if btnAbrir != 0: setWinText(btnAbrir, t("Abrir pasta", "Open folder", "Abrir carpeta"))
  let btnLimpar = GetDlgItem(settingsWindow, ID_BTN_LIMPAR_MIDIA)
  if btnLimpar != 0: setWinText(btnLimpar, t("Limpar mídia baixada", "Clear downloaded media", "Borrar archivos descargados"))
  let btnLimparTodas = GetDlgItem(settingsWindow, ID_BTN_LIMPAR_TODAS)
  if btnLimparTodas != 0:
    setWinText(btnLimparTodas, t("Limpar todas as conversas", "Clear all chats", "Vaciar todos los chats"))

proc perguntarELimparTodas() =
  ## Age na hora, como "Limpar mídia baixada": o Cancelar das Configurações não desfaz.
  let tamanho = media_storage.tamanhoMidiaBaixada()
  var escolha: EscolhaLimparTodas
  if perguntarLimparTodas(settingsWindow, (if tamanho > 0: formatFileSize(tamanho) else: ""), escolha):
    limparTodasConversas(escolha.noWhatsapp, escolha.apagarConversas, escolha.apagarMidias)

proc handleCommand*(id, code: int) =
  case id
  of ID_BTN_ABRIR_PASTA_MIDIA:
    if code == BN_CLICKED: openWithWindows(media_storage.pastaMidia())
  of ID_BTN_LIMPAR_MIDIA:
    if code == BN_CLICKED:
      if MessageBoxW(settingsWindow,
          t("Isso vai apagar todas as fotos, vídeos, áudios e documentos baixados do WhatsApp.\n\n" &
            "As conversas continuam, só a mídia já baixada é removida (o que ainda não foi aberto " &
            "precisa ser baixado de novo quando você for ver). Esta ação não pode ser desfeita.\n\n" &
            "Continuar?",
            "This deletes every photo, video, audio and document already downloaded from WhatsApp.\n\n" &
            "Chats stay. Only downloaded media is removed (anything not opened yet has to be downloaded again). This cannot be undone.\n\n" &
            "Continue?",
            "Esto borra todas las fotos, videos, audios y documentos ya descargados de WhatsApp.\n\n" &
            "Los chats siguen. Solo se quitan los archivos descargados (lo que todavía no se abrió hay que bajarlo de nuevo). No se puede deshacer.\n\n" &
            "¿Continuar?"),
          t("Limpar mídia baixada", "Clear downloaded media", "Borrar archivos descargados"),
          MB_YESNO or MB_ICONWARNING or MB_DEFBUTTON2) == IDYES:
        media_storage.apagarMidiaBaixada()
        falar(t("Mídia baixada removida.", "Downloaded media removed.", "Archivos descargados eliminados."))
  of ID_BTN_LIMPAR_TODAS:
    if code == BN_CLICKED: perguntarELimparTodas()
  of ID_CHK_BAIXAR_MIDIAS:
    if code == BN_CLICKED:
      config.definirBaixarMidiasAuto(isChecked(hwndChkBaixarMidias))
  of ID_CHK_VIDEO_LINK:
    if code == BN_CLICKED: config.definirVideoNaConversa(isChecked(hwndChkVideoLink))
  else: discard

proc createMediaPage*(hInst: HINSTANCE, pai: HWND): seq[HWND] =
  let y0 = CONTENT_TOP
  hwndChkBaixarMidias = newCheckbox(hInst, pai, ID_CHK_BAIXAR_MIDIAS, 16, y0, 440)
  let quadroPasta = newGroup(hInst, pai, gcPastaMidia, 8, y0 + 34, GROUP_WIDTH, 110)
  hwndLblMidia = newLabel(hInst, pai, 16, y0 + 54, 500, 20)
  # Campo só de leitura: entra no Tab, então o caminho pode ser lido e copiado pelo teclado.
  hwndEditMidia = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", media_storage.pastaMidia(),
    WS_CHILD or WS_TABSTOP or ES_READONLY or ES_AUTOHSCROLL,
    16, (y0 + 76).int32, (GROUP_WIDTH - 20).int32, 26, pai, 0, hInst, nil)
  let btnAbrir = CreateWindowW("BUTTON", "", WS_CHILD or WS_TABSTOP or BS_PUSHBUTTON,
    16, (y0 + 108).int32, 150, 28, pai, cast[HMENU](ID_BTN_ABRIR_PASTA_MIDIA), hInst, nil)
  let quadroLimpeza = newGroup(hInst, pai, gcLimpeza, 8, y0 + 154, GROUP_WIDTH, 62)
  let btnLimpar = newButton(hInst, pai, ID_BTN_LIMPAR_MIDIA, 16, y0 + 176, 220, WS_GROUP)
  let btnLimparTodas = newButton(hInst, pai, ID_BTN_LIMPAR_TODAS, 246, y0 + 176, 220)
  startGroup(hwndLblMidia)
  result = @[hwndChkBaixarMidias, quadroPasta, hwndLblMidia, hwndEditMidia, btnAbrir,
             quadroLimpeza, btnLimpar, btnLimparTodas]

proc createPlaybackPage*(hInst: HINSTANCE, pai: HWND): seq[HWND] =
  hwndChkVideoLink = newCheckbox(hInst, pai, ID_CHK_VIDEO_LINK, 16, CONTENT_TOP, 580)
  result = @[hwndChkVideoLink]

proc takeSnapshot*(): MediaSnapshot =
  MediaSnapshot(autoDownload: config.baixarMidiasAuto(), linkVideo: config.videoNaConversa())

proc restore*(s: MediaSnapshot) =
  config.definirBaixarMidiasAuto(s.autoDownload)
  config.definirVideoNaConversa(s.linkVideo)
  loadValues()
