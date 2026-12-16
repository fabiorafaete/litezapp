## Textos das ligações nos três idiomas: nada pode sobrar em português quando o programa está em inglês ou espanhol.
import std/[unittest, strutils]
import ../src/core/chamadas
import ../src/core/config
import ../src/core/midiaregras

proc textos(): seq[string] =
  var perdida = false
  result = @[ROTULO_ITEM_VOZ, ROTULO_ITEM_VIDEO, TEXTO_PROPRIO_NUMERO, TEXTO_RECONECTADO, TEXTO_SEM_CAMERA_LIGAR,
    TEXTO_SEM_CAMERA_ATENDER, TEXTO_CAMERA_FALHOU, TEXTO_VIDEO_INDISPONIVEL, ROTULO_PARTICIPANTES,
    ROTULO_ADICIONAR_PARTICIPANTE, ROTULO_ADICIONAR_A_LIGACAO, ROTULO_SOM_PC_LIGAR, ROTULO_SOM_PC_PARAR,
    ROTULO_LISTA_SOM_PC, TEXTO_SOM_PC_PARADO, TEXTO_SOM_PC_PAROU, TEXTO_SOM_PC_FALHOU, TEXTO_SOM_PC_SEM_AUDIO,
    TEXTO_SOM_PC_GERAL, TEXTO_LIGACAO_TERMINOU, textoFalhaLigar(""), textoFalhaLigar("timeout"),
    textoFalhaAtender("nenhuma chamada"), textoFalhaEntrar(""), textoFalhaAdicionar("X", ""),
    textoFalhaAdicionar("X", "call is full"), textoPessoasNaChamada(1), textoPessoasNaChamada(3),
    tituloChamadaGrupo(["X", "Y"]), resumirNomes(["X", "Y", "Z"]), textoAvisoCodec(""), textoAvisoCodec("opus")]
  for grupo in [false, true]:
    for video in [false, true]:
      result.add tituloLigacao("X", dirEntrada, video, grupo)
      result.add tituloLigacao("X", dirSaida, video, grupo)
  for b in [false, true]:
    result.add [textoMicrofone(b), rotuloMicrofone(b), textoCamera(b), rotuloCamera(b), textoMicrofoneOutro("X", b),
                textoCameraOutro("X", b, true), textoMudoParticipante("X", b),
                rotuloBotaoMidia(mcVideo, b), rotuloBotaoMidia(mcAudio, b)]
  for f in Fase: result.add textoFase(f, "X")
  for m in TipoMudanca: result.add textoMudancaParticipante("X", m)
  for r in ["connected", "rejected", "accepted_elsewhere", "failed", "unavailable", "canceled", ""]:
    for d in Direcao: result.add textoFim(d, r, "X", false, false, 65, perdida)

suite "ligações em três idiomas":
  teardown: idiomaUi = 0
  test "inglês e espanhol sem sobra de português":
    for (idioma, proibidas) in [(idEn.ord, @["ã", "ç", "õ", "ligaç", " não ", "câmera", "microfone", " de "]),
                                (idEs.ord, @["ã", "ç", "õ", "ligaç", " não ", "câmera", "microfone", " você"])]:
      idiomaUi = idioma
      for x in textos():
        for p in proibidas:
          checkpoint x
          check p notin x.toLowerAscii()
  test "português continua igual":
    check tituloLigacao("Ana", dirEntrada, true, true) == "Ligação de vídeo em grupo de Ana"
    check tituloLigacao("Ana", dirEntrada, false, false) == "Ligação de voz de Ana"
    check tituloLigacao("Ana", dirSaida, true, true) == "Ligando para Ana (ligação de vídeo em grupo)"
    check ROTULO_ITEM_VOZ == "Ligação de voz, Control L"
    check textoFalhaAtender("nenhuma chamada") == "A ligação não está mais disponível."
