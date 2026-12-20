## Regras puras e normalização de contatos (validação de número, nome/sobrenome e JIDs).
import std/[strutils, sets, algorithm]
import mentions, i18n

type
  ItemContatoUi* = object
    jid*: string
    digitos*: string
    nomeCompleto*: string
    nome*: string
    sobrenome*: string
    salvo*: bool

proc limparCampoContato*(s: string): string =
  result = newStringOfCap(s.len)
  for ch in s:
    if ord(ch) >= 32:
      result.add ch
  result = result.strip()

proc normalizarNumeroContato*(raw: string): tuple[ok: bool, jid, digitos, erro: string] =
  let txt = raw.strip()
  if txt.len == 0:
    return (false, "", "", t("Informe o número com código do país e DDD (ex.: +5511999999999).", "Enter the number with country code and area code (e.g. +5511999999999).", "Escribe el número con código de país y de área (p. ej. +5511999999999)."))
  if '@' in txt:
    let low = txt.toLowerAscii()
    let arroba = low.find('@')
    var sufixo = low[arroba .. ^1]
    if sufixo == "@s.whatsapp.net": sufixo = "@c.us"
    if sufixo notin ["@c.us", "@lid"]:
      return (false, "", "", t("Identificador de contato inválido.", "Invalid contact identifier.", "Identificador de contacto no válido."))
    var dig = ""
    for ch in txt[0 ..< arroba]:
      if ch in Digits: dig.add ch
    if dig.len < 8 or dig.len > 20:
      return (false, "", "", t("Número de contato inválido.", "Invalid contact number.", "Número de contacto no válido."))
    return (true, dig & sufixo, (if sufixo == "@c.us": dig else: ""), "")

  var dig = ""
  for ch in txt:
    if ch in Digits: dig.add ch
    elif ch notin {'+', ' ', '-', '(', ')', '.'}:
      return (false, "", "", t("Use apenas números, espaços, parênteses, traço ou '+' no início.", "Use only digits, spaces, parentheses, hyphens or a '+' at the start.", "Usa solo números, espacios, paréntesis, guion o '+' al principio."))
  if dig.len < 8 or dig.len > 15:
    return (false, "", "", t("Informe o número com código do país e DDD (entre 8 e 15 dígitos).", "Enter the number with country code and area code (8 to 15 digits).", "Escribe el número con código de país y de área (entre 8 y 15 dígitos)."))
  (true, dig & "@c.us", dig, "")

proc validarCamposContato*(numeroRaw, nomeRaw, sobrenomeRaw: string): tuple[
    ok: bool, jid, digitos, nome, sobrenome, nomeCompleto, erro, campoInvalido: string] =
  let num = normalizarNumeroContato(numeroRaw)
  if not num.ok:
    return (false, "", "", "", "", "", num.erro, "numero")
  let nome = limparCampoContato(nomeRaw)
  let sobrenome = limparCampoContato(sobrenomeRaw)
  if nome.len == 0:
    return (false, "", "", "", "", "", t("Informe o nome do contato.", "Enter the contact name.", "Escribe el nombre del contacto."), "nome")
  let completo = if sobrenome.len > 0: nome & " " & sobrenome else: nome
  (true, num.jid, num.digitos, nome, sobrenome, completo, "", "")

proc dividirNomeSobrenome*(nomeCompleto: string): tuple[nome, sobrenome: string] =
  let t = limparCampoContato(nomeCompleto)
  if t.len == 0: return ("", "")
  let sp = t.find(' ')
  if sp < 0: return (t, "")
  (t[0 ..< sp].strip(), t[sp + 1 .. ^1].strip())

proc digitosTelefone*(jid: string): string =
  let j = normalizarJidContato(jid)
  if j.len == 0 or j.endsWith("@lid") or j.endsWith("@g.us"): ""
  else: extrairNumeroJid(j)

proc chaveCanonicaContato*(jid: string): string =
  ## Unifica telefone BR (8/9 dígitos) numa chave única para evitar duplicidade na agenda.
  let j = normalizarJidContato(jid)
  if j.len == 0: return ""
  let dig = digitosTelefone(j)
  if dig.len >= 8:
    let alt = chaveBrAlternativa(dig)
    if alt.len > 0:
      return "f:" & (if dig.len < alt.len: dig else: alt)
    return "f:" & dig
  j.toLowerAscii()

