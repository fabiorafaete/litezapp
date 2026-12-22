## Groups: data, participants and the request that creates one.

from std/strutils import contains
import pb_jid, pb_wire

type
  PbGroupParticipant* = object
    jid*: PbJid
    lid*: PbJid
    phoneNumber*: PbJid
    isAdmin*: bool
    isSuperAdmin*: bool
    displayName*: string
    erro*: int                   ## Error: ao criar o grupo, != 0 = não entrou (403 privacidade, 404 sem WhatsApp...)

  PbGroupInfo* = object
    jid*: PbJid
    name*: string
    topic*: string               ## descrição do grupo (GroupTopic.Topic)
    topicId*: string             ## id da descrição atual: SetGroupTopic pede como "previousID"
    temTopico*: bool             ## o servidor mandou o GroupTopic (descrição conhecida, mesmo vazia)
    ephemeralTimer*: uint32      ## mensagens temporárias em segundos (0 = desativadas)
    isLocked*: bool
    isAnnounce*: bool
    isParent*: bool
    linkedParentJid*: PbJid
    isDefaultSubGroup*: bool
    participants*: seq[PbGroupParticipant]
    hasMemberRules*: bool        ## the DLL informs the two below
    onlyAdminsAdd*: bool
    joinNeedsApproval*: bool

  PbJoinedGroupsRet* = object
    groups*: seq[PbGroupInfo]
    erro*: string
    lidJid*: string

proc codificarReqCreateGroup*(nome: string, participantes: seq[PbJid], comunidade: bool): string =
  ## Neonize.ReqCreateGroup: name = 1, Participants = 2 (JID), CreateKey = 3 (obrigatório no proto2; a
  ## whatsmeow gera a sua), GroupParent = 4 {IsParent = 1, DefaultMembershipApprovalMode = 2}: comunidade.
  addStr(result, 1, nome)
  for p in participantes: addMsgField(result, 2, codificarJid(p))
  addStr(result, 3, "")
  if comunidade:
    var pai = ""
    addBool(pai, 1, true)
    addStr(pai, 2, "request_required")   # como no WhatsApp: entrar nos grupos da comunidade pede aprovação
    addMsgField(result, 4, pai)

