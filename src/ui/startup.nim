## Startup steps that do not depend on the state of the main window.
import std/[os, strutils]
import winim/lean
import accessibility, audio, config, i18n, transcription_model, whatsapp_protocol, app_log, transcription
import app_updater, db_sqlcipher, neonize_dll

proc registerWhatsAppLinks*() =
  let protocolo = registrarProtocoloWhatsApp()
  if protocolo.len > 0: escreverLog("LINKS whatsapp: " & protocolo)

proc finishUpdateIfStartedByIt*(): bool =
  ## False = this is a new version that cannot run here: it must end, and the earlier one puts itself back.
  if paramCount() < 2 or paramStr(1) != UPDATED_FLAG: return true
  let oldPid = try: parseInt(paramStr(2)) except ValueError: return true
  var problem = carregarApi()
  if problem.len == 0: discard carregarDllNeonize(problem)
  if problem.len > 0:
    escreverLog("UPDATE: this version cannot run: " & problem)
    return false
  finishUpdate(oldPid)
  true

proc warnAboutRolledBackUpdate*() =
  ## The last update failed to start and the earlier version came back: tells the user.
  if paramCount() >= 1 and paramStr(1) == ROLLED_BACK_FLAG:
    falar(t("A atualização anterior não conseguiu iniciar; a versão anterior foi restaurada.",
      "The previous update couldn't start; the earlier version was restored.",
      "La actualización anterior no pudo iniciar; se restauró la versión anterior."))
    discard MessageBoxW(0,
      t("A atualização do LiteZapp não conseguiu iniciar corretamente.\n\n" &
        "A versão anterior foi restaurada automaticamente. Você pode continuar usando o LiteZapp normalmente.",
        "The LiteZapp update couldn't start correctly.\n\n" &
        "The earlier version was restored automatically. You can keep using LiteZapp as usual.",
        "La actualización de LiteZapp no pudo iniciar bien.\n\n" &
        "La versión anterior se restauró sola. Puedes seguir usando LiteZapp con normalidad."),
      t("Atualização revertida", "Update rolled back", "Actualización revertida"),
      MB_OK or MB_ICONINFORMATION)

proc applySavedSoundDevices*() =
  # Aplica os dispositivos escolhidos em Configurações > Dispositivos de Som (precisa vir depois
  # de preaquecerMotorAudio, que é quem cria o motor de reprodução).
  let dispSaida = config.dispositivoSaidaId()
  if dispSaida.len > 0 and not definirDispositivoSaida(dispSaida):
    config.definirDispositivoSaidaId("")   # não existe mais: não insiste nas próximas inicializações
  definirDispositivoEntrada(config.dispositivoEntradaId())

proc prepareTranscriptionModel*(hwnd: HWND) =
  discard adotarModeloJaBaixado()
  if transcricaoAtivaNasConfigs() and not transcricaoOnlineEscolhida() and not temModeloTranscricao():
    discard garantirModeloTranscricao(hwnd)
