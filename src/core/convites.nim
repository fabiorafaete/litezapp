## LiteZapp — prévia dos links do WhatsApp abertos dentro do programa: convite de grupo, link de chamada e canal.
## Lê os campos que a thread do WhatsApp manda (EV_LINK_WHATSAPP, ver wpp_convites.inc) e monta o que a tela
## mostra e fala, nos três idiomas. Sem Windows: os testes usam direto.
import std/[strutils, times]
import linkswhatsapp, i18n

const SEP = '\x1f'   ## SEP_CAMPO de wpp_filas.inc

type
  PreviaGrupo* = object
    jid*, nome*, descricao*: string
    membros*: int
    dono*, donoPn*: string
    aprovacao*: bool       ## um admin precisa aprovar quem entra
    comunidade*: bool      ## o convite é de uma comunidade
    daComunidade*: bool    ## grupo dentro de uma comunidade
    criado*: int64         ## unix; 0 = não informado

  PreviaChamada* = object
    video*, aprovacao*: bool
    host*: bool            ## você criou este link
    criador*, criadorPn*: string

  PreviaCanal* = object
    id*, nome*, descricao*: string
    seguidores*: int64
    verificado*: bool
    seguindo*: bool

  AcaoConvite* = enum
    acvEntrarGrupo        ## "Entrar no grupo" / "Entrar na comunidade"
    acvPedirEntrada       ## grupo com aprovação: "Pedir para entrar"
    acvAbrirConversa      ## você já participa: "Abrir conversa"
    acvEntrarChamada      ## "Entrar na chamada"
    acvSeguirCanal        ## "Seguir canal"
    acvAbrirCanal         ## você já segue: "Abrir canal"

proc inteiro(s: string): int64 =
  try: parseBiggestInt(s.strip()) except ValueError: 0

proc campo(f: seq[string], i: int): string =
  if i < f.len: f[i] else: ""

proc lerPreviaGrupo*(texto: string): PreviaGrupo =
  let f = texto.split(SEP)
  PreviaGrupo(jid: campo(f, 0), nome: campo(f, 1).strip(), descricao: campo(f, 2).strip(),
              membros: int(inteiro(campo(f, 3))), dono: campo(f, 4), donoPn: campo(f, 5),
              aprovacao: campo(f, 6) == "1", comunidade: campo(f, 7) == "1", daComunidade: campo(f, 8).len > 0,
              criado: inteiro(campo(f, 9)))

proc lerPreviaChamada*(texto: string): PreviaChamada =
  let f = texto.split(SEP)
  PreviaChamada(video: campo(f, 0) == "1", aprovacao: campo(f, 1) == "1", host: campo(f, 2) == "1",
                criador: campo(f, 3), criadorPn: campo(f, 4))

proc lerPreviaCanal*(texto: string): PreviaCanal =
  let f = texto.split(SEP)
  PreviaCanal(id: campo(f, 0), nome: campo(f, 1).strip(), descricao: campo(f, 2).strip(),
              seguidores: inteiro(campo(f, 3)), verificado: campo(f, 4) == "1", seguindo: inteiro(campo(f, 5)) > 0)

proc acaoDoGrupo*(p: PreviaGrupo, jaParticipa: bool): AcaoConvite =
  if jaParticipa: acvAbrirConversa
  elif p.aprovacao: acvPedirEntrada
  else: acvEntrarGrupo

proc rotuloAcao*(a: AcaoConvite, comunidade = false): string =
  ## Texto do botão principal, como no WhatsApp.
  case a
  of acvEntrarGrupo:
    if comunidade: t("Entrar na comunidade", "Join community", "Unirse a la comunidad")
    else: t("Entrar no grupo", "Join group", "Unirse al grupo")
  of acvPedirEntrada: t("Pedir para entrar", "Request to join", "Solicitar unirse")
  of acvAbrirConversa: t("Abrir conversa", "Open chat", "Abrir chat")
  of acvEntrarChamada: t("Entrar na chamada", "Join call", "Entrar en la llamada")
  of acvSeguirCanal: t("Seguir canal", "Follow channel", "Seguir canal")
  of acvAbrirCanal: t("Abrir canal", "Open channel", "Abrir canal")

proc textoMembros(n: int): string =
  if n == 1: t("1 membro", "1 member", "1 miembro")
  else: $n & t(" membros", " members", " miembros")

proc textoCriadoEm(unix: int64): string =
  if unix <= 0: return ""
  t("Criado em ", "Created on ", "Creado el ") & fromUnix(unix).local.format("dd/MM/yyyy")

