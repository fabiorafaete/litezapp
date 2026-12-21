## Starts and stops the WhatsApp session, pairs the phone and reads the account and privacy settings.

import std/[os, strutils]
import protobuf_mini, i18n, neonize_dll, neonize_events

const
  SUB_EVENTOS = [
    1'u8,   # QREv
    2'u8,   # PairStatusEv
    3'u8,   # ConnectedEv
    6'u8,   # LoggedOutEv
    7'u8,   # StreamReplacedEv
    8'u8,   # TemporaryBanEv
    9'u8,   # ConnectFailureEv
    10'u8,  # ClientOutdatedEv
    12'u8,  # DisconnectedEv
    13'u8,  # HistorySyncEv
    17'u8,  # MessageEv
    18'u8,  # ReceiptEv
    19'u8,  # ChatPresenceEv (digitando / gravando áudio)
    20'u8,  # PresenceEv (online / visto por último de quem foi assinado)
    21'u8,  # JoinedGroupEv
    22'u8,  # GroupInfoEv
    25'u8,  # PrivacySettingsEv
    27'u8,  # OfflineSyncCompletedEv
    30'u8,  # BlocklistEv (bloqueio feito no celular)
    44'u8,  # UndecryptableMessageEv
    46'u8,  # ChatArchiveEv
    47'u8,  # ChatPinEv
    48'u8,  # ChatMuteEv
    49'u8,  # ChatMarkAsReadEv
    51'u8,  # ChatDeleteEv
    52'u8,  # MessageDeleteForMeEv
    53'u8,  # MessageStarEv
    54'u8,  # ChatClearEv
    55'u8,  # AppStateEv (trancar/destrancar conversa no celular: índice "lock")
    56'u8,  # AppStateSyncCompleteEv
    58'u8,  # ContactSyncEv
    59'u8,  # PushNameEv
    100'u8, # LiteZapp: mensagem agendada que o servidor publicou (litezapp_agendar.go)
    101'u8  # LiteZapp: chave de uma mensagem agendada por outra pessoa (litezapp_agendar.go)
  ]

var
  thrGo: Thread[cstring]
  goRodando* {.volatile.} = false

