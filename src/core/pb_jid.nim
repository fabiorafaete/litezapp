## WhatsApp addresses (JID): encoding, decoding and conversion from and to text.

import std/strutils
import pb_wire

type
  PbJid* = object
    user*: string
    rawAgent*: uint32
    device*: uint32
    integrator*: uint32
    server*: string
    isEmpty*: bool

proc codificarJid*(j: PbJid): string =
  ## Proto2 JID exige os 5 campos obrigatórios preenchidos explicitamente.
  result = ""
  addStr(result, 1, j.user)
  addU32(result, 2, j.rawAgent)
  addU32(result, 3, j.device)
  addU32(result, 4, j.integrator)
  addStr(result, 5, j.server)
  if j.isEmpty:
    addBool(result, 6, true)

proc jidParaString*(j: PbJid): string =
  if j.user.len == 0 and j.server.len == 0:
    return ""
  if j.server.len == 0:
    return j.user
  j.user & "@" & j.server

proc parsearJidString*(s: string): PbJid =
  let limpa = s.strip()
  if limpa.len == 0:
    return PbJid(isEmpty: true)
  let arroba = limpa.find('@')
  if arroba < 0:
    return PbJid(user: limpa, server: "s.whatsapp.net")
  var user = limpa[0 ..< arroba]
  var server = limpa[arroba + 1 .. ^1]
  if server == "c.us": server = "s.whatsapp.net"
  let doisPts = user.find(':')
  if doisPts >= 0:
    user = user[0 ..< doisPts]
  PbJid(user: user, rawAgent: 0'u32, device: 0'u32, integrator: 0'u32, server: server)

proc jidParaWhatsAppString*(s: string): string =
  if s.len == 0: return ""
  let j = parsearJidString(s)
  jidParaString(j)

proc decodificarJid*(buf: string): PbJid =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.user = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 0: result.rawAgent = uint32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 0: result.device = uint32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 4:
      if wt == 0: result.integrator = uint32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 5:
      if wt == 2: result.server = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 6:
      if wt == 0: result.isEmpty = lerVarint(buf, pos) != 0 else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc codificarJidArray*(jids: openArray[PbJid]): string =
  ## Neonize JIDArray: repeated JID JIDS = 1.
  for j in jids: addMsgField(result, 1, codificarJid(j))

proc decodificarJidCampo1*(buf: string): PbJid =
  ## ChatDelete (51) e ChatClear (54) têm campo 1 = JID.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2: return decodificarJid(lerSlice(buf, pos))
    else: pularCampo(buf, pos, wt)
