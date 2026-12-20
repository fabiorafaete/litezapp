import std/[unittest, os, osproc, strutils, math]
import opus_decoder, transcription, transcription_model, config_rules, message_tools, message_popup, online_transcription

suite "transcricao":
  test "reamostragem em memória 48kHz estéreo para 16kHz mono float32":
    var pcm = newSeq[int16](48000 * 2) # 1 segundo estéreo @ 48 kHz (onda senoidal 400 Hz)
    for i in 0 ..< 48000:
      let s = int16(8192.0 * sin(2.0 * PI * 400.0 * float64(i) / 48000.0))
      pcm[i * 2] = s
      pcm[i * 2 + 1] = s
    let saida = pcmInt16ParaMono16k(unsafeAddr pcm[0], 48000'u64, 2'u32, 48000'u32)
    check saida.len == 16000
    var pico = 0.0'f32
    for x in saida: pico = max(pico, abs(x))
    check pico > 0.80'f32 and pico <= 0.95'f32

  test "limite de threads para manter fluidez":
    # Só núcleos físicos, deixando um livre para a interface; o teto é o do modelo (6 no médio, 8 no alto).
    let cpus = countProcessors()
    let medio = threadsWhisperIdeal(0)
    let alto = threadsWhisperIdeal(1)
    check medio >= 1 and medio <= 6
    check alto >= medio and alto <= 8
    check medio <= max(1, cpus - 1)

  test "regra de visibilidade do menu Transcrever mídia (Ctrl+T)":
    let dirTmp = getTempDir() / "litezapp_test_cfg_tr"
    if dirExists(dirTmp): removeDir(dirTmp)
    createDir(dirTmp)
    let arqCfg = dirTmp / "cfg.cfg"
    caminhoConfigPersonalizado = arqCfg
    definirPastaModelosPersonalizada(dirTmp)
    try:
      var cfg = configPadrao()
      cfg.transcricaoModo = mtNunca
      check salvarConfigApp(cfg)
      check not transcricaoDisponivel()
      # Com a transcrição desligada ou sem o que ela precisa, o menu não oferece a opção.
      check amTranscrever notin acoesDisponiveis(@[MsgUi(id: "m0", remetente: "Ana", texto: "Mensagem de voz", ehAudio: true)], false)

      # Online sem chave salva: ainda indisponível (e não pede o modelo offline)
      caminhoChavesPersonalizado = dirTmp / "chaves.dat"
      cfg.transcricaoModo = mtManualmente
      cfg.transcricaoMotor = "grok"
      check salvarConfigApp(cfg)
      check not transcricaoDisponivel()
      check transcricaoOnlineEscolhida()
      cfg.transcricaoMotor = "local"

      # Só ativar na config não basta sem o modelo ggml-small-q8_0.bin
      cfg.transcricaoModo = mtManualmente
      cfg.transcricaoQualidade = "medium"
      check salvarConfigApp(cfg)
      check not transcricaoOnlineEscolhida()
      check not transcricaoDisponivel()

      # Cria modelo válido -> agora fica disponível
      var dadosModelo = newString(MODELOS_TRANSCRICAO[0].tamanhoMin.int + 16)
      dadosModelo[0] = 'l'; dadosModelo[1] = 'm'; dadosModelo[2] = 'g'; dadosModelo[3] = 'g'
      writeFile(dirTmp / MODELOS_TRANSCRICAO[0].arquivo, dadosModelo)
      check transcricaoDisponivel()

      let vozNaoTranscrita = MsgUi(id: "m1", remetente: "Ana", texto: "Mensagem de voz", ehAudio: true)
      check amTranscrever in acoesDisponiveis(@[vozNaoTranscrita], false)

      let audio = MsgUi(id: "m1a", remetente: "Ana", texto: "Áudio", tipo: "audio", ehAudio: true)
      check amTranscrever in acoesDisponiveis(@[audio], false)
      let video = MsgUi(id: "m1v", remetente: "Ana", texto: "Vídeo", tipo: "video")
      check amTranscrever notin acoesDisponiveis(@[video], false)

      let vozJaTranscrita = MsgUi(id: "m2", remetente: "Ana", texto: "Mensagem de voz", ehAudio: true, transcricao: "Oi, tudo bem?")
      check amTranscrever notin acoesDisponiveis(@[vozJaTranscrita], false)
      check amCopiar in acoesDisponiveis(@[vozJaTranscrita], false)
      check amCopiar notin acoesDisponiveis(@[vozNaoTranscrita], false)
      check textoParaCopiar(@[vozJaTranscrita]) == "Oi, tudo bem?"

      let vozTranscrevendo = MsgUi(id: "m2b", remetente: "Ana", texto: "Mensagem de voz", ehAudio: true, transcrevendo: true)
      check amTranscrever notin acoesDisponiveis(@[vozTranscrevendo], false)

      let msgTexto = MsgUi(id: "m3", remetente: "Ana", texto: "Olá", hora: "10:00", ehAudio: false)
      check amTranscrever notin acoesDisponiveis(@[msgTexto], false)
      check textoParaCopiar(@[vozJaTranscrita, msgTexto]).contains("Ana: Oi, tudo bem?")
    finally:
      caminhoConfigPersonalizado = ""
      caminhoChavesPersonalizado = ""
      definirPastaModelosPersonalizada("")
      if dirExists(dirTmp): removeDir(dirTmp)

  test "normalização, detecção de fala e limpeza do texto":
    var baixo = @[0.02'f32, -0.04'f32, 0.03'f32]
    normalizarFala16k(baixo)
    var pico = 0.0'f32
    for x in baixo: pico = max(pico, abs(x))
    check pico > 0.3'f32 and pico <= 0.9'f32

    let silencio = newSeq[float32](16000)
    check not audioTemFala(silencio)
    check limparTextoTranscricao("[Música]  olá , tudo bem ?  (risos) ") == "Olá, tudo bem?"
    check limparTextoTranscricao("é isso aí") == "É isso aí"

    # Filtro passa-alta (85 Hz) remove offset DC / zumbido e preserva fala de 400 Hz
    var comDc = newSeq[float32](16000)
    for i in 0 ..< comDc.len:
      comDc[i] = 0.25'f32 + 0.04'f32 * float32(sin(2.0 * PI * 400.0 * float64(i) / 16000.0))
    normalizarFala16k(comDc)
    var mediaFinal = 0.0'f64
    for x in comDc[1600 .. ^1]: mediaFinal += float64(x)
    mediaFinal /= float64(comDc.len - 1600)
    check abs(mediaFinal) < 0.01'f64

    # Aparo de silêncio nas pontas preserva a região com fala + margem de segurança
    var comBordas = newSeq[float32](48000) # 3 s: 1s silêncio + 1s fala + 1s silêncio
    for i in 16000 ..< 32000:
      comBordas[i] = 0.2'f32 * float32(sin(2.0 * PI * 400.0 * float64(i) / 16000.0))
    let aparado = apararSilencioBordas(comBordas)
    check aparado.len < 30000 and aparado.len >= 16000

    # Todos os 16 idiomas possuem prompt inicial e o PT usa português natural
    for item in IDIOMAS_TRANSCRICAO:
      check promptInicialParaIdioma(item.codigo).len > 0
    check promptInicialParaIdioma("pt").contains("português")
    let mem = memoriaSistemaMB()
    check mem.totalMB > 0
    check bestOfIdeal() in [1, 2]

  test "carregamento real de whisper.dll + ggml-small-q8_0.bin e fixação de idioma FFI":
    let pastaModelos = getCurrentDir() / "services" / "models"
    if not dirExists(getCurrentDir() / "services" / "lib") or
       not fileExists(pastaModelos / MODELOS_TRANSCRICAO[0].arquivo):
      skip()
    else:
      definirPastaModelosPersonalizada(pastaModelos)
      try:
        var api: WhisperApi
        var ctx: pointer = nil
        var erro = ""
        check garantirContextoWhisper(api, ctx, erro)
        check ctx != nil
        var amostras = newSeq[float32](16000) # 1s em 16 kHz com sinal não nulo para exercitar whisper_full
        for i in 0 ..< amostras.len:
          amostras[i] = if (i mod 32) < 16: 0.05'f32 else: -0.05'f32
        var texto = ""
        for cod in ["pt", "en", "es"]:
          discard executarWhisper(api, ctx, amostras, texto, erro, idioma = cod)
          check idiomaUsadoWhisper(api, ctx) == cod
        liberarApiWhisper(api, ctx)
        check ctx == nil
      finally:
        definirPastaModelosPersonalizada("")

suite "form of the online services":
  test "fields first, the file last and its bytes untouched":
    check multipartForm([("model", "m"), ("language", "pt")], "audio.ogg", "audio/ogg", "a\r\n\0b", "B") ==
      "--B\r\nContent-Disposition: form-data; name=\"model\"\r\n\r\nm\r\n" &
      "--B\r\nContent-Disposition: form-data; name=\"language\"\r\n\r\npt\r\n" &
      "--B\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.ogg\"\r\n" &
      "Content-Type: audio/ogg\r\n\r\na\r\n\0b\r\n--B--\r\n"
