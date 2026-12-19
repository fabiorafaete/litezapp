## LiteZapp — Menções (`@`), `@todos` (i18n/admin), estado de edição e formatação acessível
## de mensagens e respostas (citações) sem dependência de interface gráfica.
import std/[strutils, tables, sets, unicode]
import telefones, nomecontato, i18n, message_kinds
export telefones   # formatarFoneLimpo / codigoDoPais (padrão de número do WhatsApp)
export nomecontato # como o nome de um contato aparece em cada lugar (nomeParaMostrar)

const
  LIMITE_NOMES_VISIVEIS* = 4
  MAX_MENTION_ALL* = 256
  JID_MENTION_ALL* = "@todos"

type
  ParticipanteGrupo* = object
    jid*: string            ## JID normalizado (ex.: 5511999999999@c.us ou ...@lid)
    numero*: string         ## dígitos do telefone ou usuário do JID (sem @)
    nome*: string           ## nome salvo na agenda (prioridade 1)
    pushname*: string       ## nome público / perfil no WhatsApp (prioridade 2)
    nomeExibicao*: string   ## melhor nome resolvido: salvo > perfil > número
    ehAdmin*: bool          ## true se admin ou superadmin no grupo

  RegistroContato* = object
    nomeSalvo*: string
    nomePerfil*: string
    numero*: string

  MencaoAtiva* = object
    jid*: string            ## JID do participante ou JID_MENTION_ALL
    numero*: string         ## token numérico sem '@' usado no envio (@numero)
    rotulo*: string         ## texto literal inserido no editor (ex.: "@João Silva")

  InfoCitacao* = object
    autorJid*: string
    autorNome*: string
    previa*: string
    tipo*: string
    autorEu*: bool

const
  ## Dicionário i18n centralizado para menção global no grupo (`@todos` / `@everyone`).
  DicionarioTodos*: array[3, tuple[idioma, palavra: string]] = [
    ("pt-BR", "todos"),
    ("en", "everyone"),
    ("es", "todos")
  ]

# ---------------------------------------------------------------------------------------------
# Normalização de texto e JIDs (reutilizável por API, banco e UI)
# ---------------------------------------------------------------------------------------------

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
  ## Nome que é só um número (ex.: "559392088821" ou "+5593...") vira o número formatado.
  let t = nome.strip()
  if t.len == 0: return t
  for c in t:
    if c notin Digits + {'+', ' ', '-', '(', ')', '.'}: return t
  var dig = ""
  for c in t:
    if c in Digits: dig.add c
  if dig.len >= 8: formatarFoneLimpo(dig) else: t

const MarcasOcultas = ["\u2219", "\u2022", "\u22C5", "\u00B7"]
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

# ---------------------------------------------------------------------------------------------
# Regras de @todos (i18n + papel Admin + limite)
# ---------------------------------------------------------------------------------------------

proc palavraTodos*(idioma: string = "pt-BR"): string =
  let norm = idioma.strip().toLowerAscii()
  for entry in DicionarioTodos:
    if entry.idioma.toLowerAscii() == norm:
      return entry.palavra
  let prefixo = norm.split('-', 1)[0]
  for entry in DicionarioTodos:
    if entry.idioma.toLowerAscii().split('-', 1)[0] == prefixo:
      return entry.palavra
  "todos"

proc podeMencionarTodos*(souAdmin: bool, totalParticipantes: int, maxLimite: int = MAX_MENTION_ALL): bool =
  souAdmin and totalParticipantes > 0 and totalParticipantes <= maxLimite

proc expandirTodosJids*(participantes: openArray[ParticipanteGrupo], meusIds: HashSet[string]): seq[string] =
  var vistos = initHashSet[string]()
  for p in participantes:
    if p.jid.len == 0 or p.jid == JID_MENTION_ALL: continue
    if participanteEhEu(p, meusIds): continue
    let norm = normalizarJidContato(p.jid)
    if norm.len > 0 and norm notin vistos:
      vistos.incl norm
      result.add norm

