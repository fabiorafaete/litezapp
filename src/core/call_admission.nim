## Raised hand (Alt+H) and the waiting room of calls joined by link.

import std/[strutils, unicode]
import i18n, contact_display, call_group_rules

# Mão levantada (Alt+H) e chamada por link: sala de espera ("Aguardando aprovação")
const
  ROTULO_ATALHO_MAO* = "Alt H"                 ## na janela da ligação: levantar / abaixar a mão
  ROTULO_ATALHO_APROVAR* = "Control A"         ## na lista "Aguardando aprovação": aprova quem está selecionado
  ROTULO_ATALHO_APROVAR_TODOS* = "Control Shift A"
  ROTULO_ATALHO_RECUSAR_ENTRADA* = "Control R"   ## na lista "Aguardando aprovação": recusa quem está selecionado (ou Delete)

template ROTULO_AGUARDANDO*: string =
  t("Aguardando aprovação", "Waiting for approval", "Esperando aprobación")

proc textoMao*(nome: string, levantou: bool): string =
  if levantou: nome & t(" levantou a mão.", " raised their hand.", " levantó la mano.")
  else: nome & t(" abaixou a mão.", " lowered their hand.", " bajó la mano.")

proc rotuloBotaoMao*(levantada: bool): string =
  ## Botão da janela da chamada (antes de Encerrar): o que ele vai fazer.
  if levantada: t("Abaixar a mão", "Lower hand", "Bajar la mano")
  else: t("Levantar a mão", "Raise hand", "Levantar la mano")

proc textoMinhaMao*(levantada: bool): string =
  if levantada: t("Você levantou a mão.", "You raised your hand.", "Levantaste la mano.")
  else: t("Você abaixou a mão.", "You lowered your hand.", "Bajaste la mano.")

type
  PessoaEspera* = object
    id*, pn*: string     ## jid (lid) e telefone de quem pediu para entrar
    perfil*: string      ## nome que a pessoa definiu (quem vem pelo navegador digita um nome)

proc saiuDaEspera(estado: string): bool =
  ## Estados do servidor (meowcaller WaitingRoomUser.State) de quem já não espera: entrou, foi recusado ou saiu.
  let e = estado.toLowerAscii()
  ## Log de 19/12: depois de recusar, o servidor manda "waiting_room_terminated".
  for p in ["admit", "approv", "accept", "connected", "den", "reject", "declin", "left", "leave", "remov", "cancel",
            "terminat", "expir", "timeout"]:
    if p in e: return true

proc lerSalaEspera*(texto: string, admin, euNaEspera: var bool): seq[PessoaEspera] =
  ## Evento "waiting" da DLL: "admin,espera;jid,pn,estado,nome;..." (nome opcional). `euNaEspera` = você aguarda o criador aprovar
  ## (DLL antiga manda só "admin": fica false). Só quem ainda aguarda, sem repetir a mesma pessoa.
  let partes = texto.split(';')
  let flags = if partes.len > 0: partes[0].split(',') else: @[]
  admin = flags.len > 0 and flags[0] == "1"
  euNaEspera = flags.len > 1 and flags[1] == "1"
  for item in partes[1 .. ^1]:
    let f = item.split(',')
    if f.len < 3 or f[0].len == 0 or saiuDaEspera(f[2]): continue
    var repetido = false
    for p in result:
      if chaveJid(p.id) == chaveJid(f[0]): repetido = true
    let perfil = if f.len > 3: f[3].strip() else: ""
    lembrarPerfil(f[0], f[1], perfil)
    if not repetido: result.add PessoaEspera(id: f[0], pn: f[1], perfil: perfil)

proc lerSalaEspera*(texto: string, admin: var bool): seq[PessoaEspera] =
  var euNaEspera = false
  lerSalaEspera(texto, admin, euNaEspera)

proc nomePeloPerfil*(perfil, pn: string): string =
  ## Quem não está salvo, como o WhatsApp mostra: "~Ana +55 11 99999-9999"; sem telefone (lid, ou convidado
  ## do navegador, que não tem conta), só "~Ana". Vazio = sem nome definido.
  let fone = if pn.len > 0 and not pn.endsWith("@lid"): pn.split('@')[0] else: ""
  nomeParaMostrar(identidade("", perfil, fone))

template TEXTO_AGUARDANDO_HOST*: string =
  t("Aguardando o criador da chamada aprovar sua entrada.", "Waiting for the call creator to let you in.",
    "Esperando que el creador de la llamada apruebe tu entrada.")

template TEXTO_ENTRADA_APROVADA*: string =
  t("Sua entrada foi aprovada. Entrando na chamada.", "You were let in. Joining the call.", "Tu entrada fue aprobada. Entrando en la llamada.")

template TEXTO_ENTRADA_NAO_APROVADA*: string =
  t("Sua entrada não foi aprovada, ou a chamada terminou.", "You weren't let in, or the call ended.",
    "Tu entrada no fue aprobada, o la llamada terminó.")

proc novasNaEspera*(antes, agora: openArray[PessoaEspera]): seq[PessoaEspera] =
  ## Quem chegou à sala de espera desde a última lista (para o som e a fala).
  for p in agora:
    var ja = false
    for a in antes:
      if chaveJid(a.id) == chaveJid(p.id): ja = true
    if not ja: result.add p

proc textoPedidosEntrada*(novos: openArray[string], total: int): string =
  ## Uma pessoa nova: "João pediu para entrar na chamada."; várias juntas: "3 pessoas aguardando aprovação."
  if novos.len == 0: ""
  elif novos.len == 1 and total <= 1: novos[0] & t(" pediu para entrar na chamada.", " asked to join the call.", " pidió entrar en la llamada.")
  elif novos.len == 1: novos[0] & t(" pediu para entrar na chamada. ", " asked to join the call. ", " pidió entrar en la llamada. ") &
                         $total & t(" pessoas aguardando aprovação.", " people waiting for approval.", " personas esperando aprobación.")
  else: $total & t(" pessoas aguardando aprovação.", " people waiting for approval.", " personas esperando aprobación.")

proc textoAprovacao*(nome: string, aprovou: bool): string =
  if aprovou: nome & t(" aprovado para entrar.", " approved to join.", " aprobado para entrar.")
  else: nome & t(" recusado.", " declined.", " rechazado.")

proc textoAprovouTodos*(aprovados, ficaram: int): string =
  ## Ctrl+Shift+A: aprova quantos couberem na chamada.
  result = (if aprovados == 1: t("1 pessoa aprovada.", "1 person approved.", "1 persona aprobada.")
            else: $aprovados & t(" pessoas aprovadas.", " people approved.", " personas aprobadas."))
  if ficaram > 0:
    result.add t(" A chamada está cheia: ", " The call is full: ", " La llamada está llena: ") & $ficaram &
               (if ficaram == 1: t(" continua aguardando.", " is still waiting.", " sigue esperando.")
                else: t(" continuam aguardando.", " are still waiting.", " siguen esperando."))

template TEXTO_CHAMADA_CHEIA*: string =
  t("A chamada está cheia. Ninguém mais pode entrar agora.", "The call is full. No one else can join right now.", "La llamada está llena. Nadie más puede entrar ahora.")
