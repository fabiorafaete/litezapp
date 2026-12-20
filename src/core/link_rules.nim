## Regras de links (URLs) do LiteZapp: detectar, validar, normalizar e abrir no navegador padrão do Windows.
##
## Módulo SEM interface e SEM dependência do chat (não conhece MsgUi, conversa, grupo ou comunidade): recebe
## texto puro e devolve resultado. Por isso serve igual para mensagens de qualquer conversa e, no futuro, para o
## Status (basta chamar extrairLinks no texto do status e abrirUrl / message_popup.abrirLinkComAviso no link).
##
## O que mora aqui:
##   1. Detecção   - extrairLinks / temLink / contarLinks (http, https, www.site e site.com/caminho).
##   2. Validação  - normalizarUrl: só http e https; recusa esquemas perigosos (file:, ms-msdt:, search-ms:,
##                   javascript:, etc.), caracteres de controle, aspas, espaços e endereços malformados.
##   3. Destino    - destinoPadrao: pergunta ao Windows qual aplicativo é o padrão PARA O ESQUEMA do link
##                   (http e https podem ter padrões diferentes) e devolve o nome para avisar o usuário.
##   4. Abertura   - abrirUrl: entrega o link ao shell do Windows (ShellExecute "open"), que aplica exatamente
##                   a escolha do usuário em "Aplicativos padrão". Nenhum navegador é fixado no código.
##   5. Preferência- deveConfirmarAbertura / definirConfirmarAbertura: o "não perguntar mais", gravado em disco.
##
## Chamadas ao Windows (ShellExecuteW, AssocQueryStringW e conversão UTF-8/UTF-16) são carregadas em tempo de
## execução com dynlib: o módulo não depende de quais partes do winim estão importadas.

import std/[strutils, sets, os, dynlib, osproc, algorithm]
import i18n, whatsapp_links
import winim/lean   # usado apenas pelo tipo HWND
export whatsapp_links   # quem trata links de mensagem também reconhece os do WhatsApp

const
  ESQUEMA_PADRAO* = "https"                  ## esquema assumido quando o texto traz "www.site.com" ou "site.com"
  ESQUEMAS_PERMITIDOS* = ["http", "https"]   ## qualquer outro esquema é recusado (segurança)
  TAMANHO_MAX_URL* = 2048
  MAX_LINKS_POR_TEXTO* = 20

  ## Domínios sem esquema ("site.com"): só valem se o final for conhecido, para não confundir "fim.Obrigado",
  ## "versao.2" ou "arquivo.pdf" com site. Os do segundo grupo, mais curtos e parecidos com palavras
  ## (youtu.be, bit.ly, goo.gl...), só valem quando seguidos de "/caminho".
  TLDS_SEM_CAMINHO = ["com", "org", "net", "edu", "gov", "mil", "int", "info", "biz", "io", "app", "dev",
                      "ai", "tv", "me", "xyz", "br"]
  TLDS_COM_CAMINHO = ["ly", "be", "gl", "co", "to", "us", "uk", "pt", "ar", "es", "fr", "de", "it", "jp",
                      "ru", "cn", "cc", "sh", "is", "im", "fm", "ws", "gg", "gd", "link", "page", "site",
                      "online", "store", "shop", "tech", "club", "live", "news"]

  LETRAS_NUM = {'a'..'z', 'A'..'Z', '0'..'9'}
  HEX = {'0'..'9', 'a'..'f', 'A'..'F'}
  CHARS_ESQUEMA = {'a'..'z', 'A'..'Z', '0'..'9', '+', '-', '.'}
  PARADA_URL = {'\0'..' ', '\x7f', '<', '>', '"', '\\', '`'}            ## nunca fazem parte de um link
  PREFIXOS_TOKEN = {'(', '[', '{', '*', '_', '~', '\'', '|', '!', ',', ';', ':'}   ## colados antes do link
  ## chaves da pergunta do navegador padrão (AssocQueryStringW)
  ASSOCF_NOTRUNCATE = 0x20'u32
  ASSOCF_IS_PROTOCOL = 0x1000'u32
  ASSOCSTR_EXECUTABLE = 2'i32
  ASSOCSTR_FRIENDLYAPPNAME = 4'i32
  PAGINA_UTF8 = 65001'u32
  SW_MOSTRAR_NORMAL = 1'i32