# ---------------------------------------------------------------------------------------------
# Detecção de `@` no editor, filtragem incremental e sincronização de edições
# ---------------------------------------------------------------------------------------------

proc ehSeparadorAntesArroba(c: char): bool {.inline.} =
  c in {' ', '\t', '\r', '\n'}

proc ehFimTokenMencao(s: string, pos: int): bool {.inline.} =
  if pos >= s.len: return true
  s[pos] in {' ', '\t', '\r', '\n', ',', '.', '!', '?', ':', ';', ')', ']', '"', '\''}

proc utf16ParaByteUtf8*(s: string, utf16Pos: int): int =
  ## Converte índice de unidade UTF-16 (`EM_GETSEL`) em índice de byte UTF-8 válido.
  if utf16Pos <= 0 or s.len == 0: return 0
  var u16 = 0
  var i = 0
  while i < s.len and u16 < utf16Pos:
    let rl = runeLenAt(s, i)
    let r = runeAt(s, i)
    let passoU16 = if int(r) > 0xFFFF: 2 else: 1
    if u16 + passoU16 > utf16Pos: break
    u16 += passoU16
    i += rl
  i

proc byteUtf8ParaUtf16*(s: string, bytePos: int): int =
  ## Converte índice de byte UTF-8 para índice de unidade UTF-16 (`EM_SETSEL`).
  let lim = max(0, min(bytePos, s.len))
  var i = 0
  while i < lim:
    let rl = runeLenAt(s, i)
    let r = runeAt(s, i)
    result += (if int(r) > 0xFFFF: 2 else: 1)
    i += rl

proc capturarTermoMencao*(texto: string, cursorBytePos: int,
                          inicioArroba: var int, termo: var string): bool =
  ## Detecta `@termo` antes do cursor, apenas quando `@` está no início do texto ou após espaço/quebra.
  inicioArroba = -1
  termo = ""
  if cursorBytePos <= 0 or cursorBytePos > texto.len: return false
  var i = cursorBytePos - 1
  while i >= 0:
    let c = texto[i]
    if c == '@':
      if i == 0 or ehSeparadorAntesArroba(texto[i - 1]):
        inicioArroba = i
        termo = texto[i + 1 ..< cursorBytePos]
        return true
      return false
    if ehSeparadorAntesArroba(c):
      return false
    dec i
  false

proc pontuacaoCandidato(p: ParticipanteGrupo, termoNorm: string): int =
  ## Menor valor = melhor prioridade (0 = prefixo exato, 1 = prefixo palavra, 2 = substring, -1 = sem match).
  if termoNorm.len == 0: return 0
  let campos = [
    normalizarTextoBusca(p.nomeExibicao),
    normalizarTextoBusca(p.nome),
    normalizarTextoBusca(p.pushname),
    p.numero
  ]
  var melhor = 99
  for c in campos:
    if c.len == 0: continue
    if c.startsWith(termoNorm):
      return 0
    let pos = c.find(termoNorm)
    if pos > 0:
      if pos > 0 and c[pos - 1] == ' ':
        if melhor > 1: melhor = 1
      elif melhor > 2:
        melhor = 2
  if melhor < 99: melhor else: -1

