import std/[unittest, os]
import config, i18n, config_rules

suite "configregras":
  test "valores padrão":
    let cfg = configPadrao()
    check cfg.transcricaoModo == mtNunca
    check cfg.transcricaoIdioma == "pt"
    check resumoTranscricao(cfg) == "Nunca · Português · Qualidade nenhuma"
    check cfg.transcricaoMotor == "local"
    check cfg.transcricaoAuto == "off"
    check cfg.transcreverConversas.len == 0
    check cfg.notifMensagens.sons
    check cfg.notifMensagens.alertas
    check cfg.notifMensagens.previas
    check cfg.notifGrupos.sons
    check cfg.notifGrupos.alertas
    check cfg.notifGrupos.previas

  test "tabela completa dos 16 idiomas do whisper":
    check IDIOMAS_TRANSCRICAO.len == 16
    check nomeIdiomaPorCodigo("pt") == "Português"
    check nomeIdiomaPorCodigo("en") == "English"
    check nomeIdiomaPorCodigo("uk") == "Українська"
    check nomeIdiomaPorCodigo("ar") == "العربية"
    check nomeIdiomaPorCodigo("hi") == "हिन्दी"
    check nomeIdiomaPorCodigo("ja") == "日本語"
    check nomeIdiomaPorCodigo("ko") == "한국어"
    check nomeIdiomaPorCodigo("zh") == "中文"
    check codigoIdiomaValido("inexistente") == "pt"

  test "persistência e leitura em disco":
    let arq = getTempDir() / "litezapp_test_config.cfg"
    if fileExists(arq): removeFile(arq)
    caminhoConfigPersonalizado = arq
    try:
      var cfg = configPadrao()
      cfg.transcricaoModo = mtManualmente
      cfg.transcricaoIdioma = "es"
      cfg.transcricaoMotor = "grok"
      cfg.notifMensagens.sons = false
      cfg.notifGrupos.previas = false
      cfg.transcricaoAuto = "off"
      cfg.transcreverConversas = @["5511999999999@s.whatsapp.net"]
      check salvarConfigApp(cfg)

      let lida = carregarConfigApp(forcarDisco = true)
      check lida.transcricaoModo == mtManualmente
      check lida.transcricaoIdioma == "es"
      check lida.transcricaoMotor == "grok"
      check resumoTranscricao(lida) == "Manualmente · Español · Grok"
      check lida.transcricaoAuto == "off"
      check lida.transcreverConversas == @["5511999999999@s.whatsapp.net"]
      check not transcreveSozinha(lida, "1234@g.us", grupo = true)
      check transcreveSozinha(lida, "5511999999999@s.whatsapp.net", grupo = false)
      check not transcreveSozinha(lida, "5511888888888@s.whatsapp.net", grupo = false)
      check not lida.notifMensagens.sons
      check lida.notifMensagens.alertas
      check lida.notifMensagens.previas
      check lida.notifGrupos.sons
      check lida.notifGrupos.alertas
      check not lida.notifGrupos.previas
    finally:
      caminhoConfigPersonalizado = ""
      if fileExists(arq): removeFile(arq)

  test "textos das configurações nos três idiomas":
    let antes = config.idiomaUi
    try:
      var cfg = configPadrao()
      config.idiomaUi = idPt.ord
      check nomeMotorCurto("local") == "No computador"
      check nomeQualidadeTranscricao(1) == "Média — leve"
      config.idiomaUi = idEn.ord
      check resumoTranscricao(cfg) == "Never · Português · Quality none"
      check nomeMotorCurto("local") == "On this computer"
      check nomeQualidadeCurto("medium") == "Medium"
      check rotuloModoTranscricao(mtManualmente) == "Manually"
      config.idiomaUi = idEs.ord
      check resumoTranscricao(cfg) == "Nunca · Português · Calidad ninguna"
      check nomeQualidadeTranscricao(2) == "Alta — pesada"
      check nomeMotorTranscricao(1) == "Gemini (Google, en línea)"
    finally:
      config.idiomaUi = antes
