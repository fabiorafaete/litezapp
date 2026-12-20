## Phone numbers, WhatsApp addresses and hidden numbers: comparing, cleaning and choosing the best name.

import std/[strutils, sets, unicode]
import phone_numbers, contact_display, i18n, mention_model

# Normalização de texto e JIDs (reutilizável por API, banco e UI)
proc normalizarTextoBusca*(s: string): string =
  ## Minúsculas ASCII removendo acentos latinos comuns em UTF-8 para filtro rápido.
  result = newStringOfCap(s.len)
  var i = 0
  while i < s.len:
    let c = s[i]
    if c == '\xC3' and i + 1 < s.len:
      var r = '\0'
      case ord(s[i + 1])
      of 0x80 .. 0x85, 0xA0 .. 0xA5: r = 'a'
      of 0x87, 0xA7: r = 'c'
      of 0x88 .. 0x8B, 0xA8 .. 0xAB: r = 'e'
      of 0x8C .. 0x8F, 0xAC .. 0xAF: r = 'i'
      of 0x91, 0xB1: r = 'n'
      of 0x92 .. 0x96, 0xB2 .. 0xB6: r = 'o'
      of 0x99 .. 0x9C, 0xB9 .. 0xBC: r = 'u'
      of 0x9D, 0xBD, 0xBF: r = 'y'
      else: discard
      if r != '\0':
        result.add r
        i += 2
        continue
    result.add toLowerAscii(c)
    inc i

proc normalizarJidContato*(id: string): string =
  ## Remove sufixo de dispositivo (`:12`) antes de `@`, normaliza `@s.whatsapp.net` para `@c.us` e espaços ao redor.
  let t = id.strip()
  if t.len == 0: return ""
  let at = t.find('@')
  if at > 0:
    let d = t.find(':')
    let user = if d >= 0 and d < at: t[0 ..< d] else: t[0 ..< at]
    var dom = t[at .. ^1].toLowerAscii()
    if dom == "@s.whatsapp.net": dom = "@c.us"
    return user & dom
  let d = t.find(':')
  if d >= 0: t[0 ..< d] else: t

proc parteUsuarioJid*(id: string): string =
  let norm = normalizarJidContato(id)
  let at = norm.find('@')
  if at > 0: norm[0 ..< at] else: norm

proc extrairNumeroJid*(id: string): string =
  ## Extrai apenas os dígitos do usuário quando o JID representa telefone (ou numérico).
  let u = parteUsuarioJid(id)
  if u.len > 0 and u.allCharsInSet(Digits): u else: ""

proc formatarSeFone*(nome: string): string =
  ## Nome que é só um número (ex.: "5511999999999" ou "+5511...") vira o número formatado.
  let t = nome.strip()
  if t.len == 0: return t
  for c in t:
    if c notin Digits + {'+', ' ', '-', '(', ')', '.'}: return t
  var dig = ""
  for c in t:
    if c in Digits: dig.add c
  if dig.len >= 8: formatarFoneLimpo(dig) else: t

const
  MarcasOcultas = ["\u2219", "\u2022", "\u22C5", "\u00B7"]
    ## Pontos com que o WhatsApp esconde o número de quem ocultou o telefone ("+55∙∙∙∙∙∙∙∙92"). O leitor de
    ## tela lê cada um como "operador bolinha", "marcador"...

proc tamMarcaOculta(s: string, i: int): int =
  for m in MarcasOcultas:
    if s.continuesWith(m, i): return m.len
  0

proc ehNumeroOculto*(s: string): bool =
  ## "+55∙∙∙∙∙∙∙∙92": número que o WhatsApp mostra mascarado (não é nome nem telefone completo).
  let t = s.strip(chars = Whitespace + {'~'})
  var i, marcas = 0
  while i < t.len:
    let m = tamMarcaOculta(t, i)
    if m > 0:
      inc marcas
      i += m
    elif t[i] in Digits + {'+', ' ', '-', '(', ')', '.'}: inc i
    else: return false
  marcas >= 2

proc numeroOcultoLegivel*(s: string): string =
  ## "+55∙∙∙∙∙∙∙∙92" -> "+55 número oculto, final 92" (o que o WhatsApp mostra, sem símbolos para o leitor).
  let t = s.strip(chars = Whitespace + {'~'})
  var ini, fim = ""
  var i = 0
  var depois = false
  while i < t.len:
    let m = tamMarcaOculta(t, i)
    if m > 0:
      depois = true
      fim = ""
      i += m
    else:
      if t[i] in Digits: (if depois: fim.add t[i] else: ini.add t[i])
      inc i
  result = (if ini.len > 0: "+" & ini & t(" número oculto", " hidden number", " número oculto")
            else: t("Número oculto", "Hidden number", "Número oculto"))
  if fim.len > 0: result.add t(", final ", ", ending ", ", final ") & fim

