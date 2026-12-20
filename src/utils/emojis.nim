## LiteZapp — Base de emojis Unicode embutida em tempo de compilação (.rdata), com nome e busca no idioma do
## app (tolerante a acentos e erros de digitação) e lista de recentes.
## Os arquivos utils/emoji-test.txt (Unicode) e utils/emoji-<idioma>.txt (nomes do CLDR, uma linha por emoji:
## "emoji<TAB>nome | termo | termo...") são lidos apenas em tempo de compilação.
## Idioma novo: um valor em IdiomaEmoji (na ordem de config.Idioma), o emoji-<código>.txt em ANOTACOES e uma
## coluna em NOMES_CATEGORIAS e SINONIMOS.
import std/[strutils, os, tables]
from std/unicode import Rune, runes, toUTF8
import app_data

const
  MAX_RECENTES* = 30
  ARQ_RECENTES = "emojis_recentes.txt"

type
  IdiomaEmoji* = enum   ## mesma ordem de config.Idioma
    iePt = "pt"
    ieEn = "en"
    ieEs = "es"

  EmojiItem* = object
    simbolo*: string
    nomes*: array[IdiomaEmoji, string]   ## nome falado em cada idioma
    busca*: array[IdiomaEmoji, string]   ## termos normalizados de cada idioma, com o nome em inglês de reserva
    categoria*: uint8

  EmojiCategoria* = object
    nomes*: array[IdiomaEmoji, string]
    inicio*: int32
    quantidade*: int32

const
  TOM_PELE = ["1F3FB", "1F3FC", "1F3FD", "1F3FE", "1F3FF"]
  SINONIMOS: array[IdiomaEmoji, seq[(string, string)]] = [
    @[("🤔", "pensamento"), ("👍", "joinha"), ("😂", "risada"), ("🤣", "risada")],
    @[],
    @[("😂", "jaja"), ("🤣", "jaja"), ("👍", "me gusta")]]
  NOMES_CATEGORIAS: array[9, array[IdiomaEmoji, string]] = [   ## grupos do emoji-test.txt, como no WhatsApp
    ["Smileys e emoções", "Smileys & Emotion", "Emoticonos y emociones"],
    ["Pessoas e corpo", "People & Body", "Personas y cuerpo"],
    ["Animais e natureza", "Animals & Nature", "Animales y naturaleza"],
    ["Comidas e bebidas", "Food & Drink", "Comida y bebida"],
    ["Viagens e lugares", "Travel & Places", "Viajes y lugares"],
    ["Atividades", "Activities", "Actividades"],
    ["Objetos", "Objects", "Objetos"],
    ["Símbolos", "Symbols", "Símbolos"],
    ["Bandeiras", "Flags", "Banderas"]]

proc stripFe0f(s: string): string {.compileTime.} =
  s.replace("\xEF\xB8\x8F", "")

proc dobrarAcento(r: Rune): char =
  let c = r.int32
  case c
  of 0x41..0x5A: char(c + 32)
  of 0x61..0x7A, 0x30..0x39: char(c)
  of 0xE0..0xE5, 0xC0..0xC5: 'a'
  of 0xE7, 0xC7: 'c'
  of 0xE8..0xEB, 0xC8..0xCB: 'e'
  of 0xEC..0xEF, 0xCC..0xCF: 'i'
  of 0xF1, 0xD1: 'n'
  of 0xF2..0xF6, 0xD2..0xD6: 'o'
  of 0xF9..0xFC, 0xD9..0xDC: 'u'
  of 0xFD, 0xFF, 0xDD: 'y'
  else: ' '

proc normalizarBusca*(s: string): string =
  result = newStringOfCap(s.len)
  for r in runes(s):
    let ch = dobrarAcento(r)
    if ch == ' ':
      if result.len > 0 and result[^1] != ' ':
        result.add ' '
    else:
      result.add ch
  if result.len > 0 and result[^1] == ' ':
    result.setLen(result.len - 1)

