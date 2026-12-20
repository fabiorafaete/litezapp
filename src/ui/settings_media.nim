## Settings, Media page: downloaded files, clearing chats, and videos from links.

import winim/[lean, inc/commctrl]
import accessibility, config, i18n, media_storage, question_dialog, settings_controls, winutil
from attachment_rules import formatFileSize
from chat_menus import EscolhaLimparTodas, perguntarLimparTodas
from chat_menu_actions import limparTodasConversas

const
  ID_BTN_ABRIR_PASTA_MIDIA = 500
  ID_BTN_LIMPAR_MIDIA      = 501
  ID_CHK_BAIXAR_MIDIAS     = 502   ## desmarcado por padrão: fora a voz nova, mídia só baixa quando o usuário abre
  ID_BTN_LIMPAR_TODAS      = 503   ## acts at once, does not wait for OK
  ID_SKIP_LIST             = 504
  SKIP_LIST_HEIGHT         = 92
  ID_CHK_VIDEO_LINK        = 550   ## desmarcado por padrão: vídeo de link tocado dentro da conversa
  ID_CHK_LINK_PREVIEW      = 551

var
  previewCheck, hwndChkVideoLink, hwndChkBaixarMidias, hwndLblMidia, hwndEditMidia, skipLabel, skipList: HWND
  fillingSkipList = false   ## the list is being written by the program, not by the person

type MediaSnapshot* = object
  autoDownload, linkVideo, linkPreviews: bool
  skip: set[CategoriaMidia]

proc kindName(c: CategoriaMidia): string =
  case c
  of cmImagem: t("Imagens", "Images", "Imágenes")
  of cmVoz: t("Mensagens de voz", "Voice messages", "Mensajes de voz")
  of cmAudio: t("Áudios", "Audio files", "Audios")
  of cmVideo: t("Vídeos", "Videos", "Videos")
  of cmDocumento: t("Documentos", "Documents", "Documentos")

proc fillSkipList() =
  ## One row per kind of media, in the order of CategoriaMidia. Checked = does not download by itself.
  if skipList == 0: return
  fillingSkipList = true
  defer: fillingSkipList = false
  let skip = config.autoDownloadSkip()
  for c in CategoriaMidia:
    var text = utf8ToWchar(kindName(c))
    var item = LVITEMW(mask: LVIF_TEXT, iItem: ord(c).int32, pszText: cast[LPWSTR](text[0].addr))
    if SendMessageW(skipList, LVM_GETITEMCOUNT, 0, 0).int <= ord(c):
      discard SendMessageW(skipList, LVM_INSERTITEMW, 0, cast[LPARAM](item.addr))
    else:
      discard SendMessageW(skipList, LVM_SETITEMW, 0, cast[LPARAM](item.addr))
    var state = LVITEMW(stateMask: LVIS_STATEIMAGEMASK.UINT, state: (if c in skip: 0x2000 else: 0x1000).UINT)
    discard SendMessageW(skipList, LVM_SETITEMSTATE, ord(c).WPARAM, cast[LPARAM](state.addr))
  if SendMessageW(skipList, LVM_GETNEXTITEM, cast[WPARAM](-1), LVNI_FOCUSED.LPARAM).int < 0:
    var first = LVITEMW(stateMask: (LVIS_FOCUSED or LVIS_SELECTED).UINT, state: (LVIS_FOCUSED or LVIS_SELECTED).UINT)
    discard SendMessageW(skipList, LVM_SETITEMSTATE, 0, cast[LPARAM](first.addr))

proc enableSkipList() =
  ## The list only matters with the automatic download on.
  discard EnableWindow(skipList, (if config.baixarMidiasAuto(): TRUE else: FALSE))

proc handleNotify*(lParam: LPARAM): bool =
  ## WM_NOTIFY: an item was checked or unchecked. Applies at once, like the other settings.
  let nm = cast[ptr NMHDR](lParam)
  if nm == nil or skipList == 0 or nm.hwndFrom != skipList: return false
  if cast[int32](nm.code) == LVN_ITEMCHANGED and not fillingSkipList:
    let change = cast[LPNMLISTVIEW](lParam)
    let before = change.uOldState and LVIS_STATEIMAGEMASK.UINT
    let now = change.uNewState and LVIS_STATEIMAGEMASK.UINT
    if before != now and now != 0 and change.iItem >= 0 and change.iItem <= ord(high(CategoriaMidia)):
      var skip = config.autoDownloadSkip()
      if now == 0x2000: skip.incl CategoriaMidia(change.iItem)
      else: skip.excl CategoriaMidia(change.iItem)
      config.setAutoDownloadSkip(skip)
  true

