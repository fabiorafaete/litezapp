## Gerador QR Code puro em Nim (ISO/IEC 18004, modo Byte, ECC L, versões 1..20)
## Produz BMP 24-bit em memória (1 px/módulo + quiet zone) para exibição nítida no GDI+.

const
  ECC_CODEWORDS_PER_BLOCK_L = [
    0, 7, 10, 15, 20, 26, 18, 20, 24, 30, 18,
    20, 24, 26, 30, 22, 24, 28, 30, 28, 28
  ]
  NUM_ERROR_CORRECTION_BLOCKS_L = [
    0, 1, 1, 1, 1, 1, 2, 2, 2, 2, 4,
    4, 4, 4, 4, 6, 6, 6, 6, 7, 8
  ]

proc getNumRawDataModules(ver: int): int =
  result = (16 * ver + 128) * ver + 64
  if ver >= 2:
    let numAlign = ver div 7 + 2
    result -= (25 * numAlign - 10) * numAlign - 55
    if ver >= 7:
      result -= 36

proc getNumDataCodewords(ver: int): int =
  (getNumRawDataModules(ver) div 8) - ECC_CODEWORDS_PER_BLOCK_L[ver] * NUM_ERROR_CORRECTION_BLOCKS_L[ver]

proc reedSolomonComputeDivisor(degree: int): seq[byte] =
  result = newSeq[byte](degree)
  result[degree - 1] = 1
  var root = 1
  for i in 0 ..< degree:
    for j in 0 ..< degree:
      var val = int(result[j])
      # Multiply by root in GF(2^8) with poly 0x11D
      var prod = 0
      for b in countdown(7, 0):
        prod = (prod shl 1) xor ((prod shr 7) * 0x11D)
        if ((root shr b) and 1) != 0:
          prod = prod xor val
      val = prod
      if j + 1 < degree:
        val = val xor int(result[j + 1])
      result[j] = byte(val)
    root = (root shl 1) xor ((root shr 7) * 0x11D)

proc gfMul(x, y: int): int =
  var z = 0
  for i in countdown(7, 0):
    z = (z shl 1) xor ((z shr 7) * 0x11D)
    if ((y shr i) and 1) != 0:
      z = z xor x
  z

proc reedSolomonComputeRemainder(data, divisor: openArray[byte]): seq[byte] =
  result = newSeq[byte](divisor.len)
  for b in data:
    let factor = int(b) xor int(result[0])
    for j in 0 ..< divisor.len - 1:
      result[j] = result[j + 1]
    result[divisor.len - 1] = 0
    for j in 0 ..< divisor.len:
      result[j] = byte(int(result[j]) xor gfMul(int(divisor[j]), factor))

proc appendBits(bb: var seq[byte], bitLen: var int, val, len: int) =
  for i in countdown(len - 1, 0):
    if (bitLen and 7) == 0:
      bb.add 0'u8
    if ((val shr i) and 1) != 0:
      bb[bitLen shr 3] = byte(int(bb[bitLen shr 3]) or (1 shl (7 - (bitLen and 7))))
    inc bitLen

proc getBit(x, i: int): bool {.inline.} = ((x shr i) and 1) != 0

type
  QrMatrix* = object
    size*: int
    modules*: seq[bool]
    isFunc*: seq[bool]

proc initQrMatrix(ver: int): QrMatrix =
  let sz = ver * 4 + 17
  QrMatrix(size: sz, modules: newSeq[bool](sz * sz), isFunc: newSeq[bool](sz * sz))

proc setFuncModule(m: var QrMatrix, x, y: int, isDark: bool) =
  let idx = y * m.size + x
  m.modules[idx] = isDark
  m.isFunc[idx] = true

proc modAt*(m: QrMatrix, x, y: int): bool {.inline.} =
  m.modules[y * m.size + x]

proc drawFinderPattern(m: var QrMatrix, x, y: int) =
  for dy in -4 .. 4:
    for dx in -4 .. 4:
      let dist = max(abs(dx), abs(dy))
      let xx = x + dx
      let yy = y + dy
      if xx in 0 ..< m.size and yy in 0 ..< m.size:
        m.setFuncModule(xx, yy, dist != 2 and dist != 4)

