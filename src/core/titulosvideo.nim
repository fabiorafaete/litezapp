## Busca do título dos vídeos de link, fora da thread da interface.
##
##   - no máximo 2 buscas ao mesmo tempo; as mensagens mais recentes primeiro;
##   - prazo total curto por link: se o site não responde, o botão fica só "Reproduzir vídeo";
##   - leitura mínima: oEmbed ou só o começo da página (regras em regras_player.consultaTitulo);
##   - o mesmo link nunca é buscado duas vezes ao mesmo tempo, e o que falhou só é tentado de novo ao reabrir a conversa.
##
## Usa o WinHTTP do Windows, que deixa parar no meio da página e cumprir o prazo. Quem guarda o título no banco é
## a conversa (CMD_TITULO_VIDEO), ao receber WM_TITULO_VIDEO.

import std/[locks, sets, strutils, uri]
import winim/lean
import winim/inc/winhttp
import regras_player

const
  WM_TITULO_VIDEO* = (WM_APP + 45).UINT   ## chegou título: a conversa lê com proximoTituloVideo
  BUSCAS_SIMULTANEAS = 2
  PROXY_DO_WINDOWS = 4                    ## WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY
  PRAZO_MS = 3_000
  MAX_BYTES = 64 * 1024                   ## começo da página: o <head> com o título cabe aí
  MAX_PENDENTES = 200
  AGENTE = "Mozilla/5.0 (compatible; LinkPreview/1.0)"   ## genérico: nada do usuário nem do aplicativo vai na busca

type
  TituloVideo* = object
    url*, titulo*: string

  Busca = object
    ativa, criada: bool

var
  trava: Lock
  pilha: seq[InfoVideo]              ## o fim da pilha é o mais recente
  ocupadas: HashSet[string]          ## na pilha ou sendo buscadas
  semTitulo: HashSet[string]         ## já tentadas sem resultado, desde que a conversa abriu
  prontos: seq[TituloVideo]
  hwndDestino: HWND
  buscas: array[BUSCAS_SIMULTANEAS, Busca]
  threads: array[BUSCAS_SIMULTANEAS, Thread[int]]

initLock(trava)

proc baixarComeco(url: string): string =
  ## Primeiros bytes do endereço, dentro do prazo. "" em qualquer falha.
  let prazo = GetTickCount64().int64 + PRAZO_MS
  proc resta(): int32 = int32(max(0'i64, prazo - GetTickCount64().int64))
  let u = parseUri(url)
  if u.scheme.toLowerAscii() != "https" or u.hostname.len == 0: return
  let caminho = (if u.path.len > 0: u.path else: "/") & (if u.query.len > 0: "?" & u.query else: "")
  let sessao = WinHttpOpen(newWideCString(AGENTE), PROXY_DO_WINDOWS, nil, nil, 0)
  if sessao == nil: return
  defer: discard WinHttpCloseHandle(sessao)
  discard WinHttpSetTimeouts(sessao, 1500, 1500, 1500, PRAZO_MS)
  var comprimir: DWORD = 3                # gzip + deflate
  discard WinHttpSetOption(sessao, 118, addr comprimir, DWORD(sizeof(comprimir)))   # WINHTTP_OPTION_DECOMPRESSION
  let conexao = WinHttpConnect(sessao, newWideCString(u.hostname), INTERNET_DEFAULT_HTTPS_PORT, 0)
  if conexao == nil: return
  defer: discard WinHttpCloseHandle(conexao)
  let pedido = WinHttpOpenRequest(conexao, newWideCString("GET"), newWideCString(caminho), nil, nil, nil,
                                  WINHTTP_FLAG_SECURE)
  if pedido == nil: return
  defer: discard WinHttpCloseHandle(pedido)
  if WinHttpSendRequest(pedido, newWideCString("Accept-Language: pt-BR,pt;q=0.9,en;q=0.7,es;q=0.5"), -1, nil, 0, 0, 0) == 0: return
  if resta() == 0: return
  discard WinHttpSetTimeouts(pedido, 1500, 1500, 1500, max(1'i32, resta()))
  if WinHttpReceiveResponse(pedido, nil) == 0: return
  var codigo, tam: DWORD
  tam = DWORD(sizeof(codigo))
  if WinHttpQueryHeaders(pedido, WINHTTP_QUERY_STATUS_CODE or WINHTTP_QUERY_FLAG_NUMBER, nil, addr codigo,
                         addr tam, nil) == 0 or codigo != 200: return
  var bloco = newString(8192)
  while result.len < MAX_BYTES and resta() > 0:
    discard WinHttpSetTimeouts(pedido, 1500, 1500, 1500, max(1'i32, resta()))
    var lidos: DWORD
    if WinHttpReadData(pedido, addr bloco[0], DWORD(bloco.len), addr lidos) == 0 or lidos == 0: break
    result.add bloco[0 ..< lidos.int]
    if "</title>" in result and "og:title" in result and "</head>" in result: break

proc buscarTitulo(info: InfoVideo): string =
  ## Busca agora, nesta thread. "" se não houver título.
  let c = consultaTitulo(info)
  if c.fonte == ftNenhuma: return ""
  let corpo = baixarComeco(c.url)
  if corpo.len == 0: return ""
  if c.fonte == ftOEmbed: tituloDoOEmbed(corpo) else: tituloDoHtml(corpo, info.plataforma)

proc threadBusca(n: int) {.thread.} =
  ## Esvazia a pilha e termina: sem link para buscar não fica thread parada.
  {.cast(gcsafe).}:
    while true:
      var info: InfoVideo
      acquire(trava)
      if pilha.len == 0:
        buscas[n].ativa = false
        release(trava)
        return
      info = pilha.pop()
      release(trava)
      var titulo = ""
      try: titulo = buscarTitulo(info)
      except Exception: discard
      acquire(trava)
      ocupadas.excl info.urlPagina
      if titulo.len > 0: prontos.add TituloVideo(url: info.urlPagina, titulo: titulo)
      else: semTitulo.incl info.urlPagina
      let destino = hwndDestino
      release(trava)
      if titulo.len > 0 and destino != 0: discard PostMessageW(destino, WM_TITULO_VIDEO, 0, 0)

proc pedirTitulosVideo*(videos: openArray[InfoVideo], destino: HWND) =
  ## Da mais antiga para a mais recente: a última da lista é buscada primeiro. Não bloqueia.
  acquire(trava)
  try:
    hwndDestino = destino
    for v in videos:
      if v.urlPagina.len == 0 or v.urlPagina in ocupadas or v.urlPagina in semTitulo: continue
      ocupadas.incl v.urlPagina
      pilha.add v
    while pilha.len > MAX_PENDENTES:
      ocupadas.excl pilha[0].urlPagina
      pilha.delete(0)
    for n in 0 ..< BUSCAS_SIMULTANEAS:
      if pilha.len <= n or buscas[n].ativa: continue
      if buscas[n].criada: joinThread(threads[n])   # já terminou: só devolve o recurso
      buscas[n] = Busca(ativa: true, criada: true)
      try: createThread(threads[n], threadBusca, n)
      except CatchableError: buscas[n] = Busca()
  finally:
    release(trava)

proc esquecerPedidosTitulo*() =
  ## A conversa fechou: o que ainda não começou a ser buscado sai da fila.
  acquire(trava)
  for v in pilha: ocupadas.excl v.urlPagina
  pilha.setLen(0)
  semTitulo.clear()
  release(trava)

proc proximoTituloVideo*(res: var TituloVideo): bool =
  acquire(trava)
  if prontos.len > 0:
    res = prontos[0]
    prontos.delete(0)
    result = true
  release(trava)
