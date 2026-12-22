## Pieces shared by the pages of the Settings window: the window itself, the groups and the controls.
## Pages create their controls without text: `applyTexts` of each page writes them, also when the language changes.

import winim/lean
import i18n, winutil

const
  WINDOW_WIDTH* = 640
  GROUP_WIDTH* = WINDOW_WIDTH - 32   ## groups go from margin to margin
  TAB_STRIP_HEIGHT* = 28             ## the tabs are only a thin strip at the top
  CONTENT_TOP* = 8 + TAB_STRIP_HEIGHT + 8

type
  GrupoCfg* = enum   ## the screen reader says the name of the group when entering its controls
    gcAparencia, gcInicio, gcAvisos, gcAtalho, gcVolumes, gcSons, gcDispositivos, gcTesteMic,
    gcDownload, gcLinkVideo, gcPastaMidia, gcLimpeza, gcTranscricao, gcCreditos, gcLocked

var
  settingsWindow*: HWND = 0
  groupWindows*: array[GrupoCfg, HWND]

proc nomeGrupo(g: GrupoCfg): string =
  case g
  of gcAparencia: t("Idioma e aparência", "Language and appearance", "Idioma y apariencia")
  of gcInicio: t("Abrir e fechar o programa", "Opening and closing the program", "Abrir y cerrar el programa")
  of gcAvisos: t("Avisos e atualizações", "Notices and updates", "Avisos y actualizaciones")
  of gcAtalho: t("Atalhos de teclado", "Keyboard shortcuts", "Atajos de teclado")
  of gcVolumes: t("Volumes", "Volumes", "Volúmenes")
  of gcSons: t("Sons do programa", "Program sounds", "Sonidos del programa")
  of gcDispositivos: t("Dispositivos", "Devices", "Dispositivos")
  of gcTesteMic: t("Teste do microfone", "Microphone test", "Prueba del micrófono")
  of gcDownload: t("Download automático", "Automatic download", "Descarga automática")
  of gcLinkVideo: t("Links", "Links", "Enlaces")
  of gcPastaMidia: t("Pasta das mídias", "Media folder", "Carpeta de archivos")
  of gcLimpeza: t("Limpeza", "Cleanup", "Limpieza")
  of gcTranscricao: t("Como transcrever", "How to transcribe", "Cómo transcribir")
  of gcLocked: t("Conversas trancadas", "Locked chats", "Chats bloqueados")
  of gcCreditos: t("Desenvolvido por", "Developed by", "Desarrollado por")

proc applyGroupTexts*() =
  for g in GrupoCfg:
    if groupWindows[g] != 0: setWinText(groupWindows[g], nomeGrupo(g))

proc fillCombo*(cb: HWND, itens: openArray[string], sel: int) =
  if cb == 0: return
  discard SendMessageW(cb, CB_RESETCONTENT, 0, 0)
  for item in itens:
    var w = utf8ToWchar(item)
    discard SendMessageW(cb, CB_ADDSTRING, 0, cast[LPARAM](w[0].addr))
  discard SendMessageW(cb, CB_SETCURSEL, max(0, sel).WPARAM, 0)

proc newLabel*(hwnd: HINSTANCE, pai: HWND, x, y, w, h: int): HWND =
  CreateWindowW("STATIC", "", WS_CHILD or SS_LEFT, x.int32, y.int32, w.int32, h.int32,
    pai, 0, hwnd, nil)

proc newGroup*(hInst: HINSTANCE, pai: HWND, g: GrupoCfg, x, y, w, h: int): HWND =
  ## Quadro com nome. Criado antes dos controles dele (e cobrindo a área deles): é assim que o leitor de tela
  ## sabe de qual quadro cada controle é.
  result = CreateWindowW("BUTTON", "", WS_CHILD or WS_GROUP or BS_GROUPBOX,
    x.int32, y.int32, w.int32, h.int32, pai, 0, hInst, nil)
  groupWindows[g] = result

proc startGroup*(h: HWND) =
  ## Primeiro controle de cada bloco: as setas não passam de um quadro para o outro.
  discard SetWindowLongPtrW(h, GWL_STYLE, GetWindowLongPtrW(h, GWL_STYLE) or WS_GROUP.LONG_PTR)

proc newCheckbox*(hwnd: HINSTANCE, pai: HWND, id, x, y, w: int): HWND =
  CreateWindowW("BUTTON", "", WS_CHILD or WS_TABSTOP or BS_AUTOCHECKBOX,
    x.int32, y.int32, w.int32, 22, pai, cast[HMENU](id), hwnd, nil)

proc newCombo*(hwnd: HINSTANCE, pai: HWND, id, x, y, w: int, itens: openArray[string]): HWND =
  result = CreateWindowW("COMBOBOX", "", WS_CHILD or WS_TABSTOP or WS_VSCROLL or CBS_DROPDOWNLIST,
    x.int32, y.int32, w.int32, 200, pai, cast[HMENU](id), hwnd, nil)
  for item in itens:
    var w2 = utf8ToWchar(item)
    discard SendMessageW(result, CB_ADDSTRING, 0, cast[LPARAM](w2[0].addr))

proc newButton*(hInst: HINSTANCE, pai: HWND, id, x, y, w: int, style = 0): HWND =
  CreateWindowW("BUTTON", "", WS_CHILD or WS_TABSTOP or BS_PUSHBUTTON or style.DWORD,
    x.int32, y.int32, w.int32, 28, pai, cast[HMENU](id), hInst, nil)

proc shellExecuteW(hwnd: HWND, operacao, arquivo, parametros, pasta: LPCWSTR, show: cint): HINSTANCE
  {.stdcall, dynlib: "shell32", importc: "ShellExecuteW".}

proc openWithWindows*(url: string) =
  var wOp = utf8ToWchar("open")
  var wUrl = utf8ToWchar(url)
  discard shellExecuteW(settingsWindow, wOp[0].addr, wUrl[0].addr, nil, nil, SW_SHOWNORMAL)