proc filtrarCandidatos*(participantes: openArray[ParticipanteGrupo],
                        termo: string,
                        jaMencionados: openArray[MencaoAtiva],
                        meusIds: HashSet[string],
                        souAdmin: bool,
                        maxTodos: int = MAX_MENTION_ALL,
                        idioma: string = "pt-BR"): seq[ParticipanteGrupo] =
  ## Filtra participantes do grupo (sem o próprio usuário e ocultando quem já está mencionado).
  ## Inclui `@todos` apenas quando o usuário é admin e o grupo respeita o limite.
  var jaSet = initHashSet[string]()
  for m in jaMencionados:
    jaSet.incl normalizarJidContato(m.jid)

  let termoNorm = normalizarTextoBusca(termo.strip())

  if podeMencionarTodos(souAdmin, participantes.len, maxTodos) and
     JID_MENTION_ALL notin jaSet:
    let pal = palavraTodos(idioma)
    let palNorm = normalizarTextoBusca(pal)
    var casaTodos = termoNorm.len == 0 or palNorm.startsWith(termoNorm) or (termoNorm in palNorm)
    if not casaTodos:
      for entry in DicionarioTodos:
        let alt = normalizarTextoBusca(entry.palavra)
        if alt.startsWith(termoNorm):
          casaTodos = true
          break
    if casaTodos:
      result.add ParticipanteGrupo(
        jid: JID_MENTION_ALL,
        numero: pal,
        nome: pal,
        nomeExibicao: pal,
        ehAdmin: false
      )

  var prefixo: seq[ParticipanteGrupo]
  var palavra: seq[ParticipanteGrupo]
  var contem: seq[ParticipanteGrupo]

  for p in participantes:
    if p.jid.len == 0 or p.jid == JID_MENTION_ALL: continue
    if participanteEhEu(p, meusIds): continue
    let jNorm = normalizarJidContato(p.jid)
    if jNorm in jaSet: continue
    case pontuacaoCandidato(p, termoNorm)
    of 0: prefixo.add p
    of 1: palavra.add p
    of 2: contem.add p
    else: discard

  result.add prefixo
  result.add palavra
  result.add contem

proc tokenMencaoPresenteNoTexto*(texto, rotulo: string): bool =
  ## Verifica se `rotulo` (ex.: "@João Silva") continua íntegro no texto, em fronteira válida.
  if rotulo.len == 0 or texto.len < rotulo.len: return false
  var pos = 0
  while pos <= texto.len - rotulo.len:
    let achado = texto.find(rotulo, start = pos)
    if achado < 0: return false
    let inicioOk = (achado == 0) or ehSeparadorAntesArroba(texto[achado - 1])
    let fimOk = ehFimTokenMencao(texto, achado + rotulo.len)
    if inicioOk and fimOk: return true
    pos = achado + 1
  false

proc sincronizarMencoesNoTexto*(mencoes: var seq[MencaoAtiva], texto: string) =
  ## Remove da lista de menções ativas qualquer `@NomeCompleto` que o usuário apagou ou alterou.
  var vivas: seq[MencaoAtiva]
  for m in mencoes:
    if tokenMencaoPresenteNoTexto(texto, m.rotulo):
      vivas.add m
  if vivas.len != mencoes.len:
    mencoes = vivas

proc registrarMencao*(mencoes: var seq[MencaoAtiva], p: ParticipanteGrupo, idioma: string = "pt-BR"): string =
  ## Registra o candidato selecionado e devolve o rótulo com espaço obrigatório (ex.: "@João Silva ").
  if p.jid == JID_MENTION_ALL:
    let pal = palavraTodos(idioma)
    let rot = "@" & pal
    var existe = false
    for m in mencoes:
      if m.jid == JID_MENTION_ALL:
        existe = true
        break
    if not existe:
      mencoes.add MencaoAtiva(jid: JID_MENTION_ALL, numero: pal, rotulo: rot)
    return rot & " "

  let jNorm = normalizarJidContato(p.jid)
  # Participante só com @lid: p.numero é o usuário do @lid, não um telefone (não formata como número).
  let foneParaNome = if jNorm.endsWith("@lid") and p.numero == parteUsuarioJid(jNorm): "" else: p.numero
  let nome = escolherMelhorNome(
    (if p.nomeExibicao.len > 0: p.nomeExibicao else: p.nome),
    p.pushname,
    foneParaNome,
    (if p.nomeExibicao.len > 0: p.nomeExibicao else: parteUsuarioJid(p.jid))
  )
  let rot = "@" & nome
  # Token numérico no corpo precisa casar com a parte de usuário do JID enviado em `mentionedList`.
  let uJid = extrairNumeroJid(jNorm)
  let num = if uJid.len > 0: uJid elif p.numero.len > 0: p.numero else: parteUsuarioJid(jNorm)
  var existe = false
  for m in mencoes:
    if normalizarJidContato(m.jid) == jNorm:
      existe = true
      break
  if not existe:
    mencoes.add MencaoAtiva(jid: jNorm, numero: num, rotulo: rot)
  rot & " "

