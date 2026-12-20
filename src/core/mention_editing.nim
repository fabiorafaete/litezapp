## Mentions while typing: the @ search, @all, and keeping them in step with the text.

import std/[strutils, sets, unicode]
import contact_ids, mention_model

# Regras de @todos (i18n + papel Admin + limite)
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

# Detecção de `@` no editor, filtragem incremental e sincronização de edições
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
