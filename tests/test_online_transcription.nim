# Transcrição online: chaves de API cifradas e respostas de erro dos serviços.
#   nim c --app:console -r tests/test_online_transcription.nim
# O teste de rede só roda com LITEZAPP_TESTE_REDE=1 e usa uma chave inválida de propósito (nenhum áudio real).
import std/[unittest, os, strutils]
import config_rules, online_transcription

suite "transcricao_online":
  test "motores e nomes":
    check not motorOnline("local")
    check motorOnline("gemini") and motorOnline("openai") and motorOnline("grok")
    check nomeMotorCurto("grok") == "Grok"
    check indiceMotorPorCodigo("inexistente") == 0

  test "chave de API cifrada e apagada":
    let arq = getTempDir() / "litezapp_test_chaves.dat"
    if fileExists(arq): removeFile(arq)
    caminhoChavesPersonalizado = arq
    try:
      check not temChaveIa("gemini")
      check salvarChaveIa("gemini", "  AIza-teste-123  ")
      check salvarChaveIa("grok", "xai-teste")
      check lerChaveIa("gemini") == "AIza-teste-123"
      check lerChaveIa("grok") == "xai-teste"
      check "AIza-teste-123" notin readFile(arq)     # nunca em texto puro
      check salvarChaveIa("gemini", "")
      check not temChaveIa("gemini")
      check lerChaveIa("grok") == "xai-teste"
      check lerChaveIa("local") == ""
    finally:
      caminhoChavesPersonalizado = ""
      if fileExists(arq): removeFile(arq)

  test "sem chave avisa sem ir à rede":
    var texto, erro: string
    check not transcreverOnline("openai", "", "nao-existe.ogg", "pt", texto, erro)
    check "chave de API" in erro

  test "chave inválida vira mensagem falável (rede)":
    if getEnv("LITEZAPP_TESTE_REDE") != "1": skip()
    else:
      let arq = getTempDir() / "litezapp_teste_audio.ogg"
      writeFile(arq, "OggS" & repeat('\0', 200))
      for m in ["gemini", "openai", "grok"]:
        var texto, erro: string
        check not transcreverOnline(m, "chave-invalida-de-teste", arq, "pt", texto, erro)
        echo "  ", m, ": ", erro
        check erro.len > 0
      removeFile(arq)