type
  LinkEncontrado* = object
    url*: string        ## endereço pronto para abrir (com esquema, validado)
    original*: string   ## exatamente como estava no texto (já sem pontuação colada no fim)
    inicio*, fim*: int  ## posição no texto, em bytes (fim exclusivo)

  DestinoLink* = object
    esquema*: string      ## "http" ou "https"
    nome*: string         ## nome do aplicativo padrão no Windows (ex.: "navegador padrão"); "" se o Windows não disse
    executavel*: string   ## caminho do programa padrão; "" se desconhecido

  ResultadoAbertura* = object
    ok*: bool
    codigo*: int          ## retorno do ShellExecute (<= 32 = erro); -1 = link recusado antes de abrir
    mensagem*: string     ## texto pronto para falar/mostrar quando ok = false

  Faixa = tuple[ini, fim: int]

# ---------------------------------------------------------------------------------------------
# Texto: caracteres que encerram um link
# ---------------------------------------------------------------------------------------------

proc tamSeparadorUtf8(s: string, i: int): int =
  ## Se em s[i] começa um caractere UTF-8 que nunca faz parte de link (espaço invisível, aspas e travessões
  ## tipográficos, reticências, setas, símbolos, emoji, pontuação chinesa/japonesa), devolve quantos bytes ele
  ## ocupa; senão 0. Sem isto, "veja https://site.com/a…" ou "https://site.com😀" levariam o lixo junto.
  let c = ord(s[i])
  if c < 0x80: return 0
  let d = if i + 1 < s.len: ord(s[i + 1]) else: 0
  case c
  of 0xC2:
    if d in {0xA0, 0xAB, 0xBB}: return 2          # espaço sem quebra, « »
  of 0xE2:
    if d in {0x80, 0x81} or (d >= 0x86 and d <= 0x9E): return 3   # U+2000-206F, setas e símbolos
  of 0xE3:
    if d == 0x80: return 3                         # pontuação CJK (。、 espaço ideográfico)
  of 0xEF:
    if d == 0xBC or d == 0xB8: return 3            # formas largas (，！？：) e seletores de variação
  of 0xF0:
    if d == 0x9F: return 4                         # emoji
  else: discard
  0

proc precedidoPorSeparadorUtf8(s: string, i: int): bool =
  for n in 2 .. 4:
    if i - n >= 0 and tamSeparadorUtf8(s, i - n) == n: return true
  false

proc comecaCom(s: string, i: int, pref: string): bool =
  ## Compara sem diferenciar maiúsculas; `pref` deve estar em minúsculas.
  if i < 0 or i + pref.len > s.len: return false
  for k in 0 ..< pref.len:
    if toLowerAscii(s[i + k]) != pref[k]: return false
  true

proc limiteAntes(s: string, i: int, ehEsquema: bool): bool =
  ## O caractere anterior permite que um link comece em i? ("meuwww.x.com" e "xhttp://" não são links.)
  if i == 0: return true
  let p = s[i - 1]
  if ord(p) >= 0x80: return precedidoPorSeparadorUtf8(s, i)
  if p in LETRAS_NUM: return false
  if ehEsquema:
    result = p notin {'+', '-', '.'}
  else:
    result = p notin {'.', '-', '_', '/', '@', ':', '%', '=', '&', '?', '#', '+', '~'}

