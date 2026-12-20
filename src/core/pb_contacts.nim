## Contacts: address book, verified names, about texts, profile pictures and blocked people.

import std/strutils
import pb_jid, pb_message_text, pb_wire

type
  PbContactInfo* = object
    found*: bool
    firstName*: string
    fullName*: string
    pushName*: string
    businessName*: string
    redactedPhone*: string

  PbContact* = object
    jid*: PbJid
    info*: PbContactInfo

  PbContactsRet* = object
    contacts*: seq[PbContact]
    erro*: string

proc decodificarContactInfo(buf: string): PbContactInfo =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 0: result.found = lerVarint(buf, pos) != 0 else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.firstName = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 2: result.fullName = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 4:
      if wt == 2: result.pushName = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 5:
      if wt == 2: result.businessName = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 6:
      if wt == 2: result.redactedPhone = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarContact(buf: string): PbContact =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.jid = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.info = decodificarContactInfo(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarAllContactsRet*(buf: string): PbContactsRet =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.contacts.add decodificarContact(lerSlice(buf, pos))
      else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc nomeDeVnameDetails(buf: string): string =
  ## VerifiedNameCertificate.Details: verifiedName = campo 4.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 4 and wt == 2: result = lerSlice(buf, pos)
    else: pularCampo(buf, pos, wt)

proc decodificarVerifiedName*(buf: string): string =
  ## Neonize VerifiedName: Certificate = 1 (details em bytes no campo 1), Details = 2.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 2 and wt == 2:
      let n = nomeDeVnameDetails(lerSlice(buf, pos))
      if n.len > 0: result = n
    elif campo == 1 and wt == 2:
      let cert = lerSlice(buf, pos)
      var p2 = 0
      var c2, w2: int
      while lerTag(cert, p2, c2, w2):
        if c2 == 1 and w2 == 2:
          let n = nomeDeVnameDetails(lerSlice(cert, p2))
          if n.len > 0 and result.len == 0: result = n
        else: pularCampo(cert, p2, w2)
    else: pularCampo(buf, pos, wt)

proc decodificarNomesVerificados*(buf: string): seq[(PbJid, string)] =
  ## GetUserInfoReturnFunction: UsersInfo = 1 (JID = 1, UserInfo = 2 → VerifiedName = 1).
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2:
      let item = lerSlice(buf, pos)
      var jid: PbJid
      var nome = ""
      var p2 = 0
      var c2, w2: int
      while lerTag(item, p2, c2, w2):
        if c2 == 1 and w2 == 2: jid = decodificarJid(lerSlice(item, p2))
        elif c2 == 2 and w2 == 2:
          let vn = subMsg(lerSlice(item, p2), 1)
          if vn.len > 0: nome = decodificarVerifiedName(vn).strip()
        else: pularCampo(item, p2, w2)
      if jid.user.len > 0 and nome.len > 0: result.add (jid, nome)
    else: pularCampo(buf, pos, wt)

proc decodificarRecados*(buf: string): seq[tuple[jid: PbJid, recado: string]] =
  ## GetUserInfoReturnFunction: UsersInfo = 1 (JID = 1, UserInfo = 2 → Status = 2, o recado/"sobre").
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2:
      let item = lerSlice(buf, pos)
      var jid: PbJid
      var recado = ""
      var p2 = 0
      var c2, w2: int
      while lerTag(item, p2, c2, w2):
        if c2 == 1 and w2 == 2: jid = decodificarJid(lerSlice(item, p2))
        elif c2 == 2 and w2 == 2: recado = decodificarStrCampoN(lerSlice(item, p2), 2).strip()
        else: pularCampo(item, p2, w2)
      if jid.user.len > 0: result.add (jid: jid, recado: recado)
    else: pularCampo(buf, pos, wt)

proc decodificarProfilePictureRet*(buf: string): tuple[url, erro: string] =
  ## GetProfilePictureReturnFunction: Picture = 1 (ProfilePictureInfo: URL = 1), Error = 2.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2: result.url = decodificarStrCampo1(lerSlice(buf, pos))
    elif campo == 2 and wt == 2: result.erro = lerSlice(buf, pos)
    else: pularCampo(buf, pos, wt)

proc codificarProfilePictureParams*(previa: bool): string =
  ## GetProfilePictureParams: Preview = 1 (false = foto em tamanho real).
  addBool(result, 1, previa)

proc decodificarBlocklistRet*(buf: string): tuple[jids: seq[string], erro: string] =
  ## GetBlocklistReturnFunction: 1 Blocklist {1 DHash, 2 JIDs, 4 Items {1 LID, 2 PN, 3 Active}}, 2 Error.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2:
      let bl = lerSlice(buf, pos)
      var p2 = 0
      var c2, w2: int
      while lerTag(bl, p2, c2, w2):
        if c2 == 2 and w2 == 2:
          let j = jidParaString(decodificarJid(lerSlice(bl, p2)))
          if j.len > 0 and j notin result.jids: result.jids.add j
        elif c2 == 4 and w2 == 2:
          let it = lerSlice(bl, p2)
          var p3 = 0
          var c3, w3: int
          while lerTag(it, p3, c3, w3):
            if (c3 == 1 or c3 == 2) and w3 == 2:
              let j = jidParaString(decodificarJid(lerSlice(it, p3)))
              if j.len > 0 and '@' in j and j.split('@')[0].len > 0 and j notin result.jids: result.jids.add j
            else: pularCampo(it, p3, w3)
        else: pularCampo(bl, p2, w2)
    elif campo == 2 and wt == 2:
      result.erro = lerSlice(buf, pos)
    else:
      pularCampo(buf, pos, wt)