proc substituirTrechoMencao*(texto: string, inicioArroba, cursorFim: int, inserido: string): tuple[novoTexto: string, novoCursor: int] =
  let ini = max(0, min(inicioArroba, texto.len))
  let fim = max(ini, min(cursorFim, texto.len))
  let prefixo = if ini > 0: texto[0 ..< ini] else: ""
  let sufixo = if fim < texto.len: texto[fim .. ^1] else: ""
  var ins = inserido
  if sufixo.len > 0 and sufixo[0] == ' ' and ins.endsWith(" "):
    # Evita espaço duplicado apenas quando já existe espaço imediatamente após o cursor.
    ins = ins[0 .. ^2]
    result.novoTexto = prefixo & ins & sufixo
    result.novoCursor = prefixo.len + ins.len + 1
  else:
    result.novoTexto = prefixo & ins & sufixo
    result.novoCursor = prefixo.len + ins.len

proc prepararEnvioComMencoes*(texto: string,
                              mencoes: openArray[MencaoAtiva],
                              participantes: openArray[ParticipanteGrupo],
                              meusIds: HashSet[string],
                              souAdmin: bool,
                              maxTodos: int = MAX_MENTION_ALL,
                              idioma: string = "pt-BR"): tuple[textoEnvio: string, jids: seq[string]] =
  ## Converte cada `@NomeCompleto` ativo em `@numero` e monta `mentionedJidList` com JIDs únicos.
  ## Para `@todos`, expande apenas se o usuário for admin e o grupo estiver dentro do limite.
  result.textoEnvio = texto
  if mencoes.len == 0 or texto.len == 0: return

  var vistos = initHashSet[string]()
  var normais: seq[MencaoAtiva]
  var pediuTodos = false

  let textoOriginal = result.textoEnvio
  for m in mencoes:
    if not tokenMencaoPresenteNoTexto(textoOriginal, m.rotulo): continue
    if m.jid == JID_MENTION_ALL:
      pediuTodos = true
    else:
      normais.add m

  # Substitui do rótulo mais longo para o mais curto para evitar colisão de prefixos.
  for i in 0 ..< normais.len:
    for j in i + 1 ..< normais.len:
      if normais[j].rotulo.len > normais[i].rotulo.len:
        swap(normais[i], normais[j])

  for m in normais:
    let jNorm = normalizarJidContato(m.jid)
    if jNorm.len > 0 and not jidEhMeu(jNorm, meusIds) and jNorm notin vistos:
      vistos.incl jNorm
      result.jids.add jNorm
    # O WhatsApp só destaca a menção quando "@xxx" no texto é a parte do usuário do JID mencionado.
    # Em grupo com @lid, usar o telefone aqui (como antes) deixava o texto e o JID diferentes.
    let numTok = if jNorm.len > 0: parteUsuarioJid(jNorm) elif m.numero.len > 0: m.numero else: ""
    let tokenWa = if numTok.len > 0: "@" & numTok else: m.rotulo
    var substituido = false
    var outBuf = newStringOfCap(result.textoEnvio.len)
    var pos = 0
    while pos < result.textoEnvio.len:
      let achado = result.textoEnvio.find(m.rotulo, start = pos)
      if achado < 0:
        outBuf.add result.textoEnvio[pos .. ^1]
        break
      let iniOk = (achado == 0) or ehSeparadorAntesArroba(result.textoEnvio[achado - 1])
      let fimOk = ehFimTokenMencao(result.textoEnvio, achado + m.rotulo.len)
      if iniOk and fimOk:
        outBuf.add result.textoEnvio[pos ..< achado]
        outBuf.add tokenWa
        pos = achado + m.rotulo.len
        substituido = true
      else:
        outBuf.add result.textoEnvio[pos .. achado]
        pos = achado + 1
    if substituido:
      result.textoEnvio = move(outBuf)

  if pediuTodos and podeMencionarTodos(souAdmin, participantes.len, maxTodos):
    for jid in expandirTodosJids(participantes, meusIds):
      if jid notin vistos:
        vistos.incl jid
        result.jids.add jid

