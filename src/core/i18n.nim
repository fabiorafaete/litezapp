## Textos da interface em português, inglês e espanhol.
## O idioma vem de config.cfg (aba Geral). Nomes de protocolo, ids e rotas não passam por aqui.
import std/times
import config

proc t*(pt, en, es: string): string {.inline.} =
  ## Lê só o inteiro `idiomaUi`, para poder ser chamada também na thread do WhatsApp.
  case idiomaUi
  of idEn.ord: en
  of idEs.ord: es
  else: pt

proc dayAndMonth*(d: DateTime): string =
  ## English uses month first, as in the rest of the interface.
  if idiomaUi == idEn.ord: d.format("MM/dd") else: d.format("dd/MM")

proc shortDate*(d: DateTime): string =
  dayAndMonth(d) & "/" & d.format("yyyy")

proc rotuloAudioSistema*(expandido: bool): string =
  ## Nome acessível do botão de áudio do computador: o estado é só recolhido ou expandido.
  t("Gravar áudio do sistema", "Record system audio", "Grabar audio del sistema") & ", " &
    (if expandido: t("expandido", "expanded", "expandido")
     else: t("recolhido", "collapsed", "contraído"))

var ouvintesIdioma: seq[proc () {.closure.}]

proc aoMudarIdioma*(p: proc () {.closure.}) =
  ouvintesIdioma.add p

proc notificarIdioma*() =
  for p in ouvintesIdioma:
    if not p.isNil: p()