proc decodificarGroupParticipant(buf: string): PbGroupParticipant =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.jid = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.lid = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 2: result.phoneNumber = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 4:
      if wt == 0: result.isAdmin = lerVarint(buf, pos) != 0 else: pularCampo(buf, pos, wt)
    of 5:
      if wt == 0: result.isSuperAdmin = lerVarint(buf, pos) != 0 else: pularCampo(buf, pos, wt)
    of 6:
      if wt == 2: result.displayName = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 7:
      if wt == 0: result.erro = int(cast[int32](uint32(lerVarint(buf, pos) and 0xFFFFFFFF'u64))) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarGroupTopic(buf: string): tuple[texto, id: string] =
  ## GroupTopic: Topic = 1, TopicID = 2 (TopicDeleted = 5 vem junto do texto vazio).
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2: result.texto = lerSlice(buf, pos)
    elif campo == 2 and wt == 2: result.id = lerSlice(buf, pos)
    else: pularCampo(buf, pos, wt)

proc decodificarEphemeral(buf: string): uint32 =
  ## GroupEphemeral: IsEphemeral = 1, DisappearingTimer = 2 (segundos).
  var pos = 0
  var campo, wt: int
  var ativo = false
  var timer = 0'u32
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 0: ativo = lerVarint(buf, pos) != 0
    elif campo == 2 and wt == 0: timer = uint32(lerVarint(buf, pos))
    else: pularCampo(buf, pos, wt)
  if ativo: timer else: 0'u32

proc decodificarGroupInfo(buf: string): PbGroupInfo =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.jid = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 4:
      if wt == 2: result.name = decodificarStrCampo1(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 5:
      if wt == 2:
        let t = decodificarGroupTopic(lerSlice(buf, pos))
        result.topic = t.texto
        result.topicId = t.id
        result.temTopico = true
      else: pularCampo(buf, pos, wt)
    of 8:
      if wt == 2: result.ephemeralTimer = decodificarEphemeral(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 6:
      if wt == 2: result.isLocked = decodificarBoolCampo1(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 7:
      if wt == 2: result.isAnnounce = decodificarBoolCampo1(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 10:
      if wt == 2: result.isParent = decodificarBoolCampo1(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 11:
      if wt == 2: result.linkedParentJid = decodificarJid(decodificarStrCampo1(lerSlice(buf, pos))) else: pularCampo(buf, pos, wt)
    of 12:
      if wt == 2: result.isDefaultSubGroup = decodificarBoolCampo1(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 16, 17:
      if wt == 0:
        result.hasMemberRules = true
        let on = lerVarint(buf, pos) != 0
        if campo == 16: result.onlyAdminsAdd = on else: result.joinNeedsApproval = on
      else: pularCampo(buf, pos, wt)
    of 15:
      if wt == 2: result.participants.add decodificarGroupParticipant(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarJoinedGroupsRet*(buf: string): PbJoinedGroupsRet =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.groups.add decodificarGroupInfo(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarGetGroupInfoRet*(buf: string): tuple[info: PbGroupInfo, erro: string] =
  ## GetGroupInfoReturnFunction: GroupInfo = 1, Error = 2.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2: result.info = decodificarGroupInfo(lerSlice(buf, pos))
    elif campo == 2 and wt == 2: result.erro = lerSlice(buf, pos)
    else: pularCampo(buf, pos, wt)

const NOT_IN_GROUP* = "you're not participating in that group"   ## ErrNotInGroup of whatsmeow (errors.go)

func saysNotInGroup*(error: string): bool =
  ## The answer to asking about a group that the person left or was removed from. It is not a failure.
  NOT_IN_GROUP in error

func saysForbidden*(error: string): bool =
  ## WhatsApp does not let this person see what was asked. The start is of IQError of whatsmeow (errors.go).
  "info query returned status 403" in error

type PbJoinRequest* = object
  jid*: PbJid
  time*: int64    ## unix seconds

proc decodeJoinRequests*(buf: string): tuple[people: seq[PbJoinRequest], error: string] =
  ## GetGroupRequestParticipantsReturnFunction: Participants 1 {Participant 1, TimeAt 2 in microseconds}, Error 2.
  var pos = 0
  var field, wt: int
  while lerTag(buf, pos, field, wt):
    if field == 2 and wt == 2: result.error = lerSlice(buf, pos)
    elif field == 1 and wt == 2:
      let item = lerSlice(buf, pos)
      var one: PbJoinRequest
      var p2 = 0
      var f2, w2: int
      while lerTag(item, p2, f2, w2):
        if f2 == 1 and w2 == 2: one.jid = decodificarJid(lerSlice(item, p2))
        elif f2 == 2 and w2 == 0: one.time = int64(lerVarint(item, p2) div 1_000_000)
        else: pularCampo(item, p2, w2)
      if one.jid.user.len > 0: result.people.add one
    else: pularCampo(buf, pos, wt)

proc decodificarUpdateParticipantsRet*(buf: string): tuple[falhas: seq[tuple[jid: PbJid, codigo: int]], erro: string] =
  ## UpdateGroupParticipantsReturnFunction: Error = 1, participants = 2 (GroupParticipant: JID = 1,
  ## PhoneNumber = 3, Error = 7). Error != 0 num participante = a mudança não valeu para ele (403 privacidade,
  ## 408 saiu há pouco, 409 já está no grupo...).
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2: result.erro = lerSlice(buf, pos)
    elif campo == 2 and wt == 2:
      let item = lerSlice(buf, pos)
      var jid, fone: PbJid
      var codigo = 0
      var p2 = 0
      var c2, w2: int
      while lerTag(item, p2, c2, w2):
        if c2 == 1 and w2 == 2: jid = decodificarJid(lerSlice(item, p2))
        elif c2 == 3 and w2 == 2: fone = decodificarJid(lerSlice(item, p2))
        elif c2 == 7 and w2 == 0: codigo = int(cast[int32](uint32(lerVarint(item, p2) and 0xFFFFFFFF'u64)))
        else: pularCampo(item, p2, w2)
      if codigo != 0: result.falhas.add (jid: (if fone.user.len > 0: fone else: jid), codigo: codigo)
    else: pularCampo(buf, pos, wt)

proc decodeCommunityMembers*(buf: string): tuple[members: seq[PbJid], error: string] =
  ## ReturnFunctionWithError: Error = 1, GetLinkedGroupsParticipants = 4 (JIDArray: JIDS = 1).
  var pos = 0
  var field, wt: int
  while lerTag(buf, pos, field, wt):
    if field == 1 and wt == 2: result.error = lerSlice(buf, pos)
    elif field == 4 and wt == 2:
      let list = lerSlice(buf, pos)
      var p = 0
      var f, w: int
      while lerTag(list, p, f, w):
        if f == 1 and w == 2: result.members.add decodificarJid(lerSlice(list, p))
        else: pularCampo(list, p, w)
    else: pularCampo(buf, pos, wt)