proc juntarTokensUnicos(bruto: string): string {.compileTime.} =
  var vistos = initTable[string, bool](32)
  result = newStringOfCap(bruto.len)
  for tok in normalizarBusca(bruto).split(' '):
    if tok.len == 0 or tok in vistos: continue
    vistos[tok] = true
    if result.len > 0: result.add ' '
    result.add tok

proc carregarAnotacoes(raw: string, sinonimos: openArray[(string, string)]):
    Table[string, tuple[nome, termos: string]] {.compileTime.} =
  ## Lê um emoji-<idioma>.txt: chave = o emoji sem FE0F; nome = o primeiro termo.
  result = initTable[string, tuple[nome, termos: string]](2048)
  for linha in raw.splitLines():
    let tab = linha.find('\t')
    if tab <= 0: continue
    let ch = stripFe0f(linha[0 ..< tab].strip())
    let resto = linha[tab + 1 .. ^1].strip()
    if ch.len == 0 or resto.len == 0: continue
    let pipe = resto.find('|')
    let tts = (if pipe >= 0: resto[0 ..< pipe] else: resto).strip()
    result[ch] = (nome: tts, termos: resto)
  for (chave, extra) in sinonimos:
    let k = stripFe0f(chave)
    if k in result:
      result[k].termos.add " | " & extra

proc ehTomDePele(cps: string): bool {.compileTime.} =
  for tok in cps.splitWhitespace():
    if tok in TOM_PELE: return true
  false

proc decodificarEmoji(cps: string): string {.compileTime.} =
  result = ""
  for tok in cps.splitWhitespace():
    let cp = parseHexInt(tok)
    result.add toUTF8(Rune(cp))

proc extrairNomeEmoji(comentario: string): string {.compileTime.} =
  ## Espera formato "<emoji> E<ver> <nome>" após o '#'.
  let t = comentario.strip()
  var i = 0
  while i < t.len:
    if t[i] == ' ' and i + 3 < t.len and t[i + 1] == 'E' and t[i + 2] in Digits:
      var j = i + 2
      while j < t.len and t[j] in Digits: inc j
      if j < t.len and t[j] == '.':
        inc j
        let digIni = j
        while j < t.len and t[j] in Digits: inc j
        if j > digIni and j < t.len and t[j] == ' ':
          return t[j + 1 .. ^1].strip()
    inc i
  ""

proc nomesCategoria(grupo: string): array[IdiomaEmoji, string] {.compileTime.} =
  ## Nome do grupo oficial do emoji-test.txt em cada idioma; grupo desconhecido fica com o nome em inglês.
  for nomes in NOMES_CATEGORIAS:
    if nomes[ieEn] == grupo: return nomes
  for ie in IdiomaEmoji: result[ie] = grupo

proc contarEmojiTest(raw: string): tuple[itens, grupos: int] {.compileTime.} =
  var grupoAtual = ""
  var qtdGrupo = 0
  for linha in raw.splitLines():
    if linha.startsWith("# group:"):
      if grupoAtual.len > 0 and qtdGrupo > 0: inc result.grupos
      grupoAtual = linha[8 .. ^1].strip()
      qtdGrupo = 0
      continue
    if linha.len == 0 or linha[0] == '#': continue
    let semi = linha.find(';')
    let hash = linha.find('#')
    if semi <= 0 or hash <= semi: continue
    let status = linha[semi + 1 ..< hash].strip()
    if status != "fully-qualified": continue
    let cps = linha[0 ..< semi].strip()
    if ehTomDePele(cps): continue
    if extrairNomeEmoji(linha[hash + 1 .. ^1]).len == 0: continue
    inc result.itens
    inc qtdGrupo
  if grupoAtual.len > 0 and qtdGrupo > 0: inc result.grupos

