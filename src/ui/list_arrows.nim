## Listas só andam para cima e para baixo: seta para a esquerda ou para a direita (sem Shift, Ctrl
## ou Alt) numa lista do Windows (ListBox) não faz nada, em qualquer janela do LiteZapp.
## Shift/Ctrl + setas continuam livres (avançar o áudio, trocar o status etc.).
## Com um menu aberto elas passam: o foco continua na lista, mas quem anda é o menu.
## Um gancho só, no thread da tela, vale também para os diálogos que têm laço próprio.
## The same hook stops Enter and Space held down after they moved the focus (key_press.heldAfterFocusMoved)
## and makes Ctrl+Backspace delete the word in the text fields (word_delete.nim).
import winim/lean
import std/strutils
import key_press, word_delete

var gancho: HHOOK

proc ehListaSimples(h: HWND): bool =
  var buf: array[32, uint16]
  let n = GetClassNameW(h, cast[LPWSTR](addr buf[0]), buf.len.int32)
  if n <= 0: return false
  var nome = ""
  for i in 0 ..< n: nome.add char(buf[i] and 0xFF)
  if nome.toLowerAscii() != "listbox": return false
  (GetWindowLongW(h, GWL_STYLE) and LBS_MULTICOLUMN) == 0

proc menuAberto(): bool =
  var info = GUITHREADINFO(cbSize: DWORD(sizeof(GUITHREADINFO)))
  GetGUIThreadInfo(GetCurrentThreadId(), info.addr) != 0 and (info.flags and GUI_INMENUMODE) != 0

proc aoMensagem(code: int32, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  if code == HC_ACTION and lParam != 0:
    let m = cast[ptr MSG](lParam)
    if m.message == WM_KEYDOWN and (m.wParam == VK_LEFT or m.wParam == VK_RIGHT) and
       (GetKeyState(VK_SHIFT) and 0x8000) == 0 and (GetKeyState(VK_CONTROL) and 0x8000) == 0 and
       (GetKeyState(VK_MENU) and 0x8000) == 0 and ehListaSimples(m.hwnd) and
       not menuAberto():
      m.message = WM_NULL
    elif m.message == WM_KEYDOWN and (m.wParam == VK_RETURN or m.wParam == VK_SPACE) and
         heldAfterFocusMoved(m.wParam.int, m.hwnd, (m.lParam and (1 shl 30)) != 0, menuAberto()):
      m.message = WM_NULL
    elif wParam == PM_REMOVE and asksToDeleteWord(m[]) and not menuAberto() and deleteWordBefore(m.hwnd):
      m.message = WM_NULL                      # or the field would type the character of Ctrl+Backspace
  CallNextHookEx(gancho, code, wParam, lParam)

proc instalarBloqueioSetasListas*() =
  if gancho != 0: return
  gancho = SetWindowsHookExW(WH_GETMESSAGE, aoMensagem, 0, GetCurrentThreadId())