proc fimDaUrl(s: string, ini: int): int =
  ## Índice (exclusivo) onde termina o trecho contínuo que começa em ini.
  var i = ini
  while i < s.len:
    let c = s[i]
    if c in PARADA_URL: break
    if ord(c) >= 0x80 and tamSeparadorUtf8(s, i) > 0: break
    # "http://a.com,http://b.com" sem espaço: o segundo link começa onde o primeiro termina
    if i > ini and c in {'h', 'H'} and s[i - 1] in {',', ';', '|'} and
       (comecaCom(s, i, "https://") or comecaCom(s, i, "http://")): break
    inc i
  i

proc aparar(s: string): string =
  ## Tira a pontuação que costuma vir colada depois do link ("veja site.com." / "(site.com)" / "*site.com*"),
  ## mantendo parênteses que fazem parte do endereço (ex.: .../wiki/Nim_(linguagem)).
  result = s
  while result.len > 0:
    let u = result[^1]
    if u in {'.', ',', ';', ':', '!', '?', '\'', '*', '_', '~', '|'}:
      result.setLen(result.len - 1)
    elif u == ')' and result.count('(') < result.count(')'):
      result.setLen(result.len - 1)
    elif u == ']' and result.count('[') < result.count(']'):
      result.setLen(result.len - 1)
    elif u == '}' and result.count('{') < result.count('}'):
      result.setLen(result.len - 1)
    else:
      break

# ---------------------------------------------------------------------------------------------
# Validação e normalização
# ---------------------------------------------------------------------------------------------

proc portaValida(p: string): bool =
  if p.len == 0 or p.len > 5 or not p.allCharsInSet({'0'..'9'}): return false
  parseInt(p) <= 65535

proc rotuloValido(r: string): bool =
  ## Um pedaço do domínio (entre pontos): letras, números e hífen, sem hífen nas pontas.
  if r.len == 0 or r.len > 63: return false
  if r[0] == '-' or r[^1] == '-': return false
  r.allCharsInSet(LETRAS_NUM + {'-'})

proc autoridadeDe(resto: string): string =
  ## Parte "usuario@host:porta" (o que vem antes da primeira "/", "?" ou "#").
  var fimA = resto.len
  for k in 0 ..< resto.len:
    if resto[k] in {'/', '?', '#'}:
      fimA = k
      break
  resto[0 ..< fimA]

proc autoridadeValida(resto: string): bool =
  var aut = autoridadeDe(resto)
  let arroba = aut.rfind('@')
  if arroba >= 0: aut = aut[arroba + 1 .. ^1]    # descarta usuário:senha
  if aut.len == 0: return false
  if aut[0] == '[':                               # IPv6: [::1]:8080
    let f = aut.find(']')
    if f < 2: return false
    for c in aut[1 ..< f]:
      if c notin HEX + {':', '.'}: return false
    if aut.len > f + 1:
      if aut[f + 1] != ':': return false
      return portaValida(aut[f + 2 .. ^1])
    return true
  var host = aut
  let dp = host.rfind(':')
  if dp >= 0:
    if not portaValida(host[dp + 1 .. ^1]): return false
    host = host[0 ..< dp]
  if host.len == 0 or host.len > 253: return false
  if host[0] == '.' or host[^1] == '.' or host.contains(".."): return false
  for c in host:
    # letras, números, hífen, ponto, sublinhado e bytes >= 0x80 (domínios com acento)
    if c in LETRAS_NUM or c in {'-', '.', '_'} or ord(c) >= 0x80: continue
    return false
  true

proc dominioBare(s: string): bool =
  ## "www.site.com", "site.com.br/pagina", "youtu.be/abc": domínio sem esquema que se pode abrir.
  if s.len < 4 or s.len > TAMANHO_MAX_URL: return false
  var fimHost = s.len
  for k in 0 ..< s.len:
    if s[k] in {'/', '?', '#'}:
      fimHost = k
      break
  var host = s[0 ..< fimHost]
  let resto = s[fimHost .. ^1]
  let p = host.rfind(':')
  if p >= 0:
    if not portaValida(host[p + 1 .. ^1]): return false
    host = host[0 ..< p]
  if host.len < 3 or host.len > 253: return false
  let rotulos = host.split('.')
  if rotulos.len < 2: return false
  for r in rotulos:
    if not rotuloValido(r): return false
  let tld = rotulos[^1].toLowerAscii()
  if rotulos[0].toLowerAscii() == "www":
    return tld.len >= 2 and tld.allCharsInSet(LETRAS_NUM + {'-'})
  if tld in TLDS_SEM_CAMINHO: return true
  if tld in TLDS_COM_CAMINHO: return resto.len > 1 and resto[0] == '/'
  false