# ---------------------------------------------------------------------------------------------
# Resolução de JIDs e Formatação Acessível (sem `@` repetido, agrupamento, citações limpas)
# ---------------------------------------------------------------------------------------------

proc adicionarMapaNomes*(mapa: var Table[string, string], jid, nome: string) =
  let n = nome.strip()
  let j = normalizarJidContato(jid)
  if n.len == 0 or j.len == 0: return
  mapa[j] = n
  let u = parteUsuarioJid(j)
  if u.len > 0:
    mapa[u] = n

proc registrarParticipanteNoMapa*(mapa: var Table[string, string], p: ParticipanteGrupo) =
  ## Registra JID principal, telefone `@c.us` e variante BR (8/9 dígitos) para o mesmo participante.
  if p.nomeExibicao.len == 0 or pareceTelefone(p.nomeExibicao): return
  adicionarMapaNomes(mapa, p.jid, p.nomeExibicao)
  let dig = extrairNumeroJid(p.numero)
  if dig.len >= 8:
    adicionarMapaNomes(mapa, dig & "@c.us", p.nomeExibicao)
    let alt = chaveBrAlternativa(dig)
    if alt.len > 0:
      adicionarMapaNomes(mapa, alt & "@c.us", p.nomeExibicao)

proc buscarNomeNoMapa(chave: string, mapa: Table[string, string]): string =
  if chave.len > 0 and mapa.hasKey(chave):
    return mapa[chave].strip()
  ""

proc resolverNomeJid*(jid: string,
                      mapaNomes: Table[string, string],
                      meusIds: HashSet[string]): string =
  if jidEhMeu(jid, meusIds): return t("Você", "You", "Tú")
  let jNorm = normalizarJidContato(jid)
  for cand in [jNorm, parteUsuarioJid(jNorm)]:
    let achado = buscarNomeNoMapa(cand, mapaNomes)
    if achado.len > 0: return achado
  if jNorm.endsWith("@lid"): return t("Contato", "Contact", "Contacto")   # dígitos de @lid não são telefone (o nome real vem em mencoesNomes)
  let dig = extrairNumeroJid(jNorm)
  if dig.len > 0:
    let alt = chaveBrAlternativa(dig)
    for cand in [alt & "@c.us", alt]:
      let achado = buscarNomeNoMapa(cand, mapaNomes)
      if achado.len > 0: return achado
    return formatarFoneLimpo(dig)
  let u = parteUsuarioJid(jNorm)
  if u.len > 0: return u
  t("Participante", "Participant", "Participante")

proc limparMencoesNoTexto*(texto: string,
                           mapaNomes: Table[string, string],
                           meusIds: HashSet[string]): string =
  ## Substitui ocorrências `@numero` (ex.: `@5511999999999`) pelo nome limpo (ou `"Você"`), sem `@`.
  if '@' notin texto: return texto
  result = newStringOfCap(texto.len)
  var i = 0
  while i < texto.len:
    if texto[i] == '@' and (i == 0 or not (texto[i - 1] in Letters + Digits + {'_', '.'})):
      var j = i + 1
      while j < texto.len and texto[j] in Digits:
        inc j
      let qtdDig = j - (i + 1)
      let fimOk = (j == texto.len) or not (texto[j] in Letters + {'_'})
      if qtdDig >= 5 and qtdDig <= 20 and fimOk:
        let tokenDig = texto[i + 1 ..< j]
        let alt = chaveBrAlternativa(tokenDig)
        var nome = ""
        if jidEhMeu(tokenDig & "@c.us", meusIds) or jidEhMeu(tokenDig & "@lid", meusIds) or
           (tokenDig in meusIds) or
           (alt.len > 0 and (jidEhMeu(alt & "@c.us", meusIds) or alt in meusIds)):
          nome = t("Você", "You", "Tú")
        else:
          for cand in [tokenDig & "@c.us", tokenDig & "@lid", tokenDig, alt & "@c.us", alt]:
            nome = buscarNomeNoMapa(cand, mapaNomes)
            if nome.len > 0: break
          if nome.len == 0:
            nome = formatarFoneLimpo(tokenDig)
        result.add nome
        i = j
        continue
    result.add texto[i]
    inc i