proc carregarEmojiTest[N, G: static int](raw: string, anotacoes: array[IdiomaEmoji, string]): tuple[
    itens: array[N, EmojiItem], grupos: array[G, EmojiCategoria]] {.compileTime.} =
  var mapas: array[IdiomaEmoji, Table[string, tuple[nome, termos: string]]]
  for ie in IdiomaEmoji: mapas[ie] = carregarAnotacoes(anotacoes[ie], SINONIMOS[ie])
  var iIdx = 0
  var gIdx = 0
  var grupoNome = ""
  var grupoIni = 0
  var grupoQtd = 0

  for linha in raw.splitLines():
    if linha.startsWith("# group:"):
      if grupoNome.len > 0 and grupoQtd > 0:
        result.grupos[gIdx] = EmojiCategoria(
          nomes: nomesCategoria(grupoNome), inicio: grupoIni.int32, quantidade: grupoQtd.int32)
        inc gIdx
      grupoNome = linha[8 .. ^1].strip()
      grupoIni = iIdx
      grupoQtd = 0
      continue
    if linha.len == 0 or linha[0] == '#': continue
    let semi = linha.find(';')
    let hash = linha.find('#')
    if semi <= 0 or hash <= semi: continue
    let status = linha[semi + 1 ..< hash].strip()
    if status != "fully-qualified": continue
    let cps = linha[0 ..< semi].strip()
    if ehTomDePele(cps): continue
    let nomeIng = extrairNomeEmoji(linha[hash + 1 .. ^1])
    if nomeIng.len == 0: continue

    let simb = decodificarEmoji(cps)
    let chave = stripFe0f(simb)
    var item = EmojiItem(simbolo: simb, categoria: gIdx.uint8)
    for ie in IdiomaEmoji:
      # Sem tradução (ou em inglês, que não tem arquivo): o nome do próprio emoji-test.txt.
      item.nomes[ie] = nomeIng
      var termos = nomeIng
      if chave in mapas[ie]:
        let a = mapas[ie][chave]
        if a.nome.len > 0: item.nomes[ie] = a.nome
        termos = a.termos & " " & nomeIng
      item.busca[ie] = juntarTokensUnicos(termos)
    result.itens[iIdx] = item
    inc iIdx
    inc grupoQtd

  if grupoNome.len > 0 and grupoQtd > 0:
    result.grupos[gIdx] = EmojiCategoria(
      nomes: nomesCategoria(grupoNome), inicio: grupoIni.int32, quantidade: grupoQtd.int32)

const
  RAW_EMOJI_TEST = staticRead("emoji-test.txt")
  ANOTACOES: array[IdiomaEmoji, string] = [   ## inglês usa os nomes do próprio emoji-test.txt
    staticRead("emoji-pt.txt"), "", staticRead("emoji-es.txt")]
  EMOJI_CONTAGEM = contarEmojiTest(RAW_EMOJI_TEST)
  EMOJI_TABELA = carregarEmojiTest[EMOJI_CONTAGEM.itens, EMOJI_CONTAGEM.grupos](RAW_EMOJI_TEST, ANOTACOES)
  EMOJIS*: array[EMOJI_CONTAGEM.itens, EmojiItem] = EMOJI_TABELA.itens
  CATEGORIAS*: array[EMOJI_CONTAGEM.grupos, EmojiCategoria] = EMOJI_TABELA.grupos

var
  recentesIndices: seq[int]
  recentesCarregados = false
  bufTier1, bufTier0: seq[int]
  idiomaAtual = iePt

proc idiomaEmojis*(): IdiomaEmoji =
  idiomaAtual

proc definirIdiomaEmojis*(idioma: IdiomaEmoji) =
  idiomaAtual = idioma

proc definirIdiomaEmojis*(codigo: string) =
  ## Código do idioma do app ("pt", "en", "es", também "en-us" etc.); outro idioma fica em português.
  let c = codigo.strip().toLowerAscii()
  idiomaAtual = iePt
  for ie in IdiomaEmoji:
    if c.startsWith($ie): idiomaAtual = ie

