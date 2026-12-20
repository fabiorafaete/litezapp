import std/[unittest, strutils]
import config, i18n, message_status, transfer_progress, status_rules, contact_rules

template inLanguage(language: Idioma, body: untyped) =
  let previous = config.idiomaUi
  config.idiomaUi = language.ord
  try:
    body
  finally:
    config.idiomaUi = previous

suite "textos de status, duração e progresso":
  test "português continua igual":
    inLanguage idPt:
      check textoDuracao(0) == ""
      check textoDuracao(1) == "1 segundo"
      check textoDuracao(65) == "1 minuto e 5 segundos"
      check formatarDuracaoFalada(0) == "0 segundos"
      check formatarDuracaoFalada(120) == "2 minutos"
      check textoStatus(false, ACK_ENTREGUE, "15:03") == "entregue às 15:03"
      check textoStatus(true, ACK_ENVIADA, "") == "enviada"
      check textoStatus(false, ACK_ENVIADA, "") == "enviado"
      check textoStatus(false, ACK_FALHA, "") == "falha no envio"
      check textoEta(25.0) == "faltam 25 segundos"
      check textoEta(80.0) == "falta 1 minuto e 20 segundos"
      check textoProgresso(true, 45, "faltam 10 segundos", 12_000_000, 27_000_000) ==
        "Baixando: 45% (11,4 MB de 25,7 MB), faltam 10 segundos"
      check textoProgresso(false, 100, "") == "Enviando: 100% concluído"
      check textoContagemContatos(2) == "2 contatos."

  test "inglês":
    inLanguage idEn:
      check textoDuracao(1) == "1 second"
      check textoDuracao(65) == "1 minute and 5 seconds"
      check formatarDuracaoFalada(0) == "0 seconds"
      check textoStatus(false, ACK_ENTREGUE, "15:03") == "delivered at 15:03"
      check textoStatus(true, ACK_LIDA, "") == "read"
      check textoStatus(false, ACK_PENDENTE, "") == "sending pending"
      check textoEta(25.0) == "25 seconds left"
      check textoEta(80.0) == "1 minute and 20 seconds left"
      check textoProgresso(true, 45, "25 seconds left", 12_000_000, 27_000_000) ==
        "Downloading: 45% (11.4 MB of 25.7 MB), 25 seconds left"
      check textoProgresso(false, 100, "") == "Sending: 100% complete"
      check statusColorName(0) == "dark green"
      check statusFontName(1) == "serif"
      check textoContagemContatos(1) == "1 contact."

  test "espanhol":
    inLanguage idEs:
      check textoDuracao(65) == "1 minuto y 5 segundos"
      check textoStatus(false, ACK_ENTREGUE, "15:03") == "entregado a las 15:03"
      check textoStatus(true, ACK_REPRODUZIDA, "") == "reproducido"
      check textoEta(25.0) == "faltan 25 segundos"
      check textoEta(66.0) == "falta 1 minuto y 5 segundos"
      check textoProgresso(true, 45, "", -1) == "Descargando: 45% completado"
      check statusColorName(9) == "negro"
      check msgFormatoInvalidoStatus().startsWith("Este tipo de archivo")