proc listaFalada*(nomes: openArray[string], limite: int = LIMITE_NOMES_VISIVEIS): string =
  ## Lista como se fala: "Ana", "Ana e Bia", "Ana, Bia e Caio"; acima do limite, "Ana, Bia, Caio, Davi e mais
  ## 3 pessoas" (o leitor de tela não precisa ler todos os nomes para dar a ideia).
  let n = nomes.len
  if n == 0: return ""
  if n <= max(limite, 1):
    if n == 1: return nomes[0]
    return nomes[0 ..< n - 1].join(", ") & t(" e ", " and ", " y ") & nomes[n - 1]
  let extras = n - limite
  nomes[0 ..< limite].join(", ") & t(" e mais ", " and ", " y ") & $extras &
    (if extras == 1: t(" pessoa", " more person", " persona más") else: t(" pessoas", " more people", " personas más"))

proc resumoMencionados*(jids: openArray[string],
                        mapaNomes: Table[string, string],
                        meusIds: HashSet[string],
                        completo: bool = false): tuple[resumo: string, nomes: seq[string]] =
  ## Constrói a lista resumida dos mencionados (priorizando `"Você"` em 1º lugar e cortando acima de 4).
  if jids.len == 0: return
  var vistos = initHashSet[string]()
  var incluiEu = false
  var outros: seq[string]

  for raw in jids:
    let j = normalizarJidContato(raw)
    if j.len == 0 or j in vistos: continue
    vistos.incl j
    if jidEhMeu(j, meusIds):
      incluiEu = true
    else:
      outros.add resolverNomeJid(j, mapaNomes, meusIds)

  if incluiEu:
    result.nomes.add t("Você", "You", "Tú")
  for n in outros:
    result.nomes.add n

  if result.nomes.len == 0: return
  result.resumo = listaFalada(result.nomes, if completo: result.nomes.len else: LIMITE_NOMES_VISIVEIS)

proc rotuloPreviaMidia*(tipo: string): string =
  ## Nome do tipo de mídia, sem símbolos (o leitor de tela lê exatamente isto).
  case tipo.strip().toLowerAscii()
  of "ptt", "audio": t("Áudio", "Audio", "Audio")
  of "audio_sticker": t("Figurinha de áudio", "Audio sticker", "Sticker de audio")
  of "image": t("Imagem", "Image", "Imagen")
  of "video", "ptv": t("Vídeo", "Video", "Video")
  of "document": t("Documento", "Document", "Documento")
  of "sticker": t("Figurinha", "Sticker", "Sticker")
  of "location": t("Localização", "Location", "Ubicación")
  of "contact", "vcard", "multi_vcard": t("Contato", "Contact", "Contacto")
  of "call_log": t("Ligação", "Call", "Llamada")
  of "status", "status_reacao": t("Status", "Status", "Estado")
  else: t("Mensagem", "Message", "Mensaje")

proc truncarPreviaUtf8*(s: string, limiteBytes: int = 64): string =
  result = s.replace("\r", " ").replace("\n", " ").strip()
  if result.len <= limiteBytes: return
  var n = limiteBytes
  while n > 0 and (ord(result[n]) and 0xC0) == 0x80:
    dec n
  result = result[0 ..< n] & "..."

