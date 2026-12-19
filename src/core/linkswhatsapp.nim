## LiteZapp — links do próprio WhatsApp: a única regra que os reconhece e monta a URL oficial.
##
## Usada pelas mensagens (linkregras: o rótulo e o Enter), pela tela do link (linkwhatsapp.nim), pelo registro
## do link de chamada (registroligacoes.nim) e pelo protocolo "whatsapp:" (main.nim). Sem Windows nem DLL.
##
## Formatos oficiais:
##   convite de grupo:  https://chat.whatsapp.com/CODIGO   (e o protocolo do app: whatsapp://chat/?code=CODIGO)
##   link de chamada:   https://call.whatsapp.com/voice/TOKEN  ou  .../video/TOKEN
##   canal:             https://whatsapp.com/channel/CODIGO
## O pedido de criação do link usa media="audio" e a meowcaller montava a URL com essa palavra
## (".../audio/TOKEN"), que o WhatsApp não abre ("Este link de ligação não funciona"). Essa forma ainda é aceita
## aqui, para os links já enviados, mas a URL devolvida é sempre a oficial.
import std/strutils

type
  TipoLinkWhatsApp* = enum
    lwNenhum    ## não é link do WhatsApp que o programa abre: vai para o navegador
    lwGrupo     ## convite de grupo
    lwChamada   ## link de chamada (voz ou vídeo)
    lwCanal     ## canal

  LinkWhatsApp* = object
    tipo*: TipoLinkWhatsApp
    codigo*: string   ## código do convite, token da chamada ou código do canal
    url*: string      ## a URL oficial, em https: para entrar, copiar, guardar ou mandar à DLL
    video*: bool      ## lwChamada: link de chamada de vídeo

const
  HOST_GRUPO = "chat.whatsapp.com"
  HOST_CHAMADA = "call.whatsapp.com"
  HOST_CANAL = "whatsapp.com"

proc codigoValido(c: string): bool =
  c.len >= 6 and c.len <= 64 and c.allCharsInSet(Letters + Digits + {'-', '_'})

proc urlDoLinkDeChamada*(token: string, video: bool): string =
  ## A URL oficial do link de chamada: ".../voice/TOKEN" ou ".../video/TOKEN".
  "https://" & HOST_CHAMADA & "/" & (if video: "video" else: "voice") & "/" & token

proc linkDeGrupo(codigo: string): LinkWhatsApp =
  if codigoValido(codigo): LinkWhatsApp(tipo: lwGrupo, codigo: codigo, url: "https://" & HOST_GRUPO & "/" & codigo)
  else: LinkWhatsApp()

proc lerProtocolo(u: string): LinkWhatsApp =
  ## "whatsapp://chat/?code=CODIGO", como o site do convite entrega ao aplicativo.
  let q = u.find('?')
  if q < 0: return
  let rota = u[9 ..< q].toLowerAscii().strip(chars = {'/'})
  if rota != "chat": return
  for par in u[q + 1 .. ^1].split('&'):
    let kv = par.split('=', 1)
    if kv.len == 2 and kv[0].toLowerAscii() == "code": return linkDeGrupo(kv[1])

proc lerLinkWhatsApp*(entrada: string): LinkWhatsApp =
  ## Reconhece os links do WhatsApp que o programa abre por conta própria. Qualquer outro: tipo lwNenhum.
  var u = entrada.strip()
  let baixo = u.toLowerAscii()
  if baixo.startsWith("whatsapp:"): return lerProtocolo(u)
  if baixo.startsWith("https://"): u = u[8 .. ^1]
  elif baixo.startsWith("http://"): u = u[7 .. ^1]
  for sep in ['?', '#']:
    let i = u.find(sep)
    if i >= 0: u = u[0 ..< i]
  let partes = u.strip(chars = {'/'}).split('/')
  if partes.len < 2: return
  var host = partes[0].toLowerAscii()
  if host.startsWith("www."): host = host[4 .. ^1]
  case host
  of HOST_GRUPO:
    result = linkDeGrupo(if partes[1].toLowerAscii() == "invite" and partes.len >= 3: partes[2] else: partes[1])
  of HOST_CHAMADA:
    let midia = partes[1].toLowerAscii()
    if partes.len >= 3 and midia in ["voice", "audio", "video"] and codigoValido(partes[2]):
      let video = midia == "video"
      result = LinkWhatsApp(tipo: lwChamada, codigo: partes[2], video: video, url: urlDoLinkDeChamada(partes[2], video))
  of HOST_CANAL:
    if partes.len >= 3 and partes[1].toLowerAscii() == "channel" and codigoValido(partes[2]):
      result = LinkWhatsApp(tipo: lwCanal, codigo: partes[2], url: "https://" & HOST_CANAL & "/channel/" & partes[2])
  else: discard

proc linkOficial*(url: string): string =
  ## A mesma URL na forma oficial, se for link do WhatsApp; senão, como veio.
  let wa = lerLinkWhatsApp(url)
  if wa.tipo == lwNenhum: url.strip() else: wa.url
