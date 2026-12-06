# Transcrição online: WAV gerado em memória, chaves de API cifradas e respostas de erro dos serviços.
#   nim c --app:console -r tests/test_transcricao_online.nim
# O teste de rede só roda com LITEZAPP_TESTE_REDE=1 e usa uma chave inválida de propósito (nenhum áudio real).
import std/[unittest, os, strutils]
import configregras, chavesapi, transcricao_online

suite "transcricao_online":
  test "WAV 16 kHz mono 16 bits":
    let wav = wavDe16kMono([0.0'f32, 1.0, -1.0, 0.5])
    check wav.len == 44 + 8
    check wav[0 .. 3] == "RIFF"
    check wav[8 .. 15] == "WAVEfmt "
    check wav[36 .. 39] == "data"
    check ord(wav[44 + 2]) == 0xFF and ord(wav[44 + 3]) == 0x7F   # 32767

  test "chave de API cifrada e apagada":
    let arq = getTempDir() / "litezapp_test_chaves.dat"
    if fileExists(arq): removeFile(arq)
    caminhoChavesPersonalizado = arq
    try:
      check not temChaveApi(moGemini)
      check salvarChaveApi(moGemini, "  AIza-teste-123  ")
      check salvarChaveApi(moGroq, "gsk_teste")
      check chaveApi(moGemini) == "AIza-teste-123"
      check chaveApi(moGroq) == "gsk_teste"
      check "AIza-teste-123" notin readFile(arq)     # nunca em texto puro
      check salvarChaveApi(moGemini, "")
      check not temChaveApi(moGemini)
      check chaveApi(moGroq) == "gsk_teste"
      check chaveApi(moLocal) == ""
    finally:
      caminhoChavesPersonalizado = ""
      if fileExists(arq): removeFile(arq)

  test "sem chave avisa sem ir à rede":
    var texto, erro: string
    check not transcreverOnline(moOpenAI, "", [0.1'f32], "pt", texto, erro)
    check "chave de API" in erro

  test "chave inválida vira mensagem falável (rede)":
    if getEnv("LITEZAPP_TESTE_REDE") != "1": skip()
    else:
      var silencio = newSeq[float32](16000)
      for m in [moGemini, moOpenAI, moGroq]:
        var texto, erro: string
        check not transcreverOnline(m, "chave-invalida-de-teste", silencio, "pt", texto, erro)
        echo "  ", nomeServico(m), ": ", erro
        check erro.len > 0