proc loadValues*() =
  setChecked(hwndChkBaixarMidias, config.baixarMidiasAuto())
  setChecked(hwndChkVideoLink, config.videoNaConversa())
  setChecked(previewCheck, config.linkPreviews())
  fillSkipList()
  enableSkipList()

proc applyTexts*() =
  if hwndChkBaixarMidias == 0: return
  if hwndChkBaixarMidias != 0: setWinText(hwndChkBaixarMidias, t("Baixar mídias automaticamente",
    "Download media automatically", "Descargar archivos automáticamente"))
  definirDica(hwndChkBaixarMidias, t("Desmarcado, só as mensagens de voz baixam sozinhas. O resto baixa quando você abre.",
    "Unchecked, only voice messages download by themselves. The rest downloads when you open it.",
    "Sin marcar, solo los mensajes de voz se descargan solos. El resto se descarga al abrirlo."))
  if skipLabel != 0:
    let name = t("Não baixar automaticamente:", "Don't download automatically:", "No descargar automáticamente:")
    setWinText(skipLabel, name)
    setWinText(skipList, name)
    fillSkipList()
  if hwndChkVideoLink != 0: setWinText(hwndChkVideoLink, t("Tentar reproduzir vídeos pelo link (YouTube, TikTok e outros)", "Try to play videos from links (YouTube, TikTok, and others)", "Intentar reproducir videos desde el enlace (YouTube, TikTok y otros)"))
  definirDica(hwndChkVideoLink, t("O vídeo toca dentro da conversa, sem abrir o navegador.",
    "The video plays inside the chat, without opening the browser.",
    "El video se reproduce dentro del chat, sin abrir el navegador."))
  if previewCheck != 0: setWinText(previewCheck, t("Enviar links com prévia (título e imagem da página)",
    "Send links with a preview (title and image of the page)", "Enviar enlaces con vista previa (título e imagen de la página)"))
  if hwndLblMidia != 0: setWinText(hwndLblMidia, t(
    "Onde ficam as mídias baixadas do WhatsApp",
    "Where media downloaded from WhatsApp is kept",
    "Dónde se guardan los archivos descargados de WhatsApp"))
  let btnAbrir = GetDlgItem(settingsWindow, ID_BTN_ABRIR_PASTA_MIDIA)
  if btnAbrir != 0: setWinText(btnAbrir, t("Abrir pasta", "Open folder", "Abrir carpeta"))
  let btnLimpar = GetDlgItem(settingsWindow, ID_BTN_LIMPAR_MIDIA)
  if btnLimpar != 0: setWinText(btnLimpar, t("Limpar mídia baixada", "Clear downloaded media", "Borrar archivos descargados"))
  definirDica(btnLimpar, t("Apaga os arquivos deste computador. As conversas continuam.",
    "Deletes the files from this computer. The chats stay.",
    "Borra los archivos de este equipo. Los chats siguen."))
  let btnLimparTodas = GetDlgItem(settingsWindow, ID_BTN_LIMPAR_TODAS)
  if btnLimparTodas != 0:
    setWinText(btnLimparTodas, t("Limpar todas as conversas", "Clear all chats", "Vaciar todos los chats"))
    definirDica(btnLimparTodas, t("Antes, pergunta onde limpar e o que mais apagar.",
      "First it asks where to clear and what else to delete.",
      "Antes pregunta dónde vaciar y qué más eliminar."))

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
      if askQuestion(settingsWindow,
          t("Limpar mídia baixada", "Clear downloaded media", "Borrar archivos descargados"),
          t("Limpar toda a mídia baixada?", "Clear all downloaded media?", "¿Borrar todos los archivos descargados?"),
          t("Isso vai apagar todas as fotos, vídeos, mensagens de voz, áudios e documentos baixados do WhatsApp.\n\n" &
            "As conversas continuam, só a mídia já baixada é removida (o que ainda não foi aberto " &
            "precisa ser baixado de novo quando você for ver). Esta ação não pode ser desfeita.",
            "This deletes every photo, video, voice message, audio file and document already downloaded from WhatsApp.\n\n" &
            "Chats stay. Only downloaded media is removed (anything not opened yet has to be downloaded again). This cannot be undone.",
            "Esto borra todas las fotos, videos, mensajes de voz, audios y documentos ya descargados de WhatsApp.\n\n" &
            "Los chats siguen. Solo se quitan los archivos descargados (lo que todavía no se abrió hay que bajarlo de nuevo). No se puede deshacer."),
          t("Limpar", "Clear", "Borrar"), t("Cancelar", "Cancel", "Cancelar")):
        media_storage.apagarMidiaBaixada()
        falar(t("Mídia baixada removida.", "Downloaded media removed.", "Archivos descargados eliminados."))
  of ID_BTN_LIMPAR_TODAS:
    if code == BN_CLICKED: perguntarELimparTodas()
  of ID_CHK_BAIXAR_MIDIAS:
    if code == BN_CLICKED:
      config.definirBaixarMidiasAuto(isChecked(hwndChkBaixarMidias))
      enableSkipList()
  of ID_CHK_VIDEO_LINK:
    if code == BN_CLICKED: config.definirVideoNaConversa(isChecked(hwndChkVideoLink))
  of ID_CHK_LINK_PREVIEW:
    if code == BN_CLICKED: config.setLinkPreviews(isChecked(previewCheck))
  else: discard