proc formatarPreviaCitacao*(cit: InfoCitacao): string =
  ## Trecho da mensagem citada: texto ("chat") vem inteiro, sem cortar; mídia sem legenda vira o nome do
  ## tipo (rotuloPreviaMidia); com legenda, ela é cortada no fim de uma palavra, sem reticências.
  let limpa = displayText(cit.tipo, cit.previa.replace("\r", " ").replace("\n", " ").strip())
  if limpa.len == 0: return rotuloPreviaMidia(cit.tipo)
  if cit.tipo.strip().toLowerAscii() in ["chat", ""]: return limpa
  if limpa.len <= 64: return limpa
  var n = 64
  while n > 0 and (ord(limpa[n]) and 0xC0) == 0x80: dec n
  let corte = limpa.rfind(' ', last = n - 1)
  if corte >= 24: n = corte
  limpa[0 ..< n].strip()

proc juntarFrase(corpo, resto: string): string =
  ## "corpo. resto", sem ponto duplo quando o corpo já termina em pontuação.
  if corpo.len == 0: return resto
  if corpo[^1] in {'.', '!', '?', ':'}: corpo & " " & resto else: corpo & ". " & resto

proc formatarLinhaMsgAcessivel*(selPrefixo, quemBase: string,
                                euMesmo: bool,
                                corpoLimpo: string,
                                cit: InfoCitacao,
                                nomesMencResumo: string,
                                ehVozBotao: bool): string =
  ## Linha no padrão do WhatsApp para leitores de tela, só com vírgula, dois-pontos e ponto (nada de aspas,
  ## travessão ou colchetes, que o leitor fala como símbolo):
  ## - João mencionou Você, Maria: texto
  ## - João respondeu a Maria: resposta. Mensagem respondida: trecho
  ## - João mencionou Você e Ana, e respondeu a Maria: resposta. Mensagem respondida: trecho
  ## - João mencionou Ana, Bia, Caio, Davi e mais 3 pessoas: texto
  ## - João respondeu ao seu status: resposta. Status: trecho
  let temCit = cit.autorNome.len > 0 or cit.autorEu or cit.previa.len > 0 or cit.tipo.len > 0
  let temMent = nomesMencResumo.len > 0

  result = newStringOfCap(selPrefixo.len + quemBase.len + nomesMencResumo.len + corpoLimpo.len + cit.previa.len + 64)
  result.add selPrefixo
  result.add(if euMesmo: t("Você", "You", "Tú") else: quemBase)

  if temMent:
    result.add t(" mencionou ", " mentioned ", (if euMesmo: " mencionaste " else: " mencionó "))
    result.add nomesMencResumo

  if not temCit:
    if ehVozBotao and not temMent: result.add ", " & corpoLimpo
    else: result.add ": " & corpoLimpo
    result = semNumeroOculto(result)
    return

  let ehStatus = cit.tipo in ["status", "status_reacao"]
  let alvo =
    if ehStatus:
      if cit.autorEu: t("seu status", "your status", "tu estado")
      elif cit.autorNome.len > 0: t("status de " & cit.autorNome, cit.autorNome & "'s status", "el estado de " & cit.autorNome)
      else: t("status", "a status", "un estado")
    elif cit.autorEu: t("você", "you", "ti")
    elif cit.autorNome.len > 0: cit.autorNome
    else: t("contato", "contact", "contacto")
  let acao =
    if cit.tipo == "status_reacao": t("reagiu ao ", "reacted to ", (if euMesmo: "reaccionaste a " else: "reaccionó a "))
    elif ehStatus: t("respondeu ao ", "replied to ", (if euMesmo: "respondiste a " else: "respondió a "))
    else: t("respondeu a ", "replied to ", (if euMesmo: "respondiste a " else: "respondió a "))
  # Depois da lista de mencionados ("Ana e Bia"), a vírgula separa as duas ações: "mencionou Ana e Bia, e
  # respondeu a Caio" (sem ela, o "e" da lista e o da resposta se confundem).
  result.add(if temMent: t(", e ", ", and ", ", y ") & acao else: " " & acao)
  result.add alvo
  let citado = (if ehStatus: t("Status: ", "Status: ", "Estado: ") else: t("Mensagem respondida: ", "Replied message: ", "Mensaje respondido: ")) & formatarPreviaCitacao(cit)
  if corpoLimpo.len > 0:
    result.add ": "
    result.add juntarFrase(corpoLimpo, citado)
  else:
    result.add ". "
    result.add citado
  result = semNumeroOculto(result)

