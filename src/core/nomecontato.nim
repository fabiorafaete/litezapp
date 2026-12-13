## Como a identidade de um contato aparece em cada lugar da tela, no padrão do WhatsApp. Módulo puro (sem
## Windows e sem rede): é a única fonte das regras de "~", de nome salvo e de número.
##
## Regra do til: "~Nome" é SEMPRE o nome de perfil (PushName) que a própria pessoa escolheu, nunca um nome da
## agenda. Contato salvo (FullName/FirstName) aparece só com o nome salvo, em qualquer lugar.
##
## Quem não está salvo, por lugar:
##   remetenteGrupo     mensagem em grupo, resposta e menção  "~Ana +55 11 99999-9999" (sem perfil: só o número)
##   autorPreviaGrupo   prévia do grupo na lista              "~Ana" (sem perfil: o número)
##   tituloPrivado      título da conversa na lista e no cabeçalho: só o número
##   secundarioCabecalho dado complementar do cabeçalho         "~Ana"
## Sem telefone conhecido (número oculto pela pessoa, @lid ainda sem número): "~Ana". Um @lid cru nunca aparece.
##
## O backend guarda o nome de quem não está salvo como "número ~perfil" (`nomeComposto`); `lerNome` entende
## esse formato e os antigos ("~perfil, número", "~perfil número"), para mensagens que já estão no banco.
import std/strutils
import telefones

type
  IdentidadeContato* = object
    salvo*: string     ## nome da agenda (ou nome comercial verificado): aparece sem "~" e sem número
    perfil*: string    ## nome de perfil (PushName), sem o "~"
    fone*: string      ## telefone real já formatado ("+55 11 99999-9999") ou ""

const CharsFone = Digits + {'+', ' ', '-', '(', ')', '.'}

proc soEspacosSimples(s: string): string =
  ## Tira espaços das pontas e junta espaços repetidos (o leitor de tela não tropeça).
  result = newStringOfCap(s.len)
  for c in s.strip():
    if c in Whitespace:
      if result.len > 0 and result[^1] != ' ': result.add ' '
    else: result.add c

proc limparPerfil*(s: string): string =
  ## "~~ Ana " -> "Ana": o perfil sem til (o til é posto só na hora de mostrar).
  soEspacosSimples(s.strip(chars = Whitespace + {'~'}))

proc ehFone(s: string): bool =
  ## Só dígitos e pontuação de telefone, com 8 dígitos ou mais.
  let t = s.strip()
  if t.len == 0: return false
  var n = 0
  for c in t:
    if c notin CharsFone: return false
    if c in Digits: inc n
  n >= 8

proc foneFormatado(s: string): string =
  ## "+55 (11) 99999 9999" ou "5511999999999" -> "+55 11 99999-9999".
  var d = ""
  for c in s:
    if c in Digits: d.add c
  formatarFoneLimpo(d)

proc identidade*(salvo, perfil, foneDigitos: string): IdentidadeContato =
  ## Monta a identidade a partir dos campos do contact store: salvo (FullName/FirstName), perfil (PushName) e
  ## o telefone (só dígitos, já resolvido do @lid). Um "nome" que é só número não conta como nome.
  result.salvo = soEspacosSimples(salvo)
  if ehFone(result.salvo): result.salvo = ""
  result.perfil = limparPerfil(perfil)
  if ehFone(result.perfil): result.perfil = ""
  if ehFone(foneDigitos): result.fone = foneFormatado(foneDigitos)