proc workerNeonize(dbCstr: cstring) {.thread.} =
  {.gcsafe.}:
    let devProps = codificarDeviceProps("LiteZapp", 7'i32)   # 7 = DESKTOP: o celular mostra o nome (0 = "Outro dispositivo")
    var sub = SUB_EVENTOS
    let pDev = if devProps.len > 0: unsafeAddr devProps[0] else: nil
    let errPtr = fnNeonize(
      dbCstr,
      cstring(GO_UUID),
      nil, 0'i32,
      0'i32,
      cstring("ERROR"),
      cbQr, cbLogin, cbEvent, cbLog,
      addr sub[0], cint(sub.len),
      pDev, cint(devProps.len),
      nil, 0'i32,
      nil
    )
    if dbCstr != nil: deallocShared(dbCstr)
    let errMsg = lerCStrEFree(errPtr)
    let srcPtr = if errMsg.len > 0: unsafeAddr errMsg[0] else: nil
    enfileirarRaw(cint(ord(nekSaiu)), 0'i32, cint(errMsg.len), srcPtr, csize_t(errMsg.len))
    goRodando = false

proc iniciarNeonize*(dbPath: string, erro: var string, limparFila: bool = false): bool =
  ## `limparFila` só no login (QR/telefone). Ao reconectar uma sessão salva, os eventos que
  ## ainda estão na fila já foram confirmados ao WhatsApp e não voltam: precisam ser gravados.
  if not carregarDllNeonize(erro): return false
  if goRodando: return true
  if limparFila: limparFilaNeonize()
  let pasta = parentDir(dbPath)
  if pasta.len > 0 and not dirExists(pasta):
    createDir(pasta)
  let buf = cast[cstring](allocShared0(dbPath.len + 1))
  if dbPath.len > 0:
    copyMem(buf, unsafeAddr dbPath[0], dbPath.len)
  goRodando = true
  createThread(thrGo, workerNeonize, buf)
  true

proc neonizeParar*() =
  if dllHandle != nil and fnStop != nil and goRodando:
    try: fnStop(cstring(GO_UUID))
    except: discard
    for _ in 0 ..< 40:
      if not goRodando: break
      winSleep(50'u32)

proc neonizeDesconectarSocket*() =
  ## Fecha só o socket (Disconnect): nada novo chega, mas o laço de eventos da DLL continua
  ## entregando o que já recebeu. Usar antes de `neonizeParar` para não perder esses eventos.
  if dllHandle != nil and fnDisconnect != nil and goRodando:
    try: fnDisconnect(cstring(GO_UUID))
    except: discard

proc neonizeConectado*(): bool =
  if dllHandle == nil or fnIsConnected == nil or not goRodando: return false
  try: fnIsConnected(cstring(GO_UUID))
  except: false

proc neonizeLogado*(): bool =
  if dllHandle == nil or fnIsLoggedIn == nil or not goRodando: return false
  try: fnIsLoggedIn(cstring(GO_UUID))
  except: false

proc neonizeLogout*(): string =
  if dllHandle == nil or fnLogout == nil: return t("Neonize não carregada.", "Neonize isn't loaded.", "Neonize no está cargada.")
  lerCStrEFree(fnLogout(cstring(GO_UUID)))

proc neonizeParearTelefone*(fone: string, showPush: bool = true): PbPairPhoneRet =
  if dllHandle == nil or fnPairPhone == nil:
    return PbPairPhoneRet(erro: t("Neonize não carregada.", "Neonize isn't loaded.", "Neonize no está cargada."))
  let limpa = fone.multiReplace(("+", ""), (" ", ""), ("-", ""), ("(", ""), (")", ""))
  # The server accepts only "Browser (OS)" with a common browser: anything else is "400 bad-request". The name the
  # phone shows for this computer after pairing is the one of DeviceProps (LiteZapp).
  let params = codificarPairPhoneParams(limpa, showPush, 1'i32, "Chrome (Windows)")   # 1 = Chrome
  let pParams = if params.len > 0: unsafeAddr params[0] else: nil
  let raw = lerBytesRet(fnPairPhone(cstring(GO_UUID), pParams, cint(params.len)))
  if raw.len == 0:
    return PbPairPhoneRet(erro: t("Resposta vazia ao solicitar código de pareamento.", "Empty response when requesting the pairing code.", "Respuesta vacía al solicitar el código de vinculación."))
  decodificarPairPhoneRet(raw)

proc neonizeGetMe*(): (bool, PbDevice) =
  var dev: PbDevice
  if dllHandle == nil or fnGetMe == nil: return (false, dev)
  let raw = lerBytesRet(fnGetMe(cstring(GO_UUID)))
  if raw.len == 0: return (false, dev)
  (true, decodificarDevice(raw))

proc neonizeGetPrivacySettings*(forcarServidor: bool = false): PbPrivacySettings =
  if dllHandle == nil:
    return PbPrivacySettings(erro: t("Neonize não carregada.", "Neonize isn't loaded.", "Neonize no está cargada."))
  if fnTryFetchPrivacySettings != nil:
    let raw = lerBytesRet(fnTryFetchPrivacySettings(cstring(GO_UUID), forcarServidor))
    if raw.len > 0:
      return decodificarTryFetchPrivacySettingsRet(raw)
  if fnGetPrivacySettings != nil:
    let raw = lerBytesRet(fnGetPrivacySettings(cstring(GO_UUID)))
    if raw.len > 0:
      return decodificarPrivacySettings(raw)
  PbPrivacySettings(erro: t("GetPrivacySettings indisponível.", "GetPrivacySettings unavailable.", "GetPrivacySettings no disponible."))