proc acharIndiceContato*(lista: openArray[ItemContatoUi], jid: string): int =
  let ch = chaveCanonicaContato(jid)
  if ch.len == 0: return -1
  for i, it in lista:
    if chaveCanonicaContato(it.jid) == ch: return i
  -1

const DDIS_2_DIGITOS = [
  "20", "27",
  "30", "31", "32", "33", "34", "36", "39",
  "40", "41", "43", "44", "45", "46", "47", "48", "49",
  "51", "52", "53", "54", "55", "56", "57", "58",
  "60", "61", "62", "63", "64", "65", "66",
  "81", "82", "84", "86",
  "90", "91", "92", "93", "94", "95", "98"
]

proc extrairDdiNumero*(numeroOuJid: string): string =
  ## Extrai o DDI (com '+', ex.: "+55") de um telefone/JID pessoal, ou "" se inválido/@lid.
  var fonte = numeroOuJid.strip()
  if '@' in fonte:
    let j = normalizarJidContato(fonte)
    if j.len == 0 or j.endsWith("@lid") or j.endsWith("@g.us"): return ""
    fonte = extrairNumeroJid(j)
  var dig = ""
  for ch in fonte:
    if ch in Digits: dig.add ch
  if dig.len < 8: return ""
  if dig[0] in {'1', '7'}:
    return "+" & dig[0 .. 0]
  if dig[0 .. 1] in DDIS_2_DIGITOS:
    return "+" & dig[0 .. 1]
  if dig.len >= 10 and dig[0] in '2' .. '9':
    return "+" & dig[0 .. 2]
  ""

proc ddiPadraoDeIds*(ids: HashSet[string], fallback: string = "+55"): string =
  ## Detecta o DDI padrão do próprio número conectado (fallback "+55").
  for id in ids:
    let low = id.toLowerAscii()
    if low.endsWith("@c.us") or low.endsWith("@s.whatsapp.net"):
      let d = extrairDdiNumero(id)
      if d.len > 0: return d
  for id in ids:
    let d = extrairDdiNumero(id)
    if d.len > 0: return d
  fallback

proc textoContagemContatos*(n: int): string =
  if n == 0: t("Nenhum contato.", "No contacts.", "Ningún contacto.")
  elif n == 1: t("1 contato.", "1 contact.", "1 contacto.")
  else: $n & t(" contatos.", " contacts.", " contactos.")

type ContatoPreparado* = object
  item*: ItemContatoUi
  norm*: string        ## nome normalizado para a busca (calculado uma vez)

proc prepararContatosSalvos*(itens: openArray[ItemContatoUi]): seq[ContatoPreparado] =
  ## Ordena e deduplica (chave canônica e nome) uma vez só; depois cada tecla da busca só filtra.
  ## Cada nome é normalizado uma vez (antes era a cada comparação da ordenação, a cada tecla).
  var cand: seq[tuple[norm: string, lid: int, it: ItemContatoUi]]
  for it in itens:
    if not it.salvo or it.nomeCompleto.len == 0 or pareceTelefone(it.nomeCompleto): continue
    let jLow = it.jid.toLowerAscii()
    if "@g.us" in jLow or "@broadcast" in jLow or "@newsletter" in jLow: continue
    let norm = normalizarTextoBusca(it.nomeCompleto)
    if norm.len == 0: continue
    cand.add (norm, (if jLow.endsWith("@lid"): 1 else: 0), it)
  cand.sort(proc (a, b: tuple[norm: string, lid: int, it: ItemContatoUi]): int =
    result = cmp(a.norm, b.norm)
    if result == 0: result = cmp(a.lid, b.lid))
  var vistos, vistosNomes = initHashSet[string]()
  for c in cand:
    let ch = chaveCanonicaContato(c.it.jid)
    if ch.len == 0 or ch in vistos or c.norm in vistosNomes: continue
    vistos.incl ch
    vistosNomes.incl c.norm
    result.add ContatoPreparado(item: c.it, norm: c.norm)

proc filtrarPreparados*(prep: openArray[ContatoPreparado], buscaRaw: string = ""): seq[ItemContatoUi] =
  ## Filtra por nome (sem acento/caixa) ou por 3+ dígitos do número.
  let qRaw = buscaRaw.strip()
  let q = normalizarTextoBusca(qRaw)
  var qDig = ""
  for ch in qRaw:
    if ch in Digits: qDig.add ch
  result = newSeqOfCap[ItemContatoUi](prep.len)
  for c in prep:
    if q.len == 0 or q in c.norm or (qDig.len >= 3 and qDig in c.item.digitos):
      result.add c.item

