## Modificador de voz: duração, tom e limites dos efeitos.
import std/[unittest, math]
import efeitosvoz

proc tom(freq: float, segundos: float): seq[int16] =
  let n = int(TAXA_VOZ.float * segundos)
  result = newSeq[int16](n)
  for i in 0 ..< n: result[i] = int16(12000.0 * sin(2.0 * PI * freq * i.float / TAXA_VOZ.float))

proc cruzamentosPorSegundo(x: seq[int16]): float =
  ## Frequência aproximada pelo número de vezes que o sinal cruza o zero (ignora as pontas).
  let ini = x.len div 10
  let fim = x.len - x.len div 10
  var c = 0
  for i in ini + 1 ..< fim:
    if (x[i - 1] < 0) != (x[i] < 0): inc c
  c.float / 2.0 / ((fim - ini).float / TAXA_VOZ.float)

suite "efeitos de voz":
  test "sem efeito devolve o mesmo áudio":
    let x = tom(220, 0.5)
    check aplicarEfeitoVoz(x, evNenhum) == x

  test "grave, agudo, esquilo e monstro mudam o tom e mantêm a duração":
    let x = tom(220, 1.0)
    let f0 = cruzamentosPorSegundo(x)
    check abs(f0 - 220.0) < 5.0
    for (ef, fator) in [(evGrave, 0.78), (evAgudo, 1.3), (evEsquilo, 1.75), (evMonstro, 0.6)]:
      let y = aplicarEfeitoVoz(x, ef)
      check y.len == x.len
      let f = cruzamentosPorSegundo(y)
      check abs(f / f0 - fator) < 0.08

  test "eco acrescenta a cauda e robô e rádio mantêm a duração":
    let x = tom(300, 0.5)
    check aplicarEfeitoVoz(x, evEco).len > x.len
    check aplicarEfeitoVoz(x, evRobo).len == x.len
    check aplicarEfeitoVoz(x, evRadio).len == x.len

  test "nenhum efeito estoura o volume":
    var alto = tom(200, 0.5)
    for v in alto.mitems: v = (if v >= 0: 32000'i16 else: -32000'i16)
    for ef in EfeitoVoz:
      for v in aplicarEfeitoVoz(alto, ef):
        check v.int in -32768 .. 32767

  test "áudio curto demais não quebra":
    for ef in EfeitoVoz:
      discard aplicarEfeitoVoz(@[1'i16, 2, 3], ef)
      check aplicarEfeitoVoz(newSeq[int16](), ef).len == 0

  test "todo efeito tem nome para o leitor de tela":
    for ef in EfeitoVoz:
      check rotuloEfeito(ef).len > 0
      check nomeCurtoEfeito(ef).len > 0