proc drawAlignmentPattern(m: var QrMatrix, x, y: int) =
  for dy in -2 .. 2:
    for dx in -2 .. 2:
      m.setFuncModule(x + dx, y + dy, max(abs(dx), abs(dy)) != 1)

proc getAlignmentPatternPositions(ver: int): seq[int] =
  if ver == 1: return @[]
  let numAlign = ver div 7 + 2
  let step = if ver == 32: 26 else: ((ver * 4 + numAlign * 2 + 1) div (numAlign * 2 - 2)) * 2
  result = newSeq[int](numAlign)
  result[0] = 6
  var pos = ver * 4 + 10
  for i in countdown(numAlign - 1, 1):
    result[i] = pos
    pos -= step

proc drawFunctionPatterns(m: var QrMatrix, ver: int) =
  for i in 0 ..< m.size:
    m.setFuncModule(6, i, i mod 2 == 0)
    m.setFuncModule(i, 6, i mod 2 == 0)
  m.drawFinderPattern(3, 3)
  m.drawFinderPattern(m.size - 4, 3)
  m.drawFinderPattern(3, m.size - 4)
  let alignPatPos = getAlignmentPatternPositions(ver)
  let numAlign = alignPatPos.len
  for i in 0 ..< numAlign:
    for j in 0 ..< numAlign:
      if not ((i == 0 and j == 0) or (i == 0 and j == numAlign - 1) or (i == numAlign - 1 and j == 0)):
        m.drawAlignmentPattern(alignPatPos[i], alignPatPos[j])
  if ver >= 7:
    var rem = ver
    for _ in 0 ..< 12:
      rem = (rem shl 1) xor ((rem shr 11) * 0x1F25)
    let bits = (ver shl 12) or rem
    for i in 0 ..< 18:
      let bit = getBit(bits, i)
      let a = m.size - 11 + i mod 3
      let b = i div 3
      m.setFuncModule(a, b, bit)
      m.setFuncModule(b, a, bit)
  m.setFuncModule(8, m.size - 8, true)

proc drawFormatBits(m: var QrMatrix, mask: int) =
  # ECC L format indicator = 1
  let data = (1 shl 3) or mask
  var rem = data
  for _ in 0 ..< 10:
    rem = (rem shl 1) xor ((rem shr 9) * 0x537)
  let bits = ((data shl 10) or rem) xor 0x5412
  for i in 0 .. 5:
    m.setFuncModule(8, i, getBit(bits, i))
  m.setFuncModule(8, 7, getBit(bits, 6))
  m.setFuncModule(8, 8, getBit(bits, 7))
  m.setFuncModule(7, 8, getBit(bits, 8))
  for i in 9 ..< 15:
    m.setFuncModule(14 - i, 8, getBit(bits, i))
  for i in 0 ..< 8:
    m.setFuncModule(m.size - 1 - i, 8, getBit(bits, i))
  for i in 8 ..< 15:
    m.setFuncModule(8, m.size - 15 + i, getBit(bits, i))

proc drawCodewords(m: var QrMatrix, allCodewords: openArray[byte]) =
  var i = 0
  var right = m.size - 1
  while right >= 1:
    if right == 6:
      right = 5
    for vert in 0 ..< m.size:
      for j in 0 .. 1:
        let x = right - j
        let upward = ((right + 1) and 2) == 0
        let y = if upward: m.size - 1 - vert else: vert
        if not m.isFunc[y * m.size + x] and i < allCodewords.len * 8:
          m.modules[y * m.size + x] = getBit(int(allCodewords[i shr 3]), 7 - (i and 7))
          inc i
    right -= 2

proc applyMask(m: var QrMatrix, mask: int) =
  for y in 0 ..< m.size:
    for x in 0 ..< m.size:
      if m.isFunc[y * m.size + x]: continue
      let inv = case mask
        of 0: (x + y) mod 2 == 0
        of 1: y mod 2 == 0
        of 2: x mod 3 == 0
        of 3: (x + y) mod 3 == 0
        of 4: (x div 3 + y div 2) mod 2 == 0
        of 5: (x * y) mod 2 + (x * y) mod 3 == 0
        of 6: ((x * y) mod 2 + (x * y) mod 3) mod 2 == 0
        else: ((x + y) mod 2 + (x * y) mod 3) mod 2 == 0
      if inv:
        let idx = y * m.size + x
        m.modules[idx] = not m.modules[idx]

