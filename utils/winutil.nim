## Utilitários Win32 compartilhados (texto UTF-8 <-> UTF-16, listbox, leitor de tela)
import winim/lean


proc utf8ToWchar*(s: string): seq[WCHAR] =
  if s.len == 0: return @[WCHAR(0)]
  let n = MultiByteToWideChar(CP_UTF8, 0, s[0].unsafeAddr, s.len.cint, nil, 0)
  result = newSeq[WCHAR](n + 1)
  discard MultiByteToWideChar(CP_UTF8, 0, s[0].unsafeAddr, s.len.cint, result[0].addr, n)

proc wcharToUtf8*(w: ptr WCHAR, n: int): string =
  if n <= 0: return ""
  let u = WideCharToMultiByte(CP_UTF8, 0, w, n.cint, nil, 0, nil, nil)
  if u <= 0: return ""
  result = newString(u)
  discard WideCharToMultiByte(CP_UTF8, 0, w, n.cint, result[0].addr, u, nil, nil)

proc getWinText*(hwnd: HWND): string =
  let n = GetWindowTextLengthW(hwnd) + 1
  if n <= 1: return ""
  var w = newSeq[WCHAR](n)
  discard GetWindowTextW(hwnd, w[0].addr, n)
  wcharToUtf8(w[0].addr, n - 1)

proc setWinText*(hwnd: HWND, s: string) =
  var w = utf8ToWchar(s)
  discard SetWindowTextW(hwnd, w[0].addr)

proc listaAdicionar*(hwnd: HWND, s: string) =
  var w = utf8ToWchar(s)
  discard SendMessageW(hwnd, LB_ADDSTRING, 0, cast[LPARAM](w[0].addr))

proc listaTexto*(hwnd: HWND, idx: int): string =
  let len = SendMessageW(hwnd, LB_GETTEXTLEN, idx, 0).int
  if len <= 0: return ""
  var buf = newSeq[WCHAR](len + 1)
  discard SendMessageW(hwnd, LB_GETTEXT, idx, cast[LPARAM](buf[0].addr))
  wcharToUtf8(buf[0].addr, len)

proc setFont*(hwnd: HWND, hf: HFONT) =
  discard SendMessageW(hwnd, WM_SETFONT, cast[WPARAM](hf), TRUE)

proc apenasDigitos*(s: string): string =
  for c in s:
    if c in {'0'..'9'}: result.add c

proc leitorDeTelaAtivo*(): bool =
  ## NVDA, JAWS e outros avisam o Windows por este flag. Se estiver ligado,
  ## o app NÃO repete em voz própria o que o leitor já fala (evita fala dupla).
  var ativo: WINBOOL = 0
  discard SystemParametersInfoW(SPI_GETSCREENREADER, 0, ativo.addr, 0)
  ativo != 0
