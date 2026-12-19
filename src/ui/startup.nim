## Startup steps that do not depend on the state of the main window.
import winim/lean
import acessibilidade, audio, config, i18n, modelo_transcricao, protocolowhatsapp, registro, transcricao
import atualizadorapp

proc registerWhatsAppLinks*() =
  let protocolo = registrarProtocoloWhatsApp()
  if protocolo.len > 0: escreverLog("LINKS whatsapp: " & protocolo)

proc warnAboutRolledBackUpdate*() =
  ## The last update failed to start and the earlier version came back: tells the user.
  if atualizadorapp.verificarRollbackPendente():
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
