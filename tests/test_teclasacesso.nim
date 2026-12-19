## Teclas de acesso: marcação, fala e distribuição sem letra repetida.
import std/unittest
import teclasacesso

suite "teclas de acesso":
  test "marca e desmarca":
    check comTecla("Enviar", "V") == "En&viar"
    check comTecla("Novo status", "S") == "Novo &status"   # começo de palavra primeiro
    check comTecla("Ligar", "XG") == "Li&gar"
    check comTecla("Ligar", "X") == "Ligar"
    check semTecla("En&viar") == "Enviar"
    check teclaDoRotulo("En&viar") == 'V'

  test "o & de um nome é texto":
    check comTecla("Tom & Jerry", "J") == "Tom && &Jerry"
    check semTecla("Tom && &Jerry") == "Tom & Jerry"
    check semTecla("Tom & Jerry") == "Tom & Jerry"
    check teclaDoRotulo(escaparTecla("R&D")) == '\0'

  test "rótulo com acento e com atalho":
    check teclaDoRotulo(distribuirTeclas(["Ícone"])[0]) == 'C'
    let m = distribuirTeclas(["Apagar\tDelete", "Ver\tA"])
    check m == @["&Apagar\tDelete", "&Ver\tA"]

  test "sem repetir, respeitando reservadas e explícitas":
    let r = distribuirTeclas(["Copiar", "Cortar", "Co&lar", "Cancelar"], {'C'})
    var vistas: set[char]
    for x in r:
      let c = teclaDoRotulo(x)
      check c != '\0' and c != 'C' and c notin vistas
      vistas.incl c
    check r[2] == "Co&lar"
