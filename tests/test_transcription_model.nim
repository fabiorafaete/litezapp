import std/[unittest, os, strutils]
import config, i18n, transcription_model

proc writeSizedFile(path: string, size: int64) =
  ## Starts with a valid GGML signature and is padded with zeros up to `size` bytes.
  var f = open(path, fmWrite)
  defer: f.close()
  f.write("lmgg")
  f.setFilePos(size - 1)
  f.write("\0")

suite "modelo_transcricao":
  let modelFile = MODELOS_TRANSCRICAO[0].arquivo

  test "detecção e validação de modelos em services/models":
    let dirTmp = getTempDir() / "litezapp_test_models"
    if dirExists(dirTmp): removeDir(dirTmp)
    definirPastaModelosPersonalizada(dirTmp)
    definirQualidadeModelo(0)
    try:
      check pastaModelosTranscricao() == dirTmp
      check not temModeloTranscricao()

      createDir(dirTmp)
      check not temModeloTranscricao()

      # Modelo legado não satisfaz a versão atual exigida (ggml-small-q8_0.bin)
      writeFile(dirTmp / "ggml-small-q5_1.bin", "\x6c\x6d\x67\x67" & newString(256))
      check not temModeloTranscricao()

      # Arquivo parcial .part nunca é tratado como modelo pronto
      writeFile(dirTmp / (modelFile & ".part"), "ggml" & newString(1024))
      check not temModeloTranscricao()

      # Arquivo HTML disfarçado de .bin é rejeitado
      writeFile(dirTmp / "erro.bin", "<html>404</html>" & newString(1024))
      check not arquivoModeloValido(dirTmp / "erro.bin", tamanhoMinBytes = 64)
      removeFile(dirTmp / "erro.bin")

      # Cabeçalho certo mas arquivo menor que o tamanho mínimo do modelo: incompleto
      writeFile(dirTmp / modelFile, "\x6c\x6d\x67\x67" & newString(256))
      check arquivoModeloValido(dirTmp / modelFile, tamanhoMinBytes = 64)
      check not temModeloTranscricao()

      # Modelo binário completo é reconhecido e evita novo download
      writeSizedFile(dirTmp / modelFile, MODELOS_TRANSCRICAO[0].tamanhoMin + 16)
      check temModeloTranscricao()
      check temModeloTranscricao(dirTmp)

      # Sem qualidade escolhida ("Nenhuma") não há modelo a procurar
      definirQualidadeModelo(-1)
      check not temModeloTranscricao()
    finally:
      definirQualidadeModelo(-1)
      definirPastaModelosPersonalizada("")
      if dirExists(dirTmp): removeDir(dirTmp)

  test "falha de rede no download não lança e não deixa .part":
    let dirTmp = getTempDir() / "litezapp_test_models_err"
    if dirExists(dirTmp): removeDir(dirTmp)
    definirPastaModelosPersonalizada(dirTmp)
    try:
      let res = baixarModeloSincrono(0, pasta = dirTmp, timeoutMs = 1500,
        urlAlternativa = "http://host-que-nao-existe.invalido/" & modelFile)
      check not res.ok
      check res.erro.len > 0
      check not fileExists(dirTmp / modelFile)
      check not fileExists(dirTmp / (modelFile & ".part"))
    finally:
      definirPastaModelosPersonalizada("")
      if dirExists(dirTmp): removeDir(dirTmp)

  test "garantirModeloTranscricao não baixa quando já existe modelo válido":
    let dirTmp = getTempDir() / "litezapp_test_models_ok"
    if dirExists(dirTmp): removeDir(dirTmp)
    definirPastaModelosPersonalizada(dirTmp)
    definirQualidadeModelo(0)
    try:
      createDir(dirTmp)
      writeSizedFile(dirTmp / modelFile, MODELOS_TRANSCRICAO[0].tamanhoMin + 16)
      check garantirModeloTranscricao(0) == ""
      check not downloadModeloEmAndamento()
    finally:
      definirQualidadeModelo(-1)
      definirPastaModelosPersonalizada("")
      if dirExists(dirTmp): removeDir(dirTmp)

  test "avisos do download nos três idiomas":
    let antes = config.idiomaUi
    try:
      config.idiomaUi = idPt.ord
      check avisoPronto() == "Os componentes da transcrição já estão prontos."
      config.idiomaUi = idEn.ord
      check avisoPronto() == "Transcription components are ready."
      check avisoBaixando().startsWith("Transcription components will be downloaded")
      config.idiomaUi = idEs.ord
      check avisoPronto() == "Los componentes de transcripción están listos."
    finally:
      config.idiomaUi = antes