proc createMediaPage*(hInst: HINSTANCE, pai: HWND): seq[HWND] =
  let downloadGroup = newGroup(hInst, pai, gcDownload, 8, CONTENT_TOP, GROUP_WIDTH, SKIP_LIST_HEIGHT + 82)
  hwndChkBaixarMidias = newCheckbox(hInst, pai, ID_CHK_BAIXAR_MIDIAS, 16, CONTENT_TOP + 20, 580)
  startGroup(hwndChkBaixarMidias)
  skipLabel = newLabel(hInst, pai, 16, CONTENT_TOP + 50, 500, 20)
  skipList = CreateWindowExW(WS_EX_CLIENTEDGE, "SysListView32", "",
    WS_CHILD or WS_TABSTOP or LVS_REPORT or LVS_NOCOLUMNHEADER or LVS_SINGLESEL or LVS_SHOWSELALWAYS,
    16, (CONTENT_TOP + 72).int32, 360, SKIP_LIST_HEIGHT, pai, cast[HMENU](ID_SKIP_LIST), hInst, nil)
  let styles = (LVS_EX_CHECKBOXES or LVS_EX_FULLROWSELECT).LPARAM
  discard SendMessageW(skipList, LVM_SETEXTENDEDLISTVIEWSTYLE, styles.WPARAM, styles)
  var column = LVCOLUMNW(mask: LVCF_WIDTH, cx: 330)
  discard SendMessageW(skipList, LVM_INSERTCOLUMNW, 0, cast[LPARAM](column.addr))
  let linkTop = CONTENT_TOP + SKIP_LIST_HEIGHT + 90
  let linkGroup = newGroup(hInst, pai, gcLinkVideo, 8, linkTop, GROUP_WIDTH, 78)
  hwndChkVideoLink = newCheckbox(hInst, pai, ID_CHK_VIDEO_LINK, 16, linkTop + 20, 580)
  startGroup(hwndChkVideoLink)
  previewCheck = newCheckbox(hInst, pai, ID_CHK_LINK_PREVIEW, 16, linkTop + 46, 580)
  let y0 = linkTop + 52   # the next group starts 34 below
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
  result = @[downloadGroup, hwndChkBaixarMidias, skipLabel, skipList, linkGroup, hwndChkVideoLink, previewCheck, quadroPasta, hwndLblMidia, hwndEditMidia, btnAbrir,
             quadroLimpeza, btnLimpar, btnLimparTodas]

proc takeSnapshot*(): MediaSnapshot =
  MediaSnapshot(autoDownload: config.baixarMidiasAuto(), linkVideo: config.videoNaConversa(), linkPreviews: config.linkPreviews(),
                skip: config.autoDownloadSkip())

proc restore*(s: MediaSnapshot) =
  if takeSnapshot() == s: return
  config.definirBaixarMidiasAuto(s.autoDownload)
  config.definirVideoNaConversa(s.linkVideo)
  config.setLinkPreviews(s.linkPreviews)
  config.setAutoDownloadSkip(s.skip)
  loadValues()