proc nomeEmoji*(idx: int): string =
  if idx < 0 or idx >= EMOJIS.len: return ""
  EMOJIS[idx].nomes[idiomaAtual]

proc nomeCategoria*(c: EmojiCategoria): string =
  c.nomes[idiomaAtual]

proc nomeCategoria*(catIdx: int): string =
  if catIdx < 0 or catIdx >= CATEGORIAS.len: return ""
  nomeCategoria(CATEGORIAS[catIdx])

proc caminhoRecentes(): string =
  dirDados() / ARQ_RECENTES

proc buscarIndicePorSimbolo*(simbolo: string): int =
  for i in 0 ..< EMOJIS.len:
    if EMOJIS[i].simbolo == simbolo: return i
  -1

proc carregarRecentes*() =
  if recentesCarregados: return
  recentesCarregados = true
  recentesIndices = newSeqOfCap[int](MAX_RECENTES)
  let arq = caminhoRecentes()
  if not fileExists(arq): return
  try:
    for linha in readFile(arq).splitLines():
      let s = linha.strip()
      if s.len == 0: continue
      let idx = buscarIndicePorSimbolo(s)
      if idx >= 0 and idx notin recentesIndices:
        recentesIndices.add idx
        if recentesIndices.len >= MAX_RECENTES: break
  except CatchableError:
    discard

proc salvarRecentes() =
  let arq = caminhoRecentes()
  let tmp = arq & ".tmp"
  try:
    var buf = newStringOfCap(recentesIndices.len * 16)
    for i, idx in recentesIndices:
      if i > 0: buf.add '\n'
      buf.add EMOJIS[idx].simbolo
    writeFile(tmp, buf)
    if fileExists(arq): removeFile(arq)
    moveFile(tmp, arq)
  except CatchableError:
    try:
      if fileExists(tmp): removeFile(tmp)
    except CatchableError: discard

proc recentesEmojis*(): lent seq[int] =
  carregarRecentes()
  recentesIndices

proc registrarUsoEmoji*(idx: int) =
  if idx < 0 or idx >= EMOJIS.len: return
  carregarRecentes()
  let pos = recentesIndices.find(idx)
  if pos == 0: return
  if pos > 0: recentesIndices.delete(pos)
  elif recentesIndices.len >= MAX_RECENTES:
    recentesIndices.setLen(MAX_RECENTES - 1)
  recentesIndices.insert(idx, 0)
  salvarRecentes()

template emojisDaCategoria*(catIdx: int): openArray[EmojiItem] =
  ## Visão sem cópia dos emojis da categoria diretamente de `.rdata`.
  if catIdx >= 0 and catIdx < CATEGORIAS.len:
    let c = CATEGORIAS[catIdx]
    EMOJIS.toOpenArray(c.inicio.int, c.inicio.int + c.quantidade.int - 1)
  else:
    EMOJIS.toOpenArray(0, -1)

proc preencherIndicesCategoria*(catIdx: int, destino: var seq[int]) =
  destino.setLen(0)
  if catIdx < 0 or catIdx >= CATEGORIAS.len: return
  let c = CATEGORIAS[catIdx]
  if c.quantidade <= 0: return
  if destino.capacity < c.quantidade.int:
    destino = newSeqOfCap[int](c.quantidade.int)
  let fim = c.inicio.int + c.quantidade.int
  for i in c.inicio.int ..< fim:
    destino.add i

proc nivelTermo(pal, txt: string): int {.inline.} =
  ## Retorna 2 = palavra exata, 1 = prefixo de palavra, 0 = substring, -1 = ausente.
  result = -1
  var pos = txt.find(pal, 0)
  while pos >= 0:
    let iniOk = pos == 0 or txt[pos - 1] == ' '
    let fimPos = pos + pal.len
    let fimOk = fimPos == txt.len or txt[fimPos] == ' '
    if iniOk and fimOk: return 2
    if iniOk:
      if result < 1: result = 1
    elif result < 0:
      result = 0
    pos = txt.find(pal, pos + 1)

