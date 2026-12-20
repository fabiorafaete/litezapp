## Protobuf wire format: the few read and write operations that the other pb_ modules use.

proc addVarint*(buf: var string, v: uint64) =
  var x = v
  while x >= 0x80'u64:
    buf.add char((x and 0x7F'u64) or 0x80'u64)
    x = x shr 7
  buf.add char(x and 0x7F'u64)

proc addTag*(buf: var string, campo, wireType: int) {.inline.} =
  addVarint(buf, uint64((campo shl 3) or (wireType and 7)))

proc addStr*(buf: var string, campo: int, s: string) =
  addTag(buf, campo, 2)
  addVarint(buf, uint64(s.len))
  if s.len > 0:
    buf.add s

proc addU32*(buf: var string, campo: int, v: uint32) =
  addTag(buf, campo, 0)
  addVarint(buf, uint64(v))

proc addI32*(buf: var string, campo: int, v: int32) =
  addTag(buf, campo, 0)
  addVarint(buf, cast[uint64](int64(v)))

proc addI64*(buf: var string, campo: int, v: int64) =
  addTag(buf, campo, 0)
  addVarint(buf, cast[uint64](v))

proc addFixed32*(buf: var string, campo: int, v: uint32) =
  addTag(buf, campo, 5)
  for i in 0 .. 3: buf.add char((v shr (8 * i)) and 0xFF)

proc addMsgField*(buf: var string, campo: int, payload: string) =
  addTag(buf, campo, 2)
  addVarint(buf, uint64(payload.len))
  if payload.len > 0:
    buf.add payload

proc addBool*(buf: var string, campo: int, v: bool) =
  addTag(buf, campo, 0)
  addVarint(buf, if v: 1'u64 else: 0'u64)

proc lerVarint*(buf: string, pos: var int): uint64 =
  var shift = 0
  while pos < buf.len:
    let b = uint64(ord(buf[pos]))
    inc pos
    result = result or ((b and 0x7F'u64) shl shift)
    if (b and 0x80'u64) == 0:
      return result
    shift += 7
    if shift >= 64:
      break

proc lerSlice*(buf: string, pos: var int): string =
  let tamanho = int(lerVarint(buf, pos))
  if tamanho <= 0 or pos + tamanho > buf.len:
    pos = min(buf.len, pos + max(0, tamanho))
    return ""
  result = buf[pos ..< pos + tamanho]
  pos += tamanho

proc pularCampo*(buf: string, pos: var int, wireType: int) =
  case wireType
  of 0: discard lerVarint(buf, pos)
  of 1: pos = min(buf.len, pos + 8)
  of 2:
    let n = int(lerVarint(buf, pos))
    pos = min(buf.len, pos + max(0, n))
  of 5: pos = min(buf.len, pos + 4)
  else: pos = buf.len

proc lerTag*(buf: string, pos: var int, campo, wireType: var int): bool =
  if pos >= buf.len: return false
  let tag = lerVarint(buf, pos)
  campo = int(tag shr 3)
  wireType = int(tag and 7'u64)
  campo > 0

proc decodificarStrCampoN*(buf: string, alvo: int): string =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == alvo and wt == 2: return lerSlice(buf, pos)
    pularCampo(buf, pos, wt)

proc decodificarBoolCampo1*(buf: string): bool =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 0: result = lerVarint(buf, pos) != 0
    else: pularCampo(buf, pos, wt)

proc decodificarStrCampo1*(buf: string): string =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2: return lerSlice(buf, pos)
    else: pularCampo(buf, pos, wt)

proc decodificarStrErro*(buf: string, campoTexto, campoErro: int): tuple[texto, erro: string] =
  ## Retornos simples "texto + erro" (GetGroupInviteLinkReturnFunction: InviteLink = 1, Error = 2).
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == campoTexto and wt == 2: result.texto = lerSlice(buf, pos)
    elif campo == campoErro and wt == 2: result.erro = lerSlice(buf, pos)
    else: pularCampo(buf, pos, wt)

proc campoBytes*(buf: string, alvo: int): string =
  ## Os bytes do primeiro campo `alvo` (tipo 2) de uma mensagem protobuf; "" se não houver.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == alvo and wt == 2: return lerSlice(buf, pos)
    pularCampo(buf, pos, wt)

proc codificarArrayString*(xs: seq[string]): string =
  ## Neonize ArrayString: data (1, repetido).
  result = ""
  for x in xs: addStr(result, 1, x)

proc readNumber*(buf: string, field: int): int64 =
  ## Number or yes/no of a field, 0 when it did not come.
  var pos = 0
  var f, wt: int
  while lerTag(buf, pos, f, wt):
    if f == field and wt == 0: result = cast[int64](lerVarint(buf, pos))
    else: pularCampo(buf, pos, wt)