proc finderPenaltyCountPatterns(runHistory: openArray[int], size: int): int =
  let n = runHistory[1]
  let core = n > 0 and runHistory[2] == n and runHistory[3] == n * 3 and
             runHistory[4] == n and runHistory[5] == n
  result = 0
  if core and runHistory[0] >= n * 4 and runHistory[6] >= n: inc result
  if core and runHistory[6] >= n * 4 and runHistory[0] >= n: inc result

proc finderPenaltyTerminateAndCount(currentRunColor: bool, currentRunLength: int,
                                    runHistory: var array[7, int], size: int): int =
  var lenRun = currentRunLength
  if currentRunColor:
    for i in countdown(6, 1): runHistory[i] = runHistory[i - 1]
    runHistory[0] = lenRun
    lenRun = 0
  for i in countdown(6, 1): runHistory[i] = runHistory[i - 1]
  runHistory[0] = lenRun
  finderPenaltyCountPatterns(runHistory, size)

proc getPenaltyScore(m: QrMatrix): int =
  result = 0
  for y in 0 ..< m.size:
    var runColor = false
    var runX = 0
    var runHistory: array[7, int]
    for x in 0 ..< m.size:
      if m.modAt(x, y) == runColor:
        inc runX
        if runX == 5: result += 3
        elif runX > 5: inc result
      else:
        for i in countdown(6, 1): runHistory[i] = runHistory[i - 1]
        runHistory[0] = runX
        if not runColor:
          result += finderPenaltyCountPatterns(runHistory, m.size) * 40
        runColor = m.modAt(x, y)
        runX = 1
    result += finderPenaltyTerminateAndCount(runColor, runX, runHistory, m.size) * 40

  for x in 0 ..< m.size:
    var runColor = false
    var runY = 0
    var runHistory: array[7, int]
    for y in 0 ..< m.size:
      if m.modAt(x, y) == runColor:
        inc runY
        if runY == 5: result += 3
        elif runY > 5: inc result
      else:
        for i in countdown(6, 1): runHistory[i] = runHistory[i - 1]
        runHistory[0] = runY
        if not runColor:
          result += finderPenaltyCountPatterns(runHistory, m.size) * 40
        runColor = m.modAt(x, y)
        runY = 1
    result += finderPenaltyTerminateAndCount(runColor, runY, runHistory, m.size) * 40

  for y in 0 ..< m.size - 1:
    for x in 0 ..< m.size - 1:
      let c = m.modAt(x, y)
      if c == m.modAt(x + 1, y) and c == m.modAt(x, y + 1) and c == m.modAt(x + 1, y + 1):
        result += 3

  var dark = 0
  for v in m.modules:
    if v: inc dark
  let total = m.size * m.size
  let k = (abs(dark * 20 - total * 10) + total - 1) div total - 1
  if k > 0: result += k * 10

