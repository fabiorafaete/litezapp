## Prévia dos sons nas Configurações (sounds.nim): uma por vez, com limite de tempo. Motor de áudio simulado.
import std/unittest
import sounds

var eventos: seq[string]
tocadorPrevia = proc(caminho: string, volume, limiteSeg: int): bool =
  eventos.add "toca " & $limiteSeg
  true
pararTocadorPrevia = proc() = eventos.add "para"

suite "prévia dos sons":
  setup: eventos = @[]

  test "cada som corta o anterior e leva o limite":
    tocarPrevia(sChamando)
    tocarPrevia(sChamadaFim)
    check eventos == @["para", "toca " & $LIMITE_PREVIA_SEG, "para", "toca " & $LIMITE_PREVIA_SEG]

  test "repetir logo o mesmo som toca de novo (sem cooldown)":
    tocarPrevia(sNovaNaConversa)
    tocarPrevia(sNovaNaConversa)
    check eventos.len == 4

  test "parar cala a prévia":
    tocarPrevia(sChamando)
    pararPrevia()
    check eventos[^1] == "para"
