## Modificador de voz: efeitos aplicados no PCM da gravação (mono, int16, 48 kHz) antes de virar Opus.
## Só cálculo, sem Win32 nem áudio: dá para testar sozinho (tests/test_efeitosvoz.nim).
## Mudança de tom sem mudar a duração = esticar o tempo (WSOLA) e reamostrar de volta.
import std/math

type
  EfeitoVoz* = enum
    evNenhum, evGrave, evAgudo, evEsquilo, evMonstro, evRobo, evEco, evRadio

const
  TAXA_VOZ* = 48000

proc rotuloEfeito*(e: EfeitoVoz): string =
  ## Nome lido pelo leitor de tela na lista de efeitos (nome + o que ele faz).
  case e
  of evNenhum: "Sem efeito, voz normal"
  of evGrave: "Grave, voz mais grossa"
  of evAgudo: "Agudo, voz mais fina"
  of evEsquilo: "Esquilo, bem fina e engraçada"
  of evMonstro: "Monstro, bem grossa e assustadora"
  of evRobo: "Robô, voz metálica"
  of evEco: "Eco, como numa caverna"
  of evRadio: "Rádio antigo, chiado e abafado"

proc nomeCurtoEfeito*(e: EfeitoVoz): string =
  case e
  of evNenhum: "sem efeito"
  of evGrave: "grave"
  of evAgudo: "agudo"
  of evEsquilo: "esquilo"
  of evMonstro: "monstro"
  of evRobo: "robô"
  of evEco: "eco"
  of evRadio: "rádio antigo"

proc paraInt16(x: seq[float32]): seq[int16] =
  ## Normaliza só se passar do limite (evita estourar), e converte.
  var pico = 0.0'f32
  for v in x: pico = max(pico, abs(v))
  let g = if pico > 32000.0'f32: 32000.0'f32 / pico else: 1.0'f32
  result = newSeq[int16](x.len)
  for i, v in x: result[i] = int16(clamp(v * g, -32768.0'f32, 32767.0'f32))

proc paraFloat(x: seq[int16]): seq[float32] =
  result = newSeq[float32](x.len)
  for i, v in x: result[i] = v.float32

proc esticarTempo*(x: seq[float32], fator: float): seq[float32] =
  ## WSOLA: a saída fica `fator` vezes mais longa, com o mesmo tom.
  const
    JAN = 1536            # 32 ms a 48 kHz
    HS = JAN div 2        # passo de síntese (50% de sobreposição, janela de Hann)
    BUSCA = 384           # ±8 ms procurando o encaixe mais parecido
    PASSO = 4             # compara 1 a cada 4 amostras (rápido e bom o bastante para voz)
  let n = x.len
  if n < JAN * 4 or fator <= 0.0:
    return x
  var hann = newSeq[float32](JAN)
  for i in 0 ..< JAN: hann[i] = float32(0.5 * (1.0 - cos(2.0 * PI * i.float / JAN.float)))
  let ha = HS.float / fator           # passo de análise na entrada
  result = newSeq[float32](int(n.float * fator) + JAN * 2)
  var anterior = 0
  var k = 0
  var fim = 0
  while true:
    let alvo = int(k.float * ha + 0.5)
    var pos = 0
    if k > 0:
      let natural = anterior + HS
      if natural + HS > n: break
      let lo = max(0, alvo - BUSCA)
      let hi = min(n - JAN, alvo + BUSCA)
      if lo > hi: break
      var melhor = Inf
      pos = lo
      var c = lo
      while c <= hi:
        var d = 0.0
        var i = 0
        while i < HS:
          d += abs(x[natural + i] - x[c + i]).float
          i += PASSO
        if d < melhor:
          melhor = d
          pos = c
        c += 2
    let o = k * HS
    if o + JAN > result.len: break
    for i in 0 ..< JAN:
      let w = if k == 0 and i < HS: 1.0'f32 else: hann[i]
      result[o + i] += w * x[pos + i]
    fim = o + JAN
    anterior = pos
    inc k
    if alvo >= n - JAN: break
  result.setLen(fim)

proc reamostrar(x: seq[float32], passo: float, tamanho: int): seq[float32] =
  ## Lê `x` andando `passo` amostras por vez (interpolação linear) até ter `tamanho` amostras.
  result = newSeq[float32](tamanho)
  for i in 0 ..< tamanho:
    let p = i.float * passo
    let j = int(p)
    if j + 1 >= x.len:
      if j < x.len: result[i] = x[j]
      continue
    let f = float32(p - j.float)
    result[i] = x[j] * (1.0'f32 - f) + x[j + 1] * f

proc mudarTom*(x: seq[float32], fator: float): seq[float32] =
  ## fator > 1 = mais agudo; < 1 = mais grave. A duração continua a mesma.
  if x.len == 0 or fator == 1.0: return x
  let esticado = esticarTempo(x, fator)
  reamostrar(esticado, fator, x.len)

proc robo(x: seq[float32]): seq[float32] =
  ## Modulação em anel: multiplica a voz por um tom grave constante (som metálico de robô).
  result = newSeq[float32](x.len)
  let w = 2.0 * PI * 55.0 / TAXA_VOZ.float
  for i, v in x: result[i] = v * float32(sin(w * i.float)) * 1.4'f32

proc eco(x: seq[float32]): seq[float32] =
  ## Repetições a cada 220 ms, cada uma mais baixa; a cauda do eco entra no fim do áudio.
  let atraso = TAXA_VOZ * 22 div 100
  result = newSeq[float32](x.len + atraso * 4)
  for i, v in x: result[i] = v
  for i in atraso ..< result.len:
    result[i] += result[i - atraso] * 0.45'f32

proc radio(x: seq[float32]): seq[float32] =
  ## Faixa de telefone (corta graves e agudos) com leve distorção e um chiado bem baixo.
  result = newSeq[float32](x.len)
  let aPb = float32(exp(-2.0 * PI * 300.0 / TAXA_VOZ.float))    # passa-alta ~300 Hz
  let aPa = float32(exp(-2.0 * PI * 3000.0 / TAXA_VOZ.float))   # passa-baixa ~3 kHz
  var hpX, hpY, lp1, lp2 = 0.0'f32
  var semente = 12345'u32
  for i, v in x:
    let hp = aPb * (hpY + v - hpX)
    hpX = v
    hpY = hp
    lp1 = (1.0'f32 - aPa) * hp + aPa * lp1
    lp2 = (1.0'f32 - aPa) * lp1 + aPa * lp2
    let s = lp2 / 32768.0'f32 * 3.0'f32
    let dist = s / (1.0'f32 + abs(s))                            # saturação suave
    semente = semente * 1103515245'u32 + 12345'u32
    let chiado = (float32((semente shr 16) and 0x7FFF) / 32767.0'f32 - 0.5'f32) * 0.02'f32
    result[i] = (dist + chiado) * 26000.0'f32

proc aplicarEfeitoVoz*(pcm: seq[int16], efeito: EfeitoVoz): seq[int16] =
  ## Devolve um novo PCM (mono, 48 kHz) com o efeito. evNenhum devolve uma cópia igual.
  if efeito == evNenhum or pcm.len == 0: return pcm
  let x = paraFloat(pcm)
  let y = case efeito
    of evGrave: mudarTom(x, 0.78)
    of evAgudo: mudarTom(x, 1.3)
    of evEsquilo: mudarTom(x, 1.75)
    of evMonstro: mudarTom(x, 0.6)
    of evRobo: robo(x)
    of evEco: eco(x)
    of evRadio: radio(x)
    of evNenhum: x
  paraInt16(y)
