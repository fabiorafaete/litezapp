import std/[unittest, os]
import configregras

suite "configregras":
  test "valores padrão":
    let cfg = configPadrao()
    check cfg.transcricaoModo == mtNunca
    check cfg.transcricaoIdioma == "pt"
    check resumoTranscricao(cfg) == "Nunca · Português · Offline, no computador (Whisper)"
    check cfg.transcricaoMotor == moLocal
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
      cfg.transcricaoMotor = moGroq
      cfg.notifMensagens.sons = false
      cfg.notifGrupos.previas = false
      check salvarConfigApp(cfg)

      let lida = carregarConfigApp(forcarDisco = true)
      check lida.transcricaoModo == mtManualmente
      check lida.transcricaoIdioma == "es"
      check lida.transcricaoMotor == moGroq
      check resumoTranscricao(lida) == "Manualmente · Español · Online: Groq"
      check not lida.notifMensagens.sons
      check lida.notifMensagens.alertas
      check lida.notifMensagens.previas
      check lida.notifGrupos.sons
      check lida.notifGrupos.alertas
      check not lida.notifGrupos.previas
    finally:
      caminhoConfigPersonalizado = ""
      if fileExists(arq): removeFile(arq)

  test "regras de notificação: som, alerta e prévia por tipo de conversa":
    var cfg = configPadrao()
    check regraNotificacao(cfg, false).sons
    check textoDaNotificacao(cfg, false, "Ana: oi") == "Ana: oi"
    cfg.notifGrupos.previas = false
    cfg.notifMensagens.alertas = false
    check textoDaNotificacao(cfg, true, "Bia: segredo") == TEXTO_SEM_PREVIA
    check textoDaNotificacao(cfg, false, "Ana: oi") == "Ana: oi"
    check not regraNotificacao(cfg, false).alertas
    check regraNotificacao(cfg, true).alertas
