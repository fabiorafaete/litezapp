## Pairing, device, own identity and privacy settings.

import pb_jid, pb_wire

type
  PbPairStatus* = object
    id*: PbJid
    status*: int32  ## 1 = ERROR, 2 = SUCCESS
    erro*: string

  PbDevice* = object
    jid*: PbJid
    lid*: PbJid
    platform*: string
    businessName*: string
    pushName*: string
    initialized*: bool

  PbGetJidRet* = object
    erro*: string
    jid*: PbJid

  PbPairPhoneRet* = object
    code*: string
    erro*: string

  PbPrivacySettings* = object
    groupAdd*: int32
    lastSeen*: int32
    status*: int32
    profile*: int32
    readReceipts*: int32   ## 1=UNDEFINED, 2=ALL, 3=CONTACTS, ..., 7=NONE
    callAdd*: int32
    online*: int32
    erro*: string

  PbPrivacySettingsEv* = object
    settings*: PbPrivacySettings
    readReceiptsChanged*: bool

proc codificarDeviceProps*(osNome: string = "liteZapp", platformType: int32 = 0): string =
  ## DeviceProps: 1=os, 3=platformType (0 = UNKNOWN/app customizado), 4=requireFullSync, 5=historySyncConfig
  result = ""
  addStr(result, 1, osNome)
  addI32(result, 3, platformType)
  addBool(result, 4, true)
  var hsc = ""
  addU32(hsc, 1, 1095'u32)  # fullSyncDaysLimit
  addU32(hsc, 2, 1024'u32)  # fullSyncSizeMbLimit
  addU32(hsc, 3, 2048'u32)  # storageQuotaMb
  addBool(hsc, 4, true)     # inlineInitialPayloadInE2EeMsg
  addU32(hsc, 5, 90'u32)    # recentSyncDaysLimit
  addBool(hsc, 6, true)     # supportCallLogHistory
  addBool(hsc, 8, true)     # supportCagReactionsAndPolls
  addBool(hsc, 11, true)    # supportHostedGroupMsg
  addStr(result, 5, hsc)

proc codificarPairPhoneParams*(fone: string, showPush: bool = true,
                               clientType: int32 = 3,
                               clientDisplayName: string = "Firefox (Linux)"): string =
  result = ""
  addStr(result, 1, fone)
  addBool(result, 2, showPush)
  addI32(result, 3, clientType)
  addStr(result, 4, clientDisplayName)

proc decodificarPairStatus*(buf: string): PbPairStatus =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.id = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 4:
      if wt == 0: result.status = int32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 5:
      if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarPairPhoneRet*(buf: string): PbPairPhoneRet =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.code = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarDevice*(buf: string): PbDevice =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.jid = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.lid = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 2: result.platform = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 4:
      if wt == 2: result.businessName = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 5:
      if wt == 2: result.pushName = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 6:
      if wt == 0: result.initialized = lerVarint(buf, pos) != 0 else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarGetJidRet*(buf: string): PbGetJidRet =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.jid = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarPrivacySettings*(buf: string): PbPrivacySettings =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 0: result.groupAdd = int32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 0: result.lastSeen = int32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 0: result.status = int32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 4:
      if wt == 0: result.profile = int32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 5:
      if wt == 0: result.readReceipts = int32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 6:
      if wt == 0: result.callAdd = int32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 7:
      if wt == 0: result.online = int32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarTryFetchPrivacySettingsRet*(buf: string): PbPrivacySettings =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result = decodificarPrivacySettings(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarPrivacySettingsEv*(buf: string): PbPrivacySettingsEv =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.settings = decodificarPrivacySettings(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 6:
      if wt == 0: result.readReceiptsChanged = lerVarint(buf, pos) != 0 else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)