proc normalizarUrl*(entrada: string, url: var string): bool =
  ## Valida `entrada` e devolve em `url` o endereço final a abrir. Aceita "http://...", "https://..." (esquema
  ## em qualquer caixa), "www.site.com" e "site.com/caminho" (viram https://). Recusa o resto, inclusive
  ## qualquer outro esquema: esta é a trava de segurança de TODA abertura de link (abrirUrl também a usa).
  url = ""
  let s = entrada.strip()
  if s.len == 0 or s.len > TAMANHO_MAX_URL: return false
  for c in s:
    if c in PARADA_URL: return false
  var temEsquema = false
  let p = s.find("://")
  if p > 0 and s[0] in {'a'..'z', 'A'..'Z'}:
    temEsquema = true
    for k in 0 ..< p:
      if s[k] notin CHARS_ESQUEMA:
        temEsquema = false   # "site.com/r?u=http://x": o "://" está no meio do caminho, não é esquema
        break
  if temEsquema:
    let esquema = s[0 ..< p].toLowerAscii()
    if esquema notin ESQUEMAS_PERMITIDOS: return false
    let resto = s[p + 3 .. ^1]
    if not autoridadeValida(resto): return false
    url = esquema & "://" & resto
  else:
    if not dominioBare(s): return false
    url = ESQUEMA_PADRAO & "://" & s
  true

proc esquemaDaUrl*(url: string): string =
  ## "https" para "https://site.com"; "" se não tiver esquema.
  let p = url.find("://")
  if p > 0: url[0 ..< p].toLowerAscii() else: ""


# ---------------------------------------------------------------------------------------------
# Detecção em texto
# ---------------------------------------------------------------------------------------------

proc dentroDeFaixa(faixas: seq[Faixa], pos: int): bool =
  for f in faixas:
    if pos >= f.ini and pos < f.fim: return true
  false

proc tentarAceitar(texto: string, ini, fim: int, achados: var seq[LinkEncontrado],
                   faixas: var seq[Faixa], vistos: var HashSet[string]): bool =
  let bruto = aparar(texto[ini ..< fim])
  if bruto.len == 0: return false
  var url: string
  if not normalizarUrl(bruto, url): return false
  faixas.add((ini: ini, fim: ini + bruto.len))
  if url notin vistos:      # o mesmo endereço citado duas vezes aparece uma só
    vistos.incl url
    achados.add LinkEncontrado(url: url, original: bruto, inicio: ini, fim: ini + bruto.len)
  true

