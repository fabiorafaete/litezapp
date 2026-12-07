## Canais: menu das atualizações (só leitura), menu do canal e patch do servidor igual ao espelho.
import std/[unittest, os, strutils]
import msgacoes, msgmenu, convregras, convmenu, patchcanais

suite "canais":
  test "atualização de canal: reagir, encaminhar e ver reações; sem responder, editar, fixar ou apagar":
    let m = MsgUi(id: "false_120363@newsletter_7324", remetente: "Canal", texto: "Notícia do dia")
    let acoes = acoesDisponiveis(@[m], false, canal = true)
    check amReagir in acoes
    check amEncaminhar in acoes
    check amReacoesCanal in acoes
    check amCopiar in acoes
    for proibida in [amResponder, amResponderPrivado, amEditar, amFixar, amApagar, amDenunciar, amDados]:
      check proibida notin acoes
    check amReacoesCanal notin acoesDisponiveis(@[m], false)     # conversa comum não tem

  test "menu do canal: informações, silenciar e deixar de seguir":
    let info = ConversaInfo(id: "120363@newsletter", nome: "Canal", canal: true)
    check acoesDaConversa(info) == @[acInfoCanal, acSilenciar, acDeixarDeSeguir]
    let contato = ConversaInfo(id: "5511@c.us", nome: "Ana")
    check acInfoCanal notin acoesDaConversa(contato)

  test "patch do servidor igual ao espelho e com a marca":
    check MARCA_CANAL in PATCH_CANAL_TS
    for (rota, handler) in ROTAS_CANAL:
      check handler in PATCH_CANAL_CTRL_TS
    check ROTAS_CANAL.len == 9
    let espelho = currentSourcePath().parentDir / ".." / "wppconnect-server" / "src" / "lzCanal.ts"
    check readFile(espelho).replace("\r\n", "\n").strip() == PATCH_CANAL_TS.replace("\r\n", "\n").strip()
