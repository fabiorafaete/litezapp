## Names of people: the address book, the names seen in chats and the phone behind each @lid. No windows here.
import std/[strutils, tables, sets]
import contact_rules, mentions, meta_ai_rules, separators

var
  savedNames* = initTable[string, string]()     ## only who is in the address book
  knownNames* = initTable[string, string]()     ## every name seen: address book, chats and profiles
  lidPhones* = initTable[string, string]()      ## @lid -> phone, digits only
  addressBook*: seq[ItemContatoUi]              ## people: what every contact picker lists
  assistants: seq[ItemContatoUi]                ## Muse: found by the search of the chats and by no picker

const MIN_PHONE_DIGITS = 8

proc isGroup(id: string): bool = id.endsWith("@g.us")

proc phoneKeys(digits: string): seq[string] =
  ## The ways one phone appears in the maps: with and without the Brazilian ninth digit.
  let other = chaveBrAlternativa(digits)
  result = @[digits & "@c.us", digits]
  if other.len > 0: result.add [other & "@c.us", other]

proc findName*(names: Table[string, string], id: string): string =
  ## Name of `id` in one of the maps, also by the phone. "" if it is not there.
  let norm = normalizarJidContato(id)
  var keys = @[id, norm, parteUsuarioJid(norm)]
  if not isGroup(id):
    let digits = if norm.endsWith("@lid"): lidPhones.getOrDefault(norm) else: extrairNumeroJid(norm)
    if digits.len >= MIN_PHONE_DIGITS: keys.add phoneKeys(digits)
  for k in keys:
    if k.len > 0:
      result = names.getOrDefault(k).strip()
      if result.len > 0: return

proc addName(jid, name: string, saved = true) =
  template put(key: string) =
    if saved: adicionarMapaNomes(savedNames, key, name)
    adicionarMapaNomes(knownNames, key, name)
  put(jid)
  if not isGroup(jid) and not jid.endsWith("@lid"):
    let digits = extrairNumeroJid(jid)
    if digits.len >= MIN_PHONE_DIGITS:
      let other = chaveBrAlternativa(digits)
      if other.len > 0: put(other & "@c.us")

proc removeName(jid: string) =
  let norm = normalizarJidContato(jid)
  for k in [jid, norm, parteUsuarioJid(norm)]:
    if k.len > 0:
      savedNames.del(k)
      knownNames.del(k)      # or the old saved name would stay in messages and mentions
  if not isGroup(jid) and not norm.endsWith("@lid"):
    let digits = extrairNumeroJid(norm)
    if digits.len >= MIN_PHONE_DIGITS:
      for k in phoneKeys(digits):
        savedNames.del(k)
        knownNames.del(k)

proc contactItem(jid, fullName: string): ItemContatoUi =
  let (first, last) = dividirNomeSobrenome(fullName)
  ItemContatoUi(jid: jid, digitos: digitosTelefone(jid), nomeCompleto: fullName,
                nome: first, sobrenome: last, salvo: true)

proc listableJid(jid: string): string =
  ## The jid a contact has in the list. "" for groups, channels and lists, which are not people.
  result = if '@' in jid: jid
           elif extrairNumeroJid(jid).len >= MIN_PHONE_DIGITS: extrairNumeroJid(jid) & "@c.us"
           else: ""
  if isGroup(result) or result.endsWith("@broadcast") or result.endsWith("@newsletter"): result = ""

proc loadSavedContacts*(payload: string) =
  ## The whole address book, as the WhatsApp side sends it. An empty one clears what was known.
  if payload.len == 0:
    savedNames.clear()
    addressBook.setLen(0)
    assistants.setLen(0)
    return
  var seenKeys, seenNames = initHashSet[string]()
  var list, bots: seq[ItemContatoUi]
  for record in payload.split(SEP_REG):
    let f = record.split(SEP_CAMPO, 2)
    if f.len < 2: continue
    let jid = f[0].strip()
    let name = f[1].strip()
    let saved = f.len < 3 or f[2].strip() == "s"
    if jid.len == 0 or name.len == 0 or pareceTelefone(name): continue
    addName(jid, name, saved)
    if not saved: continue
    if isMuseBot(jid):
      if bots.len == 0: bots.add contactItem(jid, name)
      continue
    let listed = listableJid(jid)
    if listed.len == 0: continue
    let key = chaveCanonicaContato(listed)
    let plainName = normalizarTextoBusca(name)
    if key.len > 0 and key notin seenKeys and plainName notin seenNames:
      seenKeys.incl key
      seenNames.incl plainName
      list.add contactItem(listed, name)
  addressBook = move(list)
  assistants = move(bots)

proc searchableContacts*(): seq[ItemContatoUi] =
  ## What the search of the chats finds without a chat: the people and the assistant.
  addressBook & assistants

proc removeContact*(jid: string) =
  removeName(jid)
  let i = acharIndiceContato(addressBook, jid)
  if i >= 0: addressBook.delete(i)

proc saveContact*(previousId, jid, fullName: string) =
  ## `previousId`: the contact before its number was edited, or "".
  if previousId.len > 0 and chaveCanonicaContato(previousId) != chaveCanonicaContato(jid): removeContact(previousId)
  addName(jid, fullName)
  let item = contactItem(jid, fullName)
  let i = acharIndiceContato(addressBook, jid)
  if i >= 0: addressBook[i] = item
  else: addressBook.add item
