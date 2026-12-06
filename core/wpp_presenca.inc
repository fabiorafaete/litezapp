# LiteZapp — Presença (online / visto por último), identificação por LID e detecção de troca de rede.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

proc formatarVistoPorUltimo(tUnix: int64): string =
  if tUnix <= 0: return ""
  var t = tUnix
  if t > 9999999999'i64: t = t div 1000
  let seg = max(0'i64, getTime().toUnix() - t)
  let mins = seg div 60
  if mins < 1: return "último visto agora há pouco"
  if mins < 60:
    return "último visto há " & $mins & (if mins == 1: " minuto" else: " minutos")
  if mins < 1440:
    let h = mins div 60
    let m = mins mod 60
    result = "último visto há " & $h & (if h == 1: " hora" else: " horas")
    if m > 0: result &= " e " & $m & (if m == 1: " minuto" else: " minutos")
    return
  let dt = fromUnix(t).local
  let hora = dt.format("HH:mm")
  let dias = mins div 1440
  if dias == 1: return "último visto ontem às " & hora
  if dias in 2 .. 6: return "último visto há " & $dias & " dias às " & hora
  "último visto dia " & dt.format("dd/MM/yyyy") & " às " & hora

proc lerBoolJson(n: JsonNode, achou: var bool): bool =
  if n.isNil: return false
  case n.kind
  of JBool:
    achou = true
    return n.getBool()
  of JObject:
    for k in ["isOnline", "online", "response", "data"]:
      if n.hasKey(k): return lerBoolJson(n{k}, achou)
  else: discard
  false

proc lerLastSeen(n: JsonNode): int64 =
  if n.isNil: return 0
  case n.kind
  of JInt: return n.getBiggestInt()
  of JFloat: return int64(n.getFloat())
  of JString:
    try: return parseBiggestInt(n.getStr().strip())
    except ValueError: return 0
  of JObject:
    for k in ["lastSeen", "last_seen", "t", "response", "data"]:
      if n.hasKey(k):
        let v = lerLastSeen(n{k})
        if v > 0: return v
  else: discard
  0

proc buscaChave(j: JsonNode, chaves: openArray[string], prof: int = 0): JsonNode =
  if j.isNil or prof > 5: return nil
  if j.kind == JObject:
    for k in chaves:
      if j.hasKey(k): return j{k}
    for k2, v in j.pairs:
      let r = buscaChave(v, chaves, prof + 1)
      if not r.isNil: return r
  elif j.kind == JArray:
    for v in j:
      let r = buscaChave(v, chaves, prof + 1)
      if not r.isNil: return r
  nil

proc extrairPresenca(corpo: string, online: var bool, achouOnline: var bool, lastSeen: var int64) =
  try:
    let j = parseJson(corpo)
    let jo = buscaChave(j, ["isOnline", "online"])
    if not jo.isNil and jo.kind == JBool:
      online = jo.getBool()
      achouOnline = true
    block:
      let js = buscaChave(j, ["state", "presence", "chatstate", "chatState"])
      if not js.isNil and js.kind == JString:
        let s = js.getStr().toLowerAscii()
        if s in ["available", "online", "composing", "recording", "recording_audio"]:
          online = true
          achouOnline = true
        elif s in ["unavailable", "offline"] and not achouOnline:
          online = false
          achouOnline = true
    let jl = buscaChave(j, ["lastSeen", "last_seen", "lastseen", "t"])
    if not jl.isNil:
      let v = lerLastSeen(jl)
      if v > lastSeen: lastSeen = v
  except Exception: discard

proc resolverFoneDeLid(e: var Estado, lid: string): string {.gcsafe.} =
  if e.lidFone.hasKey(lid): return e.lidFone[lid]
  var achado = ""
  let rPn = api(e, HttpGet, rotaBase(e) & "/contact/pn-lid/" & encodeUrl(lid, usePlus = false), "", 4000)
  if not falhou(rPn):
    try:
      let j = parseJson(rPn.corpo)
      let pn = buscaChave(j, ["phoneNumber", "phone_number", "pn"])
      if not pn.isNil:
        let ser = buscaChave(pn, ["_serialized"])
        if not ser.isNil and ser.kind == JString:
          achado = ser.getStr()
        else:
          let cand = (if pn.kind == JString: pn.getStr() else: idDe(pn)).strip()
          if cand.len > 0 and "@lid" notin cand:
            let dig = parteUsuario(cand)
            if dig.len >= 10 and dig.allCharsInSet(Digits): achado = dig & "@c.us"
    except Exception: discard

  if achado.len == 0:
    let rContact = api(e, HttpGet, rotaBase(e) & "/contact/" & encodeUrl(lid, usePlus = false), "", 4000)
    if not falhou(rContact):
      try:
        let j = parseJson(rContact.corpo)
        let cNode = buscaChave(j, ["contact", "response", "data"])
        if not cNode.isNil:
          let idNode = buscaChave(cNode, ["id", "_serialized", "user", "pn"])
          if not idNode.isNil and idNode.kind == JString:
            let val = idNode.getStr().strip()
            if val.len > 0 and not val.endsWith("@lid") and val.allCharsInSet(Digits + {'@', '.'}):
              achado = if "@" notin val: val & "@c.us" else: val
      except Exception: discard

  if achado.len > 0: e.lidFone[lid] = achado
  achado

from std/net import nil

proc redeAtual(): string =
  ## Endereço da rede principal ("" = sem rede). Muda quando o computador troca de internet.
  try: result = net.`$`(net.getPrimaryIPAddr())
  except Exception: result = ""

const
  PRES_MAX = 512

type PresSlot = object
  usado: bool
  tam: int
  chave: array[24, char]
  online: bool
  t: float
  offT: int64

var presSlots: array[PRES_MAX, PresSlot]
var lockPres: Lock
var presDirty = false
initLock(lockPres)
var thrWebhook: Thread[void]
var webhookIniciado = false

proc presSet(chave: string, online: bool, offT: int64) =
  let k = chave[0 ..< min(chave.len, 23)]
  if k.len == 0: return
  acquire(lockPres)
  try:
    var idx = -1
    var livre = -1
    for i in 0 ..< PRES_MAX:
      if presSlots[i].usado:
        var igual = presSlots[i].tam == k.len
        if igual:
          for c in 0 ..< k.len:
            if presSlots[i].chave[c] != k[c]:
              igual = false
              break
        if igual:
          idx = i
          break
      elif livre < 0: livre = i
    if idx < 0:
      idx = if livre >= 0: livre else: 0
      presSlots[idx].usado = true
      presSlots[idx].tam = k.len
      presSlots[idx].offT = 0
      for c in 0 ..< k.len: presSlots[idx].chave[c] = k[c]
    presSlots[idx].online = online
    presSlots[idx].t = epochTime()
    presDirty = true
    if offT > 0: presSlots[idx].offT = offT
  finally:
    release(lockPres)

proc presGet(chave: string, online: var bool, t: var float, offT: var int64): bool =
  let k = chave[0 ..< min(chave.len, 23)]
  if k.len == 0: return false
  acquire(lockPres)
  try:
    for i in 0 ..< PRES_MAX:
      if presSlots[i].usado and presSlots[i].tam == k.len:
        var igual = true
        for c in 0 ..< k.len:
          if presSlots[i].chave[c] != k[c]:
            igual = false
            break
        if igual:
          online = presSlots[i].online
          t = presSlots[i].t
          offT = presSlots[i].offT
          return true
  finally:
    release(lockPres)
  false

proc presConsumirDirty(): bool =
  acquire(lockPres)
  try:
    result = presDirty
    presDirty = false
  finally:
    release(lockPres)

var msgDirty = false

proc msgSinalizar() =
  acquire(lockPres)
  try:
    msgDirty = true
  finally:
    release(lockPres)

proc msgConsumirDirty(): bool =
  acquire(lockPres)
  try:
    result = msgDirty
    msgDirty = false
  finally:
    release(lockPres)

var statusDirty = false

proc statusSinalizar() =
  acquire(lockPres)
  try:
    statusDirty = true
  finally:
    release(lockPres)

proc statusConsumirDirty(): bool =
  acquire(lockPres)
  try:
    result = statusDirty
    statusDirty = false
  finally:
    release(lockPres)

proc textoDoCache(ids: openArray[string], agora: float): string =
  var melhorT = 0.0
  for id in ids:
    var dig = ""
    for c in parteUsuario(id):
      if c in Digits: dig.add c
    var on0 = false
    var t0 = 0.0
    var off0 = 0'i64
    if presGet(dig, on0, t0, off0) and t0 > melhorT:
      melhorT = t0
      if on0:
        result = if agora - t0 < 180.0: "online" else: ""
      elif off0 > 0:
        result = formatarVistoPorUltimo(off0)

proc idDoEvento(n: JsonNode): string =
  if n.isNil: return ""
  case n.kind
  of JString: return n.getStr()
  of JObject:
    for k in ["_serialized", "user", "id"]:
      if n.hasKey(k):
        let v = idDoEvento(n{k})
        if v.len > 0: return v
  else: discard
  ""
