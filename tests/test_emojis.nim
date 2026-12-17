## Emojis nos três idiomas do app: nome falado, busca e categorias seguem o idioma escolhido.
import std/unittest
import ../src/utils/emojis

proc idx(simbolo: string): int =
  ## Aceita o emoji com ou sem o seletor de variação (FE0F), que alguns têm na tabela (ex.: ⏸️).
  result = buscarIndicePorSimbolo(simbolo)
  if result < 0: result = buscarIndicePorSimbolo(simbolo & "\xEF\xB8\x8F")
  doAssert result >= 0, "emoji não encontrado: " & simbolo

proc achou(consulta, simbolo: string): bool =
  idx(simbolo) in filtrarEmojis(consulta)

suite "emojis por idioma":
  teardown: definirIdiomaEmojis("pt")

  test "nome falado no idioma do app":
    let bola = idx("⚽")
    definirIdiomaEmojis("pt")
    check nomeEmoji(bola) == "bola de futebol"
    definirIdiomaEmojis("en")
    check nomeEmoji(bola) == "soccer ball"
    definirIdiomaEmojis("es")
    check nomeEmoji(bola) == "balón de fútbol"

  test "código com país e idioma desconhecido":
    definirIdiomaEmojis("es-MX")
    check idiomaEmojis() == ieEs
    definirIdiomaEmojis("en-us")
    check idiomaEmojis() == ieEn
    definirIdiomaEmojis("fr")
    check idiomaEmojis() == iePt

  test "nenhum nome trocado (Lari georgiano em ⚽ ⚾ ⏸ e outros)":
    definirIdiomaEmojis("pt")
    for s in ["⚽", "⚾", "⏸", "⏹", "⏺", "➕", "➖", "➗", "➰", "➿"]:
      check nomeEmoji(idx(s)) != "Lari georgiano"
    check nomeEmoji(idx("➕")) == "símbolo de adição"

  test "busca em cada idioma, sem acento e com o inglês de reserva":
    definirIdiomaEmojis("pt")
    check achou("futebol", "⚽")
    check achou("risada", "😂")
    definirIdiomaEmojis("es")
    check achou("futbol", "⚽")
    check achou("jaja", "😂")
    check achou("me gusta", "👍")
    check achou("soccer", "⚽")
    definirIdiomaEmojis("en")
    check achou("soccer", "⚽")

  test "categorias traduzidas":
    for ie, esperado in [iePt: "Smileys e emoções", ieEn: "Smileys & Emotion", ieEs: "Emoticonos y emociones"]:
      definirIdiomaEmojis($ie)
      check nomeCategoria(0) == esperado

  test "todo emoji tem nome em todos os idiomas":
    for e in EMOJIS:
      for ie in IdiomaEmoji:
        check e.nomes[ie].len > 0
