## Regras e textos do "Compartilhar som do PC" (chamadas.nim). A captura e a mistura são testadas na DLL
## (goneonize/litezapp_somdopc_test.go).
import std/unittest
import chamadas

suite "botão":
  test "só aparece com a ligação conectada e com id":
    check podeSomPc(Chamada(ativa: true, id: "X", fase: faseEmLigacao))
    check not podeSomPc(Chamada(ativa: true, id: "", fase: faseEmLigacao))
    check not podeSomPc(Chamada(ativa: true, id: "X", fase: faseConectando))
    check not podeSomPc(Chamada(ativa: true, id: "X", fase: faseRecebendo))
    check not podeSomPc(Chamada(ativa: false, id: "X", fase: faseEmLigacao))
  test "rótulo alterna":
    check rotuloSomPc(false) == "Compartilhar som do PC"
    check rotuloSomPc(true) == "Parar som do PC"

suite "lista de fontes":
  let todo = FonteSomPc(pid: 0)
  let spotify = FonteSomPc(pid: 10, titulo: "Spotify Premium", exe: "Spotify.exe", tocando: true)
  let semJanela = FonteSomPc(pid: 11, exe: "foobar2000.exe")
  test "todo o som do PC":
    check rotuloFonteSomPc(todo, true, false) == "Todo o som do PC, exceto esta ligação"
    check rotuloFonteSomPc(todo, true, true) == "Todo o som do PC, exceto esta ligação, inclusive a voz do leitor de tela"
    check rotuloFonteSomPc(todo, false, true) ==
      "Todo o som do PC, inclusive esta ligação (este Windows não separa por aplicativo)"
  test "aplicativos":
    check rotuloFonteSomPc(spotify, true, false) == "Spotify Premium, Spotify.exe, tocando som"
    check rotuloFonteSomPc(semJanela, true, false) == "foobar2000.exe"
    check nomeFonteSomPc(semJanela) == "foobar2000"
  test "quem toca vem primeiro, depois por nome":
    var v = @[FonteSomPc(pid: 1, titulo: "bloco de notas"), FonteSomPc(pid: 2, titulo: "Chrome", tocando: true),
              FonteSomPc(pid: 3, titulo: "Arquivo"), FonteSomPc(pid: 4, titulo: "VLC", tocando: true)]
    ordenarFontesSomPc(v)
    check v[0].pid == 2 and v[1].pid == 4 and v[2].pid == 3 and v[3].pid == 1

suite "falas":
  test "início e fim":
    check textoSomPcIniciado(FonteSomPc(pid: 0), false) == "Compartilhando todo o som do PC."
    check textoSomPcIniciado(FonteSomPc(pid: 7, titulo: "VLC"), false) == "Compartilhando o som de VLC."
    check textoSomPcIniciado(FonteSomPc(pid: 7, titulo: "VLC"), true) == "Compartilhando o som do PC. " & TEXTO_SOM_PC_GERAL
    check textoSomPcFonteFechou(FonteSomPc(pid: 7, exe: "vlc.exe")) ==
      "vlc foi fechado. O som do PC parou de ser compartilhado."
