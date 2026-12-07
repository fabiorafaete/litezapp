## Figurinhas com som: regra do menu e patch do servidor igual ao espelho em wppconnect-server/src.
import std/[unittest, os, strutils]
import msgacoes, msgmenu, patchfigurinha

suite "figurinhas com som":
  test "figurinha tem Tocar som; texto comum não":
    for t in ["Figurinha", "Figurinha com som", "Figurinha com som: gato rindo", "Figurinha: gato"]:
      let m = MsgUi(id: "m1", remetente: "Ana", texto: t)
      check msgEhFigurinha(m)
      check amTocarFigurinha in acoesDisponiveis(@[m], false)
      check amFavoritarFigurinha in acoesDisponiveis(@[m], false)
    let txt = MsgUi(id: "m2", remetente: "Ana", texto: "Figurinhas novas no grupo")
    check not msgEhFigurinha(txt)
    check amTocarFigurinha notin acoesDisponiveis(@[txt], false)
    check not msgEhFigurinha(MsgUi(id: "", chave: "local", texto: "Figurinha"))

  test "patch do servidor igual ao espelho e com a marca":
    check MARCA_FIGURINHA in PATCH_FIGURINHA_TS
    for (rota, handler) in ROTAS_FIGURINHA:
      check handler in PATCH_FIGURINHA_CTRL_TS
    check ROTAS_FIGURINHA.len == 4
    let espelho = currentSourcePath().parentDir / ".." / "wppconnect-server" / "src" / "lzFigurinha.ts"
    check readFile(espelho).replace("\r\n", "\n").strip() == PATCH_FIGURINHA_TS.replace("\r\n", "\n").strip()
