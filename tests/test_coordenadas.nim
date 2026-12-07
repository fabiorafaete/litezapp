## Enviar localização: leitura de coordenadas digitadas e de links de mapa.
import std/[unittest, math]
import coordenadas

proc le(s: string): (bool, float, float) =
  var a, b: float
  let ok = lerCoordenadas(s, a, b)
  (ok, a, b)

proc perto(a, b: float): bool = abs(a - b) < 1e-6

suite "coordenadas":
  test "digitadas":
    for s in ["-23.5505, -46.6333", "-23.5505,-46.6333", "-23.5505 -46.6333", "-23,5505; -46,6333",
              "-23,5505, -46,6333"]:
      let (ok, a, b) = le(s)
      check ok
      check perto(a, -23.5505) and perto(b, -46.6333)

  test "links de mapa":
    for s in ["https://www.google.com/maps/@-23.5505,-46.6333,15z",
              "https://www.google.com/maps/place/Pra%C3%A7a/@-23.5505,-46.6333,17z/data=x",
              "https://maps.google.com/?q=-23.5505,-46.6333",
              "https://www.google.com/maps/search/?api=1&query=-23.5505%2C-46.6333",
              "https://maps.apple.com/?ll=-23.5505,-46.6333&q=Casa",
              "https://www.openstreetmap.org/#map=16/-23.5505/-46.6333"]:
      let (ok, a, b) = le(s)
      check ok
      check perto(a, -23.5505) and perto(b, -46.6333)

  test "inválidas":
    for s in ["", "abc", "100, 50", "-23.5", "0, 0", "1, 2, 3", "https://maps.app.goo.gl/abcdef"]:
      check not le(s)[0]

  test "texto para ler":
    check textoCoordenadas(-23.5505, -46.6333) == "-23.550500, -46.633300"