proc extrairLinks*(texto: string): seq[LinkEncontrado] =
  ## Todos os links abríveis do texto, na ordem em que aparecem, sem repetir endereço.
  if texto.len < 4: return
  if '.' notin texto and "://" notin texto: return    # atalho: a maioria das mensagens não tem link
  var achados: seq[LinkEncontrado]
  var faixas: seq[Faixa]
  var vistos = initHashSet[string]()

  # 1) com esquema: http:// e https://
  var i = 0
  while i < texto.len:
    if texto[i] in {'h', 'H'} and limiteAntes(texto, i, true) and
       (comecaCom(texto, i, "https://") or comecaCom(texto, i, "http://")):
      let fim = fimDaUrl(texto, i)
      discard tentarAceitar(texto, i, fim, achados, faixas, vistos)
      i = max(fim, i + 1)
    else:
      inc i

  # 2) começando em "www."
  i = 0
  while i < texto.len:
    if texto[i] in {'w', 'W'} and comecaCom(texto, i, "www.") and
       not dentroDeFaixa(faixas, i) and limiteAntes(texto, i, false):
      let fim = fimDaUrl(texto, i)
      discard tentarAceitar(texto, i, fim, achados, faixas, vistos)
      i = max(fim, i + 1)
    else:
      inc i

  # 3) domínio solto ("site.com.br/pagina", "youtu.be/abc"): palavra por palavra
  i = 0
  while i < texto.len:
    let sep = if texto[i] in PARADA_URL: 1 else: tamSeparadorUtf8(texto, i)
    if sep > 0:
      i += sep
      continue
    var ini = i
    let fim = fimDaUrl(texto, i)
    i = max(fim, i + 1)
    while ini < fim and texto[ini] in PREFIXOS_TOKEN: inc ini
    if ini >= fim or dentroDeFaixa(faixas, ini): continue
    discard tentarAceitar(texto, ini, fim, achados, faixas, vistos)

  achados.sort(proc (a, b: LinkEncontrado): int = cmp(a.inicio, b.inicio))
  if achados.len > MAX_LINKS_POR_TEXTO: achados.setLen(MAX_LINKS_POR_TEXTO)
  result = achados

proc contarLinks*(texto: string): int =
  extrairLinks(texto).len

proc temLink*(texto: string): bool =
  contarLinks(texto) > 0

proc rotuloLinks*(n: int): string =
  ## Sufixo da linha da mensagem para o leitor de tela avisar que Enter abre o link.
  if n <= 0: ""
  elif n == 1: t("[Abrir link]", "[Open link]", "[Abrir enlace]")
  else: t("[Abrir link: ", "[Open link: ", "[Abrir enlace: ") & $n & t(" links]", " links]", " enlaces]")

# ---------------------------------------------------------------------------------------------
# Links do próprio WhatsApp (regra em whatsapp_links.nim): o rótulo da mensagem, como o cartão do WhatsApp
# ---------------------------------------------------------------------------------------------

proc rotuloLinkWhatsApp*(tipo: TipoLinkWhatsApp): string =
  ## Como o cartão do WhatsApp: o que Enter faz na mensagem com o link.
  case tipo
  of lwGrupo: t("[Convite para grupo do WhatsApp: Enter para ver]", "[WhatsApp group invite: press Enter to view]", "[Invitación a grupo de WhatsApp: Enter para ver]")
  of lwChamada: t("[Link de chamada do WhatsApp: Enter para entrar]", "[WhatsApp call link: press Enter to join]", "[Enlace de llamada de WhatsApp: Enter para entrar]")
  of lwCanal: t("[Canal do WhatsApp: Enter para ver]", "[WhatsApp channel: press Enter to view]", "[Canal de WhatsApp: Enter para ver]")
  of lwNenhum: ""

proc rotuloLinksDoTexto*(texto: string, n: int): string =
  ## Sufixo da mensagem: com um só link e ele do WhatsApp, diz o que é; senão, rotuloLinks.
  if n == 1:
    let links = extrairLinks(texto)
    if links.len == 1:
      let wa = lerLinkWhatsApp(links[0].url)
      if wa.tipo != lwNenhum: return rotuloLinkWhatsApp(wa.tipo)
  rotuloLinks(n)

# ---------------------------------------------------------------------------------------------
# Windows: texto UTF-16 e APIs carregadas em tempo de execução
# ---------------------------------------------------------------------------------------------

type
  FnMultiByteToWideChar = proc (cp, flags: uint32, src: pointer, nSrc: int32, dst: pointer,
                                nDst: int32): int32 {.stdcall.}
  FnWideCharToMultiByte = proc (cp, flags: uint32, src: pointer, nSrc: int32, dst: pointer, nDst: int32,
                                padrao, usouPadrao: pointer): int32 {.stdcall.}
  FnShellExecuteW = proc (janela: HWND, operacao, arquivo, parametros, pasta: pointer,
                          mostrar: int32): int {.stdcall.}
  FnAssocQueryStringW = proc (flags: uint32, tipo: int32, assoc, extra, saida: pointer,
                              tam: ptr uint32): int32 {.stdcall.}