proc lerNome*(nome: string): IdentidadeContato =
  ## Desmonta o nome que vem do backend ou do banco:
  ##   "Ana Souza"                -> salvo
  ##   "+55 11 99999-9999 ~Ana"   -> fone + perfil (formato do backend)
  ##   "~Ana, +55 11 99999-9999"  -> perfil + fone (formato antigo da tela)
  ##   "~Ana +55 11 99999-9999"   -> perfil + fone (formato do grupo)
  ##   "~Ana"                     -> perfil
  ##   "5511999999999"            -> fone
  let t = soEspacosSimples(nome)
  if t.len == 0: return
  if ehFone(t): return IdentidadeContato(fone: foneFormatado(t))
  if t[0] == '~':
    # "~Ana, +55 ..." ou "~Ana +55 ...": o número é o que vem depois do último " +".
    let i = t.rfind(" +")
    if i > 0 and ehFone(t[i + 1 .. ^1]):
      return IdentidadeContato(perfil: limparPerfil(t[0 ..< i].strip(chars = Whitespace + {','})),
                               fone: foneFormatado(t[i + 1 .. ^1]))
    return IdentidadeContato(perfil: limparPerfil(t))
  if t[0] == '+':
    let i = t.find(" ~")
    if i > 0 and ehFone(t[0 ..< i]):
      return IdentidadeContato(fone: foneFormatado(t[0 ..< i]), perfil: limparPerfil(t[i + 2 .. ^1]))
  IdentidadeContato(salvo: t)

proc nomeComposto*(id: IdentidadeContato): string =
  ## Forma única guardada pelo backend: o nome salvo; senão "número ~perfil"; "número"; "~perfil".
  if id.salvo.len > 0: return id.salvo
  if id.fone.len > 0:
    return if id.perfil.len > 0: id.fone & " ~" & id.perfil else: id.fone
  if id.perfil.len > 0: "~" & id.perfil else: ""

proc comTil(perfil: string): string {.inline.} = "~" & perfil

# ---------------------------------------------------------------------------------------------
# Um formatador por lugar da tela
# ---------------------------------------------------------------------------------------------

proc remetenteGrupo*(id: IdentidadeContato): string =
  ## Quem enviou a mensagem no grupo (também resposta, menção e lista de membros):
  ## salvo -> "Ana Souza"; não salvo -> "~Ana +55 11 99999-9999", ou só o número, ou só "~Ana".
  if id.salvo.len > 0: return id.salvo
  if id.perfil.len > 0 and id.fone.len > 0: return comTil(id.perfil) & " " & id.fone
  if id.fone.len > 0: return id.fone
  if id.perfil.len > 0: return comTil(id.perfil)
  ""

proc autorPreviaGrupo*(id: IdentidadeContato): string =
  ## Autor na prévia do grupo na lista de conversas ("~Ana: mensagem"): o perfil no lugar do número.
  if id.salvo.len > 0: return id.salvo
  if id.perfil.len > 0: return comTil(id.perfil)
  id.fone

proc tituloPrivado*(id: IdentidadeContato): string =
  ## Título da conversa particular, na lista e no cabeçalho: nome salvo; senão só o número (o perfil não entra).
  ## Sem número conhecido (oculto pela pessoa), o "~perfil" é o que sobra.
  if id.salvo.len > 0: return id.salvo
  if id.fone.len > 0: return id.fone
  if id.perfil.len > 0: return comTil(id.perfil)
  ""

# Atalhos para o nome que já vem pronto do backend ou do banco (ver `lerNome`).
proc remetenteGrupo*(nome: string): string =
  result = remetenteGrupo(lerNome(nome))
  if result.len == 0: result = nome.strip()
proc autorPreviaGrupo*(nome: string): string =
  result = autorPreviaGrupo(lerNome(nome))
  if result.len == 0: result = nome.strip()
proc tituloPrivado*(nome: string): string =
  result = tituloPrivado(lerNome(nome))
  if result.len == 0: result = nome.strip()

proc secundarioCabecalho*(titulo, perfil: string): string =
  ## Cabeçalho da conversa particular: "~perfil" só quando o título mostrado é o número (contato não salvo).
  if not ehFone(titulo): return ""
  let p = limparPerfil(perfil)
  if p.len == 0 or ehFone(p): "" else: comTil(p)

proc ehTituloNaoSalvo*(titulo: string): bool =
  ## Título que não é nome da agenda: número ou "~perfil".
  let t = titulo.strip()
  t.len > 0 and (t[0] == '~' or ehFone(t))