proc semNumeroOculto*(texto: string): string =
  ## Troca no texto cada número mascarado ("+55∙∙∙∙∙∙∙∙92") pela forma legível. Só casa "+dígitos" seguido de
  ## duas ou mais marcas: marcadores e pontos de uma mensagem comum ficam como estão.
  var i = 0
  while i < texto.len:
    if texto[i] == '+' and i + 1 < texto.len and texto[i + 1] in Digits:
      var j = i + 1
      while j < texto.len and texto[j] in Digits: inc j
      var k = j
      var marcas = 0
      while k < texto.len:
        let m = tamMarcaOculta(texto, k)
        if m > 0:
          inc marcas
          k += m
        elif texto[k] == ' ' and marcas > 0 and k + 1 < texto.len and tamMarcaOculta(texto, k + 1) > 0: inc k
        else: break
      if marcas >= 2:
        while k < texto.len and texto[k] in Digits: inc k
        result.add numeroOcultoLegivel(texto[i ..< k])
        i = k
        continue
    result.add texto[i]
    inc i

proc pareceTelefone*(s: string): bool =
  ## True quando `s` contém apenas dígitos e pontuação telefônica (ex.: "+55 11 99999-0000"), ou é um número
  ## mascarado pelo WhatsApp: nos dois casos não é um nome.
  let t = s.strip()
  if t.len == 0: return false
  if ehNumeroOculto(t): return true
  for c in t:
    if c notin Digits + {'+', ' ', '-', '(', ')', '.'}: return false
  true

proc ehNomePerfil*(s: string): bool =
  ## Nome de perfil (PushName) de verdade: qualquer texto que a pessoa escolheu, mesmo só pontuação ("." ou
  ## "..."), como o WhatsApp mostra ("~."). Só não vale telefone (8 ou mais dígitos), número mascarado, ou um
  ## nome já montado com o número na frente ("+55 11 99999-0000 ~Ana").
  let t = s.strip(chars = Whitespace + {'~'})
  if t.len == 0 or ehNumeroOculto(t): return false
  if t.len > 1 and t[0] == '+' and t[1] in Digits: return false
  var digitos = 0
  for c in t:
    if c in Digits: inc digitos
  not (digitos >= 8 and pareceTelefone(t))

proc primeiroPerfil*(itens: openArray[string]): string =
  ## O primeiro nome de perfil válido da lista (ver ehNomePerfil), sem espaços nas pontas.
  for it in itens:
    if ehNomePerfil(it): return it.strip()
  ""

proc perfilDoNome*(nome: string): string =
  ## O nome de perfil contido num nome guardado: "Ana", "~Ana" e "+55 11 99999-0000 ~Ana" dão "Ana"; número,
  ## número mascarado ou vazio dão "". Os mapas de nomes guardam essas formas misturadas.
  let id = lerNome(nome)
  let p = if id.perfil.len > 0: id.perfil else: id.salvo
  if ehNomePerfil(p): p else: ""

proc escolherMelhorNome*(nomeSalvo, nomePerfil, numero: string, fallback: string = ""): string =
  ## Prioridade estrita: 1) contato salvo na agenda; 2) nome do perfil; 3) número formatado.
  let s = nomeSalvo.strip()
  if s.len > 0 and not pareceTelefone(s): return s
  let p = nomePerfil.strip()
  if ehNomePerfil(p): return p
  let dig = extrairNumeroJid(numero)
  if dig.len > 0: return formatarFoneLimpo(dig)
  let f = fallback.strip()
  if f.len > 0: return f
  t("Participante", "Participant", "Participante")

proc chaveBrAlternativa*(dig: string): string =
  ## Para números do Brasil (`55` + DDD), retorna a variante com/sem o 9º dígito para casar agenda x WhatsApp.
  if dig.len == 13 and dig.startsWith("55") and dig[4] == '9':
    return dig[0 .. 3] & dig[5 .. ^1]
  if dig.len == 12 and dig.startsWith("55"):
    return dig[0 .. 3] & "9" & dig[4 .. ^1]
  ""

proc jidEhMeu*(jid: string, meusIds: HashSet[string]): bool =
  let norm = normalizarJidContato(jid)
  if norm.len == 0 or norm.endsWith("@g.us"): return false
  if norm in meusIds: return true
  if not norm.endsWith("@lid"):
    let u = parteUsuarioJid(norm)
    if u.len > 0 and u in meusIds: return true
  false

proc participanteEhEu*(p: ParticipanteGrupo, meusIds: HashSet[string]): bool =
  if jidEhMeu(p.jid, meusIds): return true
  if p.numero.len > 0 and (p.numero in meusIds or (p.numero & "@c.us") in meusIds): return true
  false