proc encodeQrL*(text: string): QrMatrix =
  ## Codifica `text` em modo Byte com correção ECC L (versões 1..20).
  var ver = 0
  for v in 1 .. 20:
    let ccBits = if v <= 9: 8 else: 16
    let dataBits = 4 + ccBits + text.len * 8
    if dataBits <= getNumDataCodewords(v) * 8:
      ver = v
      break
  if ver == 0:
    raise newException(ValueError, "Texto excede limite do QR Code (v20 ECC L).")

  var bb: seq[byte]
  var bitLen = 0
  let ccBits = if ver <= 9: 8 else: 16
  appendBits(bb, bitLen, 0b0100, 4)   # Byte mode
  appendBits(bb, bitLen, text.len, ccBits)
  for ch in text:
    appendBits(bb, bitLen, ord(ch), 8)

  let dataCapBits = getNumDataCodewords(ver) * 8
  appendBits(bb, bitLen, 0, min(4, dataCapBits - bitLen))
  while (bitLen and 7) != 0:
    appendBits(bb, bitLen, 0, 1)
  var padByte = 0xEC
  while bitLen < dataCapBits:
    appendBits(bb, bitLen, padByte, 8)
    padByte = padByte xor (0xEC xor 0x11)

  # Divide em blocos ECC L e intercala
  let numBlocks = NUM_ERROR_CORRECTION_BLOCKS_L[ver]
  let blockEccLen = ECC_CODEWORDS_PER_BLOCK_L[ver]
  let rawCodewords = getNumRawDataModules(ver) div 8
  let numShortBlocks = numBlocks - (rawCodewords mod numBlocks)
  let shortBlockLen = rawCodewords div numBlocks
  let rsDiv = reedSolomonComputeDivisor(blockEccLen)

  var blocks = newSeq[seq[byte]](numBlocks)
  var k = 0
  for i in 0 ..< numBlocks:
    let datLen = shortBlockLen - blockEccLen + (if i < numShortBlocks: 0 else: 1)
    let dat = bb[k ..< k + datLen]
    k += datLen
    let ecc = reedSolomonComputeRemainder(dat, rsDiv)
    blocks[i] = dat & ecc

  var allCodewords: seq[byte]
  let maxDataLen = shortBlockLen - blockEccLen + (if numShortBlocks < numBlocks: 1 else: 0)
  for i in 0 ..< maxDataLen:
    for j in 0 ..< numBlocks:
      let datLenJ = shortBlockLen - blockEccLen + (if j < numShortBlocks: 0 else: 1)
      if i < datLenJ:
        allCodewords.add blocks[j][i]
  for i in 0 ..< blockEccLen:
    for j in 0 ..< numBlocks:
      let datLenJ = shortBlockLen - blockEccLen + (if j < numShortBlocks: 0 else: 1)
      allCodewords.add blocks[j][datLenJ + i]

  var m = initQrMatrix(ver)
  m.drawFunctionPatterns(ver)
  m.drawFormatBits(0)   # reserva os bits de formato em isFunc antes de gravar os codewords
  m.drawCodewords(allCodewords)

  var bestMask = 0
  var minPenalty = high(int)
  for mask in 0 .. 7:
    m.applyMask(mask)
    m.drawFormatBits(mask)
    let p = m.getPenaltyScore()
    if p < minPenalty:
      minPenalty = p
      bestMask = mask
    m.applyMask(mask)
  m.applyMask(bestMask)
  m.drawFormatBits(bestMask)
  m

proc qrParaBmpBytes*(text: string, border: int = 4): string =
  ## Gera imagem BMP 24-bit (1 px/módulo + quiet zone) compatível com GDI+ (definirQrPng).
  let q = encodeQrL(text)
  let w = q.size + border * 2
  let h = w
  let rowBytes = ((w * 3 + 3) div 4) * 4
  let imgSize = rowBytes * h
  let fileSize = 54 + imgSize
  result = newString(fileSize)

  template putU16(off: int, v: uint16) =
    result[off] = char(v and 0xFF)
    result[off + 1] = char((v shr 8) and 0xFF)
  template putU32(off: int, v: uint32) =
    result[off] = char(v and 0xFF)
    result[off + 1] = char((v shr 8) and 0xFF)
    result[off + 2] = char((v shr 16) and 0xFF)
    result[off + 3] = char((v shr 24) and 0xFF)

  # BITMAPFILEHEADER (14 bytes)
  result[0] = 'B'; result[1] = 'M'
  putU32(2, uint32(fileSize))
  putU32(10, 54'u32)
  # BITMAPINFOHEADER (40 bytes)
  putU32(14, 40'u32)
  putU32(18, uint32(w))
  putU32(22, uint32(h))
  putU16(26, 1'u16)
  putU16(28, 24'u16)
  putU32(34, uint32(imgSize))

  # BMP armazena linhas de baixo para cima
  for y in 0 ..< h:
    let srcY = h - 1 - y
    let rowOff = 54 + y * rowBytes
    for x in 0 ..< w:
      let qx = x - border
      let qy = srcY - border
      let dark = qx in 0 ..< q.size and qy in 0 ..< q.size and q.modAt(qx, qy)
      let c = if dark: '\x00' else: '\xFF'
      let p = rowOff + x * 3
      result[p] = c
      result[p + 1] = c
      result[p + 2] = c
