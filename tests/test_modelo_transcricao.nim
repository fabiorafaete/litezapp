import std/[unittest, os]
import modelo_transcricao

suite "modelo_transcricao":
  test "detecção e validação de modelos em services/models":
    let dirTmp = getTempDir() / "litezapp_test_models"
    if dirExists(dirTmp): removeDir(dirTmp)
    definirPastaModelosPersonalizada(dirTmp)
    try:
      check pastaModelosTranscricao() == dirTmp
      check not temModeloTranscricao()

      createDir(dirTmp)
      check not temModeloTranscricao()

      # Modelo legado não satisfaz a versão atual exigida (ggml-small-q8_0.bin)
      writeFile(dirTmp / "ggml-small-q5_1.bin", "\x6c\x6d\x67\x67" & newString(256))
      check not temModeloTranscricao(tamanhoMinBytes = 64)

      # Arquivo parcial .part nunca é tratado como modelo pronto
      writeFile(dirTmp / (NOME_MODELO_TRANSCRICAO & ".part"), "ggml" & newString(1024))
      check not temModeloTranscricao(tamanhoMinBytes = 64)

      # Arquivo HTML disfarçado de .bin é rejeitado
      writeFile(dirTmp / "erro.bin", "<html>404</html>" & newString(1024))
      check not temModeloTranscricao(tamanhoMinBytes = 64)
      removeFile(dirTmp / "erro.bin")

      # Modelo binário válido é reconhecido e evita novo download
      writeFile(dirTmp / NOME_MODELO_TRANSCRICAO, "\x6c\x6d\x67\x67" & newString(256))
      check arquivoModeloValido(dirTmp / NOME_MODELO_TRANSCRICAO, tamanhoMinBytes = 64)
      check temModeloTranscricao(tamanhoMinBytes = 64)
    finally:
      definirPastaModelosPersonalizada("")
      if dirExists(dirTmp): removeDir(dirTmp)

  test "falha de rede no download não lança e não deixa .part":
    let dirTmp = getTempDir() / "litezapp_test_models_err"
    if dirExists(dirTmp): removeDir(dirTmp)
    definirPastaModelosPersonalizada(dirTmp)
    try:
      let res = baixarModeloSincrono(
        url = "http://host-que-nao-existe.invalido/ggml-small-q8_0.bin",
        pasta = dirTmp,
        tamanhoMinBytes = 64,
        timeoutMs = 1500)
      check not res.ok
      check res.erro.len > 0
      check not fileExists(dirTmp / NOME_MODELO_TRANSCRICAO)
      check not fileExists(dirTmp / (NOME_MODELO_TRANSCRICAO & ".part"))
    finally:
      definirPastaModelosPersonalizada("")
      if dirExists(dirTmp): removeDir(dirTmp)

  test "garantirModeloTranscricao não baixa quando já existe modelo válido":
    let dirTmp = getTempDir() / "litezapp_test_models_ok"
    if dirExists(dirTmp): removeDir(dirTmp)
    definirPastaModelosPersonalizada(dirTmp)
    try:
      createDir(dirTmp)
      # Modelo de tamanho mínimo padrão precisa >= 1 MB para passar sem parâmetro extra
      var conteudo = newString(TAMANHO_MIN_MODELO_BYTES.int + 16)
      conteudo[0] = 'l'; conteudo[1] = 'm'; conteudo[2] = 'g'; conteudo[3] = 'g'
      writeFile(dirTmp / NOME_MODELO_TRANSCRICAO, conteudo)
      check garantirModeloTranscricao(0) == ""
      check not downloadModeloEmAndamento()
    finally:
      definirPastaModelosPersonalizada("")
      if dirExists(dirTmp): removeDir(dirTmp)
