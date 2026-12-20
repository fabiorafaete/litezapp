## Answers of the DLL when it sends, builds, uploads or downloads something.

import pb_wire

type
  PbBuildMessageRet* = object
    erro*: string
    msgBytes*: string

  PbDownloadRet* = object
    dados*: string
    erro*: string

  PbSendMessageRet* = object
    erro*: string
    id*: string
    timestamp*: int64

  PbUploadRet* = object
    erro*, url*, directPath*, mediaKey*, fileEncSha256*, fileSha256*, sidecar*: string
    fileLength*: uint64

proc decodificarUploadRet*(buf: string): PbUploadRet =
  ## UploadReturnFunction: 1 = UploadResponse, 2 = Error.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 2 and wt == 2: result.erro = lerSlice(buf, pos)
    elif campo == 1 and wt == 2:
      let ur = lerSlice(buf, pos)
      var p2 = 0
      var c2, w2: int
      while lerTag(ur, p2, c2, w2):
        if w2 == 2 and c2 in [1, 2, 4, 5, 6, 8]:
          let v = lerSlice(ur, p2)
          case c2
          of 1: result.url = v
          of 2: result.directPath = v
          of 4: result.mediaKey = v
          of 5: result.fileEncSha256 = v
          of 8: result.sidecar = v
          else: result.fileSha256 = v
        elif c2 == 7 and w2 == 0: result.fileLength = lerVarint(ur, p2)
        else: pularCampo(ur, p2, w2)
    else: pularCampo(buf, pos, wt)

proc decodificarSendResponse(buf: string): tuple[ts: int64, id: string] =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 0: result.ts = cast[int64](lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.id = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarSendMessageRet*(buf: string): PbSendMessageRet =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2:
        let sr = decodificarSendResponse(lerSlice(buf, pos))
        result.timestamp = sr.ts
        result.id = sr.id
      else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarBuildMessageRet*(buf: string): PbBuildMessageRet =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.msgBytes = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarDownloadRet*(buf: string): PbDownloadRet =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.dados = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)
