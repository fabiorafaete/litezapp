## What an older version saved with names in Portuguese goes on being the person's: session, choices and sounds.
import std/[os, strutils, times, unittest]
import app_data, config, shortcut_rules, config_rules, media_storage, saved_names, session_files, sounds

suite "names saved by an older version":
  let root = getTempDir() / "litezapp_test_saved_names"
  let before = getEnv("LOCALAPPDATA")
  setup:
    removeDir(root)
    putEnv("LOCALAPPDATA", root)
    createDir(dirDados() / "sessao")
  teardown:
    putEnv("LOCALAPPDATA", before)
    removeDir(root)

  proc put(name, content: string) = writeFile(dirDados() / name, content)

  test "the session, with its journal, is still signed in":
    put("sessao" / "sessao.db", "database")
    put("sessao" / "sessao.db-wal", "journal")
    put("sessao" / "sessao_pareada.flag", "pareado")
    check renameSavedFiles(dirDados())
    check sessionDatabase() == dirDados() / "session" / "session.db"
    check readFile(sessionDatabase()) == "database" and readFile(sessionDatabase() & "-wal") == "journal"
    check hasSavedSession(Config())
    check not dirExists(dirDados() / "sessao")
    check renameSavedFiles(dirDados())       # nothing left to do

  test "stopped in the middle: the next start finishes":
    put("sessao" / "sessao.db", "database")
    put("sessao" / "session.db-wal", "journal")
    put("sessao" / "sessao_pareada.flag", "pareado")
    check renameSavedFiles(dirDados())
    check readFile(sessionDatabase()) == "database" and readFile(sessionDatabase() & "-wal") == "journal"

  test "Windows did not let the database be renamed: the old one is used, with its journal":
    put("sessao" / "sessao.db", "database")
    put("sessao" / "sessao.db-wal", "journal")
    put("sessao" / "sessao_pareada.flag", "pareado")
    let inUse = open(dirDados() / "sessao" / "sessao.db", fmRead)
    let renamed = renameSavedFiles(dirDados())
    check sessionDatabase().fileExists and readFile(sessionDatabase() & "-wal") == "journal"
    check hasSavedSession(Config())
    inUse.close()
    check (not renamed) and renameSavedFiles(dirDados())
    check readFile(sessionDatabase()) == "database" and readFile(sessionDatabase() & "-wal") == "journal"

  test "signed in again in an older version: the newer session counts, and the other is kept":
    createDir(dirDados() / "session")
    put("session" / "session.db", "first")
    put("session" / "paired.flag", "paired")
    put("sessao" / "sessao.db", "second")
    put("sessao" / "sessao_pareada.flag", "pareado")
    setLastModificationTime(dirDados() / "session" / "paired.flag", getTime() - initDuration(hours = 1))
    check renameSavedFiles(dirDados())
    check readFile(sessionDatabase()) == "second" and hasSavedSession(Config())
    check readFile(dirDados() / "session.replaced1" / "session.db") == "first"

  test "an older version was only opened: the session in use stays":
    createDir(dirDados() / "session")
    put("session" / "session.db", "first")
    put("session" / "paired.flag", "paired")
    put("sessao" / "sessao.db", "empty")
    check renameSavedFiles(dirDados())
    check readFile(sessionDatabase()) == "first"

  test "general choices are read and saved in English":
    put("config.cfg", "idioma=es\nidioma_escolhido=1\nminimizar_bandeja_ao_fechar=0\nconfirmar_antes_sair=1\n" &
        "tema=escuro\nverificar_atualizacoes_auto=0\nmostrar_notificacao_mensagem=0\nbaixar_midias_auto=1\n" &
        "video_na_conversa=1\ndispositivo_saida_id=OUT=1\ndispositivo_entrada_id=IN\nvelocidade_audio=1.50\n" &
        "velocidade_midia=2.00\natalho_mostrar=3,76\nauto_download_skip=video\naudio_split=1\n")
    proc same() =
      config.carregarConfig()
      check idioma() == idEs and tema() == temEscuro and dispositivoSaidaId() == "OUT=1" and dispositivoEntradaId() == "IN"
      check not minimizarBandejaAoFechar() and confirmarAntesSair() and not verificarAtualizacoesAuto()
      check not mostrarNotificacaoMensagem() and baixarMidiasAuto() and videoNaConversa()
      check velocidadeAudio() == 1.5 and velocidadeMidia() == 2.0 and shortcutsOf(saShowWindow) == @[combo(3, 76)]
      check autoDownloadSkip() == {cmVideo}
    same()
    salvarConfig()
    var keys: seq[string]
    for key, value in generalSettings(readFile(dirDados() / "config.cfg")): keys.add key
    check "theme" in keys and "tema" notin keys and "language_chosen" in keys
    same()

  test "what the unread count counts is saved":
    config.carregarConfig()
    check unreadCount() == ucMessages
    setUnreadCount(ucChats)
    config.carregarConfig()
    check unreadCount() == ucChats

  test "transcript choices are read and saved in English":
    put("config_conversas.cfg", "transcricao.modo=manualmente\ntranscricao.idioma=en\ntranscricao.qualidade=alta\n" &
        "transcricao.motor=gemini\ntranscricao.auto=todas\ntranscricao.auto.conversas=1@c.us,2@g.us\n" &
        "notif.mensagens.sons=0\nnotif.grupos.previas=0\n")
    check renameSavedFiles(dirDados())
    proc same() =
      let c = carregarConfigApp(forcarDisco = true)
      check c.transcricaoModo == mtManualmente and c.transcricaoIdioma == "en" and c.transcricaoQualidade == "high"
      check c.transcricaoMotor == "gemini" and c.transcreveSozinha("other", true)
      check c.transcreverConversas == @["1@c.us", "2@g.us"]
      check not c.notifMensagens.sons and c.notifGrupos.sons and not c.notifGrupos.previas
    same()
    check salvarConfigApp(carregarConfigApp())
    check "transcription.quality=high" in readFile(dirDados() / "chat_settings.cfg")
    same()

  test "sounds keep the volume, the file and what is off":
    put("sons.cfg", "volume=40\nvolume_ligacao=60\nmensagem=new-message-1.wav\ngrupo.ativo=0\nmudo.ativo=0\n")
    check renameSavedFiles(dirDados())
    proc same() =
      carregarConfigSons()
      check volumeSons() == 40 and volumeLigacao() == 60 and arquivoDoSom(sMensagem) == "new-message-1.wav"
      check not somAtivo(sGrupo) and not somAtivo(sMudo) and somAtivo(sMensagem)
    same()
    salvarConfigSons()
    check "group.enabled=0" in readFile(dirDados() / "sounds.cfg")
    same()