proc distDamerauLimitada(a, txt: string, bIni, bFim, maxD: int): int =
  ## Distância Damerau-Levenshtein limitada em pilha (zero alocações no heap).
  let m = a.len
  let n = bFim - bIni
  if abs(m - n) > maxD or m > 48 or n > 48:
    return maxD + 1
  var prev2, prev, curr: array[49, int]
  for j in 0 .. n: prev[j] = j
  for i in 1 .. m:
    curr[0] = i
    var menorLinha = curr[0]
    for j in 1 .. n:
      let custo = if a[i - 1] == txt[bIni + j - 1]: 0 else: 1
      var v = min(prev[j] + 1, min(curr[j - 1] + 1, prev[j - 1] + custo))
      if i > 1 and j > 1 and a[i - 1] == txt[bIni + j - 2] and a[i - 2] == txt[bIni + j - 1]:
        v = min(v, prev2[j - 2] + 1)
      curr[j] = v
      if v < menorLinha: menorLinha = v
    if menorLinha > maxD: return maxD + 1
    prev2 = prev
    prev = curr
  prev[n]

proc menorDistPalavra(termo, txt: string, maxD: int): int =
  result = maxD + 1
  var p = 0
  while p < txt.len:
    while p < txt.len and txt[p] == ' ': inc p
    if p >= txt.len: break
    let ini = p
    while p < txt.len and txt[p] != ' ': inc p
    let d = distDamerauLimitada(termo, txt, ini, p, maxD)
    if d < result:
      result = d
      if result <= 1: return

proc preencherTermos(q: string, destino: var seq[string]) {.inline.} =
  destino.setLen(0)
  var i = 0
  while i < q.len:
    while i < q.len and q[i] == ' ': inc i
    if i >= q.len: break
    let ini = i
    while i < q.len and q[i] != ' ': inc i
    destino.add q[ini ..< i]

var termosBuscaBuf: seq[string]

proc filtrarEmojis*(consulta: string, destino: var seq[int]) =
  ## Filtra emojis no idioma atual (com o nome em inglês de reserva, sem acento e tolerante a erros de digitação).
  destino.setLen(0)
  let q = normalizarBusca(consulta)
  if q.len == 0: return
  preencherTermos(q, termosBuscaBuf)
  if termosBuscaBuf.len == 0: return

  if destino.capacity < 64: destino = newSeqOfCap[int](256)
  bufTier1.setLen(0)
  bufTier0.setLen(0)

  for i in 0 ..< EMOJIS.len:
    var melhor = 2
    for t in termosBuscaBuf:
      let nv = nivelTermo(t, EMOJIS[i].busca[idiomaAtual])
      if nv < 0:
        melhor = -1
        break
      if nv < melhor: melhor = nv
    if melhor == 2: destino.add i
    elif melhor == 1: bufTier1.add i
    elif melhor == 0: bufTier0.add i

  for i in bufTier1: destino.add i
  for i in bufTier0: destino.add i
  if destino.len > 0: return

  var temLongo = false
  for t in termosBuscaBuf:
    if t.len >= 4:
      temLongo = true
      break
  if not temLongo: return

  bufTier1.setLen(0)
  for i in 0 ..< EMOJIS.len:
    var piorDist = 0
    var bate = true
    for t in termosBuscaBuf:
      if t in EMOJIS[i].busca[idiomaAtual]: continue
      if t.len < 4:
        bate = false
        break
      let maxD = if t.len >= 7: 2 else: 1
      let d = menorDistPalavra(t, EMOJIS[i].busca[idiomaAtual], maxD)
      if d > maxD:
        bate = false
        break
      if d > piorDist: piorDist = d
    if bate:
      if piorDist <= 1: destino.add i
      else: bufTier1.add i

  for i in bufTier1: destino.add i

proc filtrarEmojis*(consulta: string): seq[int] =
  result = newSeqOfCap[int](128)
  filtrarEmojis(consulta, result)