proc linhasPreviaGrupo*(p: PreviaGrupo, criador: string, jaParticipa: bool): seq[string] =
  ## Linhas do resumo, na ordem da tela do WhatsApp: o quê, nome, membros, quem criou, descrição, aviso.
  let tipo = if p.comunidade: t("Convite para a comunidade ", "Invite to the community ", "Invitación a la comunidad ")
             elif p.daComunidade: t("Convite para um grupo de comunidade: ", "Invite to a community group: ", "Invitación a un grupo de comunidad: ")
             else: t("Convite para o grupo ", "Invite to the group ", "Invitación al grupo ")
  result.add tipo & (if p.nome.len > 0: p.nome else: t("sem nome", "with no name", "sin nombre")) & "."
  if p.membros > 0: result.add textoMembros(p.membros) & "."
  if criador.len > 0:
    var l = t("Criado por ", "Created by ", "Creado por ") & criador
    let em = textoCriadoEm(p.criado)
    if em.len > 0: l.add ". " & em
    result.add l & "."
  elif p.criado > 0: result.add textoCriadoEm(p.criado) & "."
  if p.descricao.len > 0: result.add t("Descrição: ", "Description: ", "Descripción: ") & p.descricao
  if jaParticipa: result.add t("Você já participa deste grupo.", "You're already in this group.", "Ya estás en este grupo.")
  elif p.aprovacao:
    result.add t("Um admin precisa aprovar sua entrada.", "An admin needs to approve your request.", "Un administrador debe aprobar tu solicitud.")

proc linhasPreviaChamada*(p: PreviaChamada, criador: string): seq[string] =
  let tipo = if p.video: t("Link de chamada de vídeo do WhatsApp.", "WhatsApp video call link.", "Enlace de videollamada de WhatsApp.")
             else: t("Link de chamada de voz do WhatsApp.", "WhatsApp voice call link.", "Enlace de llamada de voz de WhatsApp.")
  result.add tipo
  if p.host: result.add t("Você criou este link.", "You created this link.", "Tú creaste este enlace.")
  elif criador.len > 0: result.add t("Criado por ", "Created by ", "Creado por ") & criador & "."
  if p.aprovacao and not p.host:
    result.add t("O criador precisa aprovar sua entrada.", "The creator needs to let you in.", "El creador debe aprobar tu entrada.")

proc linhasPreviaCanal*(p: PreviaCanal): seq[string] =
  result.add t("Canal ", "Channel ", "Canal ") & p.nome &
             (if p.verificado: t(", verificado", ", verified", ", verificado") else: "") & "."
  if p.seguidores > 0:
    result.add(if p.seguidores == 1: t("1 seguidor.", "1 follower.", "1 seguidor.")
               else: $p.seguidores & t(" seguidores.", " followers.", " seguidores."))
  if p.descricao.len > 0: result.add t("Descrição: ", "Description: ", "Descripción: ") & p.descricao
  if p.seguindo: result.add t("Você já segue este canal.", "You already follow this channel.", "Ya sigues este canal.")

proc textoFalhaComum(e: string): string =
  ## Falhas que não dependem do tipo de link. Vazio = não é uma delas.
  if "timeout" in e or "deadline" in e: t("O WhatsApp não respondeu. Verifique a internet.", "WhatsApp didn't respond. Check your internet connection.", "WhatsApp no respondió. Revisa tu conexión a internet.")
  elif "não está conectado" in e or "not connected" in e or "nao inicializado" in e: t("O WhatsApp não está conectado.", "WhatsApp isn't connected.", "WhatsApp no está conectado.")   # i18n-ok: matches errors from the DLL and wpp_convites.inc (Portuguese)
  elif "dll" in e: t("Esta versão da DLL não abre links do WhatsApp. Atualize a DLL da pasta bin.", "This version of the DLL can't open WhatsApp links. Update the DLL in the bin folder.", "Esta versión de la DLL no abre enlaces de WhatsApp. Actualiza la DLL de la carpeta bin.")
  else: ""

proc textoFalhaLinkWhatsApp*(tipo: TipoLinkWhatsApp, erro: string): string =
  ## Link que não abre (prévia ou entrada): a mesma frase do WhatsApp oficial, salvo falta de internet/conexão.
  let e = erro.toLowerAscii()
  result = textoFalhaComum(e)
  if result.len > 0: return
  result = case tipo
  of lwGrupo:
    if "full" in e: t("Este grupo está cheio.", "This group is full.", "Este grupo está lleno.")
    else: t("Link de convite inválido", "Invalid invite link", "Enlace de invitación no válido")
  of lwChamada: t("Este link de ligação não funciona.", "This call link doesn't work.", "Este enlace de llamada no funciona.")
  of lwCanal: t("Este canal não está disponível.", "This channel isn't available.", "Este canal no está disponible.")
  of lwNenhum: t("Este link não é válido.", "This link isn't valid.", "Este enlace no es válido.")

proc textoFalhaCriarLink*(erro: string): string =
  ## "Criar link de chamada" falhou.
  result = textoFalhaComum(erro.toLowerAscii())
  if result.len == 0:
    result = t("Não foi possível criar o link de chamada.", "Couldn't create the call link.", "No se pudo crear el enlace de llamada.")

proc textoEntrouNoGrupo*(nome: string, pedido: bool): string =
  if pedido:
    t("Pedido enviado. Os admins do grupo ", "Request sent. The admins of ", "Solicitud enviada. Los administradores del grupo ") & nome &
      t(" precisam aprovar sua entrada.", " need to approve it.", " deben aprobar tu entrada.")
  else: t("Você entrou no grupo ", "You joined the group ", "Te uniste al grupo ") & nome & "."