var
  apisCarregadas = false
  fnParaWide: FnMultiByteToWideChar
  fnDeWide: FnWideCharToMultiByte
  fnShellExecute: FnShellExecuteW
  fnAssocQuery: FnAssocQueryStringW

proc carregarApis() =
  if apisCarregadas: return
  apisCarregadas = true
  let k32 = loadLib("kernel32.dll")
  if k32 != nil:
    fnParaWide = cast[FnMultiByteToWideChar](symAddr(k32, "MultiByteToWideChar"))
    fnDeWide = cast[FnWideCharToMultiByte](symAddr(k32, "WideCharToMultiByte"))
  let sh = loadLib("shell32.dll")
  if sh != nil:
    fnShellExecute = cast[FnShellExecuteW](symAddr(sh, "ShellExecuteW"))
  let sw = loadLib("shlwapi.dll")
  if sw != nil:
    fnAssocQuery = cast[FnAssocQueryStringW](symAddr(sw, "AssocQueryStringW"))

proc paraUtf16(s: string): seq[uint16] =
  ## UTF-8 -> UTF-16 terminado em zero. UTF-16 nunca precisa de mais unidades do que o UTF-8 tem bytes.
  result = newSeq[uint16](s.len + 1)
  carregarApis()
  if s.len == 0 or fnParaWide == nil: return
  let n = fnParaWide(PAGINA_UTF8, 0'u32, cast[pointer](s[0].unsafeAddr), s.len.int32,
                     cast[pointer](result[0].addr), s.len.int32)
  let usados = max(n.int, 0)
  result.setLen(usados + 1)
  result[usados] = 0