proc formatarTextoMsgComContexto*(selPrefixo, quemBase, textoBruto: string,
                                  euMesmo: bool,
                                  mencionados: openArray[string],
                                  citAutor, citTexto, citTipo: string,
                                  citEu: bool,
                                  ehVozBotao: bool,
                                  sufixoCorpo: string,
                                  mapaNomes: Table[string, string],
                                  meusIds: HashSet[string]): string =
  ## Helper unificado usado na lista de mensagens, prévias de conversa e notificações.
  let resMent = resumoMencionados(mencionados, mapaNomes, meusIds)
  let cit = InfoCitacao(
    autorNome: citAutor,
    previa: limparMencoesNoTexto(citTexto, mapaNomes, meusIds),
    tipo: citTipo,
    autorEu: citEu or jidEhMeu(citAutor, meusIds)
  )
  let corpoBase = if ehVozBotao: textoBruto
                  else: limparMencoesNoTexto(textoBruto, mapaNomes, meusIds) & sufixoCorpo
  formatarLinhaMsgAcessivel(selPrefixo, quemBase, euMesmo, corpoBase, cit, resMent.resumo, ehVozBotao)

proc serializarMapaNomes*(mapa: Table[string, string], jids: openArray[string], meusIds: HashSet[string]): string =
  ## Compacta apenas os nomes conhecidos dos `jids` referenciados na mensagem (`jid=Nome\x1c...`).
  if jids.len == 0: return ""
  var partes: seq[string]
  var vistos = initHashSet[string]()
  for raw in jids:
    let j = normalizarJidContato(raw)
    if j.len == 0 or j in vistos: continue
    vistos.incl j
    if jidEhMeu(j, meusIds): continue
    var nome = ""
    if mapa.hasKey(j): nome = mapa[j]
    else:
      let u = parteUsuarioJid(j)
      if u.len > 0 and mapa.hasKey(u): nome = mapa[u]
    let limpo = nome.replace('\x1c', ' ').replace('\x1d', ' ').replace('\x1e', ' ').replace('\x1f', ' ').replace('=', ' ').strip()
    if limpo.len > 0:
      partes.add(j & "=" & limpo)
  partes.join("\x1c")

proc preencherMapaNomesSerializado*(mapa: var Table[string, string], serializado: string,
                                          apenasAusentes: bool = false, atual: bool = false) =
  ## `atual`: os nomes vieram escolhidos agora pelo núcleo (salvo > telefone real formatado) e valem sobre o
  ## que o mapa já tinha (nome público antigo), inclusive o telefone; número mascarado nunca entra.
  if serializado.len == 0: return
  for item in serializado.split('\x1c'):
    let eq = item.find('=')
    if eq > 0 and eq + 1 < item.len:
      let jid = normalizarJidContato(item[0 ..< eq])
      let nome = item[eq + 1 .. ^1]
      if jid.len == 0 or ehNumeroOculto(nome): continue
      if atual:
        if not nome.strip().allCharsInSet(Digits): adicionarMapaNomes(mapa, jid, nome)
        continue
      # Para @lid o telefone formatado é justamente o que se quer mostrar (os dígitos do @lid não são número).
      if jid.len == 0 or (pareceTelefone(nome) and not jid.endsWith("@lid")): continue
      if apenasAusentes and mapa.hasKey(jid) and not pareceTelefone(mapa[jid]): continue
      adicionarMapaNomes(mapa, jid, nome)