proc filtrarContatosSalvos*(itens: var seq[ItemContatoUi], buscaRaw: string = ""): seq[ItemContatoUi] =
  ## Ordena, deduplica por chave canônica/nome e filtra contatos salvos individuais por nome ou dígitos.
  filtrarPreparados(prepararContatosSalvos(itens), buscaRaw)

proc numeroInicialNovoContato*(buscaRaw, ddiPadrao: string): string =
  ## Preenche o número inicial no formulário Novo contato assumindo o DDI padrão editável.
  let baseDdi = if ddiPadrao.len > 0: ddiPadrao else: "+55"
  let ddiDig = baseDdi.strip(chars = {'+'})
  let qRaw = buscaRaw.strip()
  var qDig = ""
  for ch in qRaw:
    if ch in Digits: qDig.add ch
  if qDig.len >= 4:
    if qRaw.startsWith("+") or (ddiDig.len > 0 and qDig.startsWith(ddiDig)):
      return "+" & qDig
    return "+" & ddiDig & qDig
  baseDdi

# --- vCard: o formato em que o WhatsApp manda um contato na conversa ---------------------------------

type ContatoVcard* = object
  nome*: string        ## nome para mostrar
  digitos*: string     ## número com DDI (waid ou telefone com "+"); vazio = não dá para saber se é WhatsApp
  telefone*: string    ## o telefone como veio escrito no vCard

proc escaparVcard(s: string): string =
  for c in limparCampoContato(s):
    if c in {'\\', ',', ';'}: result.add '\\'
    result.add c

proc desescaparVcard(s: string): string =
  var i = 0
  while i < s.len:
    if s[i] == '\\' and i + 1 < s.len:
      inc i
      result.add(if s[i] in {'n', 'N'}: ' ' else: s[i])
    else: result.add s[i]
    inc i

proc montarVcard*(nomeCompleto, digitos: string): string =
  ## vCard 3.0 como o do WhatsApp: o `waid` é o que faz o celular mostrar "Conversar".
  let (nome, sobrenome) = dividirNomeSobrenome(nomeCompleto)
  "BEGIN:VCARD\nVERSION:3.0\n" &
    "N:" & escaparVcard(sobrenome) & ";" & escaparVcard(nome) & ";;;\n" &
    "FN:" & escaparVcard(nomeCompleto) & "\n" &
    "TEL;type=CELL;waid=" & digitos & ":" & formatarFoneLimpo(digitos) & "\n" &
    "END:VCARD"

proc lerVcard*(vcard: string, nomeExibido = ""): ContatoVcard =
  ## Nome e número de um vCard recebido. Havendo vários telefones, vale o primeiro que é do WhatsApp (waid).
  ## `nomeExibido` (displayName da mensagem) tem prioridade sobre o FN.
  var linhas: seq[string]
  for l in vcard.splitLines():
    if l.len > 0 and l[0] in {' ', '\t'} and linhas.len > 0: linhas[^1].add l[1 .. ^1]   # linha dobrada
    else: linhas.add l
  var fn, n, waid = ""
  for l in linhas:
    let dp = l.find(':')
    if dp <= 0: continue
    let partes = l[0 ..< dp].split(';')
    let valor = l[dp + 1 .. ^1].strip()
    var campo = partes[0].toUpperAscii()
    if '.' in campo: campo = campo[campo.rfind('.') + 1 .. ^1]        # "item1.TEL"
    case campo
    of "FN":
      if fn.len == 0: fn = desescaparVcard(valor)
    of "N":
      if n.len == 0:
        let p = valor.replace("\\;", " ").split(';')
        n = desescaparVcard((if p.len > 1: p[1] & " " else: "") & p[0])
    of "TEL":
      var id = ""
      for p in partes[1 .. ^1]:
        if p.toLowerAscii().startsWith("waid="):
          for c in p:
            if c in Digits: id.add c
      if result.telefone.len == 0 or (waid.len == 0 and id.len >= 8): result.telefone = valor
      if waid.len == 0 and id.len >= 8: waid = id
    else: discard
  result.digitos = waid
  if waid.len == 0 and result.telefone.startsWith("+"):
    var dig = ""
    for c in result.telefone:
      if c in Digits: dig.add c
    if dig.len >= 8: result.digitos = dig
  for c in [nomeExibido, fn, n, result.telefone]:
    result.nome = limparCampoContato(c)
    if result.nome.len > 0: break
