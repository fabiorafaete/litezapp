## WhatsApp links that start the program or come from another copy of it.

import winim/lean
import std/[strutils, os]
import segundoplano, linkswhatsapp, whatsapp_links_screen
import main_window_state, window_return

var linkPendente* = ""   ## link do WhatsApp que abriu o programa (linha de comando ou outra cópia), ainda não aberto

proc linkDaLinhaDeComando*(): string =
  ## "LiteZapp.exe whatsapp://chat/?code=..." (o Windows chama assim pelo protocolo) ou um link https do WhatsApp.
  for i in 1 .. paramCount():
    let p = paramStr(i).strip()
    if p.toLowerAscii().startsWith("whatsapp:") or lerLinkWhatsApp(p).tipo != lwNenhum: return p
  ""

proc abrirLinkPendente*() =
  ## Só com a lista de conversas na tela e o WhatsApp conectado: a tela do link precisa do servidor.
  if linkPendente.len == 0 or telaAtual != tChat or offlineCache: return
  let link = linkPendente
  linkPendente = ""
  abrirLinkExterno(link)

proc receiveLink*(hwnd: HWND, lParam: LPARAM): LRESULT =
  # Outra cópia aberta por um link "whatsapp:" (site do convite, outro programa) manda o link para esta.
  let cds = cast[ptr COPYDATASTRUCT](lParam)
  if cds != nil and cds.dwData == ULONG_PTR(COPIA_LINK) and cds.cbData > 0 and cds.cbData < 4096:
    var link = newString(cds.cbData.int)
    copyMem(link[0].addr, cds.lpData, cds.cbData.int)
    linkPendente = link
    reaparecer()
    discard PostMessageW(hwnd, WM_ABRIR_LINK, 0, 0)   # abre depois de responder à outra cópia
    return 1