proc deUtf16(w: ptr uint16, n: int): string =
  carregarApis()
  if n <= 0 or fnDeWide == nil: return ""
  let tam = fnDeWide(PAGINA_UTF8, 0'u32, cast[pointer](w), n.int32, nil, 0, nil, nil)
  if tam <= 0: return ""
  result = newString(tam)
  discard fnDeWide(PAGINA_UTF8, 0'u32, cast[pointer](w), n.int32, cast[pointer](result[0].addr), tam, nil, nil)

# ---------------------------------------------------------------------------------------------
# Windows: qual é o aplicativo padrão e como abrir
# ---------------------------------------------------------------------------------------------

proc consultarAssoc(esquema: string, tipo: int32): string =
  ## Pergunta ao Windows (Configurações > Aplicativos padrão) quem trata este PROTOCOLO. "" se não souber.
  carregarApis()
  if fnAssocQuery == nil or esquema.len == 0: return ""
  var assoc = paraUtf16(esquema)
  var extra = paraUtf16("open")
  var buf: array[520, uint16]
  var tam: uint32 = 512
  let hr = fnAssocQuery(ASSOCF_IS_PROTOCOL or ASSOCF_NOTRUNCATE, tipo, cast[pointer](assoc[0].addr),
                        cast[pointer](extra[0].addr), cast[pointer](buf[0].addr), tam.addr)
  if hr != 0: return ""     # S_OK = 0
  var n = 0
  while n < 512 and buf[n] != 0: inc n
  deUtf16(buf[0].addr, n)

proc destinoPadrao*(url: string): DestinoLink =
  ## O aplicativo que o Windows usa para o esquema deste link. http e https são consultados separadamente,
  ## então se o usuário definiu navegadores diferentes para cada um, cada link mostra o seu.
  result.esquema = esquemaDaUrl(url)
  if result.esquema.len == 0: result.esquema = ESQUEMA_PADRAO
  result.nome = consultarAssoc(result.esquema, ASSOCSTR_FRIENDLYAPPNAME)
  result.executavel = consultarAssoc(result.esquema, ASSOCSTR_EXECUTABLE)
  if result.nome.len == 0 and result.executavel.len > 0:
    result.nome = splitFile(result.executavel).name.capitalizeAscii()

proc mensagemDeErro(codigo: int): string =
  case codigo
  of 0, 8: t("Sem memória para abrir o link.", "Not enough memory to open the link.", "No hay memoria suficiente para abrir el enlace.")
  of 5: t("O Windows negou o acesso ao abrir o link.", "Windows denied access when opening the link.", "Windows denegó el acceso al abrir el enlace.")
  of 27, 31: t("Não há navegador padrão definido no Windows para abrir este tipo de link.", "No default browser is set in Windows to open this type of link.", "No hay un navegador predeterminado en Windows para abrir este tipo de enlace.")
  of 28, 29, 30: t("O navegador padrão não respondeu.", "The default browser did not respond.", "El navegador predeterminado no respondió.")
  else: t("Não consegui abrir o link no navegador padrão. Código ", "Could not open the link in the default browser. Code ", "No pude abrir el enlace en el navegador predeterminado. Código ") & $codigo & "."

proc abrirUrl*(pai: HWND, entrada: string): ResultadoAbertura =
  ## Abre o link no aplicativo padrão do Windows para o esquema dele. Revalida SEMPRE (quem chama pode ter
  ## esquecido): só http/https chegam ao shell. Não escolhe navegador: quem decide é o Windows.
  var url: string
  if not normalizarUrl(entrada, url):
    return ResultadoAbertura(ok: false, codigo: -1, mensagem: t("Este link não pode ser aberto: endereço inválido ou de tipo não permitido.", "This link cannot be opened: invalid address or type not allowed.", "Este enlace no se puede abrir: dirección no válida o tipo no permitido."))
  carregarApis()
  var codigo = -1
  if fnShellExecute != nil:
    var operacao = paraUtf16("open")
    var arquivo = paraUtf16(url)
    codigo = fnShellExecute(pai, cast[pointer](operacao[0].addr), cast[pointer](arquivo[0].addr),
                            nil, nil, SW_MOSTRAR_NORMAL)
    if codigo > 32: return ResultadoAbertura(ok: true, codigo: codigo)
  # Segunda tentativa pelo mesmo caminho que o Windows usa internamente (sem passar por cmd: sem injeção).
  try:
    let p = startProcess("rundll32.exe", args = ["url.dll,FileProtocolHandler", url],
                         options = {poUsePath, poDaemon})
    p.close()
    return ResultadoAbertura(ok: true, codigo: codigo)
  except Exception:
    discard
  ResultadoAbertura(ok: false, codigo: codigo, mensagem: mensagemDeErro(codigo))

proc openDocumentFile*(owner: HWND, path: string): ResultadoAbertura =
  ## Opens a document in the program that Windows uses for it. For what runs when opened, the person was asked before.
  carregarApis()
  if fnShellExecute != nil and fileExists(path):
    var file = paraUtf16(path)
    # Without a verb, the default one of that type. Windows itself asks which program to use when there is none.
    result.codigo = fnShellExecute(owner, nil, cast[pointer](file[0].addr), nil, nil, SW_MOSTRAR_NORMAL)
    if result.codigo > 32: return ResultadoAbertura(ok: true, codigo: result.codigo)
  result.mensagem =
    if result.codigo in [27, 31]: t("Nenhum programa deste computador abre este tipo de arquivo. Use Salvar como.",
                                    "No program on this computer opens this type of file. Use Save as.",
                                    "Ningún programa de este equipo abre este tipo de archivo. Usa Guardar como.")
    else: t("Não foi possível abrir o documento.", "Couldn't open the document.", "No se pudo abrir el documento.")

proc abrirArquivoMidia*(pai: HWND, caminho: string): ResultadoAbertura =
  ## Abre um arquivo de mídia local no aplicativo padrão do Windows. Aceita somente arquivos de mídia existentes.
  if not fileExists(caminho):
    return ResultadoAbertura(ok: false, codigo: -1, mensagem: t("O arquivo temporário do Status não foi encontrado.", "The temporary Status file was not found.", "No se encontró el archivo temporal del estado."))
  let ext = splitFile(caminho).ext.toLowerAscii()
  if ext notin [".jpg", ".jpeg", ".png", ".webp", ".gif", ".mp4", ".3gp", ".3gpp", ".mov", ".m4v", ".mp3", ".m4a", ".ogg", ".opus"]:
    return ResultadoAbertura(ok: false, codigo: -1, mensagem: t("O tipo deste arquivo não é permitido para abertura como mídia de Status.", "This file type is not allowed to be opened as Status media.", "Este tipo de archivo no está permitido para abrirse como contenido de un estado."))
  carregarApis()
  var codigo = -1
  if fnShellExecute != nil:
    var operacao = paraUtf16("open")
    var arquivo = paraUtf16(caminho)
    codigo = fnShellExecute(pai, cast[pointer](operacao[0].addr), cast[pointer](arquivo[0].addr),
                            nil, nil, SW_MOSTRAR_NORMAL)
    if codigo > 32: return ResultadoAbertura(ok: true, codigo: codigo)
  try:
    let p = startProcess("rundll32.exe", args = ["url.dll,FileProtocolHandler", caminho],
                         options = {poUsePath, poDaemon})
    p.close()
    return ResultadoAbertura(ok: true, codigo: codigo)
  except Exception:
    discard
  ResultadoAbertura(ok: false, codigo: codigo, mensagem: t("Não consegui abrir a mídia no aplicativo padrão do Windows.", "Could not open the media in the default Windows app.", "No pude abrir el archivo multimedia en la aplicación predeterminada de Windows."))

# ---------------------------------------------------------------------------------------------
# Preferência "não perguntar mais" (gravada em disco)
# ---------------------------------------------------------------------------------------------

var
  pastaDadosLinks*: string = ""   ## se o app já tem pasta de dados, atribua aqui na inicialização; senão %APPDATA%\LiteZapp
  confirmarCache = true
  confirmarCarregado = false

proc arquivoPreferencias(): string =
  let base = if pastaDadosLinks.len > 0: pastaDadosLinks else: getConfigDir() / "LiteZapp"
  base / "links.cfg"

proc carregarPreferencias() =
  if confirmarCarregado: return
  confirmarCarregado = true
  confirmarCache = true
  try:
    let arq = arquivoPreferencias()
    if not fileExists(arq): return
    for linha in readFile(arq).splitLines():
      let l = linha.strip()
      if l.len == 0 or l.startsWith("#"): continue
      let par = l.split('=', 1)
      if par.len == 2 and par[0].strip().toLowerAscii() == "confirmar_abertura":
        confirmarCache = par[1].strip().toLowerAscii() notin ["0", "nao", "false", "nunca"]  # i18n-ok: valor gravado no links.cfg
  except Exception:
    confirmarCache = true   # arquivo ilegível: volta ao padrão seguro (perguntar)

proc deveConfirmarAbertura*(): bool =
  ## true = mostrar o aviso antes de abrir o link (padrão). false = o usuário escolheu "não perguntar mais".
  carregarPreferencias()
  confirmarCache

proc definirConfirmarAbertura*(valor: bool): bool =
  ## Muda a preferência (vale na hora) e grava em disco. Devolve false se não conseguiu gravar: nesse caso a
  ## escolha vale só até fechar o programa.
  carregarPreferencias()
  confirmarCache = valor
  try:
    let arq = arquivoPreferencias()
    createDir(parentDir(arq))
    let tmp = arq & ".tmp"
    writeFile(tmp, "# LiteZapp - preferencias de links\nconfirmar_abertura=" & (if valor: "1" else: "0") & "\n")
    moveFile(tmp, arq)   # troca atômica: nunca fica meio gravado
    result = true
  except Exception:
    result = false
