## Voz x mensagem de áudio x vídeo pela estrutura do protocolo (tipo + MIME), nunca pela extensão.
import std/unittest
import midiaregras

suite "classificação":
  test "voz (AudioMessage com ptt) fica no player atual":
    check classificarMidiaChat("ptt", "audio/ogg; codecs=opus") == mcVoz
    check not usaLibMpv(mcVoz)
  test "AudioMessage sem ptt é mensagem de áudio, mesmo em ogg/opus":
    check classificarMidiaChat("audio", "audio/ogg; codecs=opus") == mcAudio
    check classificarMidiaChat("audio", "audio/mpeg") == mcAudio
    check classificarMidiaChat("audio", "") == mcAudio
  test "vídeo":
    check classificarMidiaChat("video", "video/mp4") == mcVideo
    check classificarMidiaChat("ptv", "") == mcVideo
  test "documento: vale o MIME do protobuf":
    check classificarMidiaChat("document", "audio/mpeg") == mcAudio
    check classificarMidiaChat("document", "AUDIO/X-WAV") == mcAudio
    check classificarMidiaChat("document", "audio/amr") == mcAudio
    check classificarMidiaChat("document", "video/mp4") == mcVideo
    check classificarMidiaChat("document", "video/3gpp") == mcVideo
    check classificarMidiaChat("document", "application/pdf") == mcNenhuma
    check classificarMidiaChat("document", "video/x-matroska") == mcVideo   # a libmpv toca
    check classificarMidiaChat("document", "video/quicktime") == mcVideo
    check classificarMidiaChat("document", "audio/flac") == mcAudio
    check classificarMidiaChat("document", "") == mcNenhuma   # histórico antigo sem MIME
  test "outros tipos não tocam na conversa":
    for t in ["chat", "image", "sticker", "audio_sticker", ""]:
      check classificarMidiaChat(t, "audio/ogg") == mcNenhuma

suite "registro antigo sem tipo":
  test "usa o rótulo do protocolo":
    check classificarMidiaComRotulo("", "", "Vídeo: praia") == mcVideo
    check classificarMidiaComRotulo("chat", "", "Áudio") == mcAudio
    check classificarMidiaComRotulo("", "", "Mensagem de voz") == mcNenhuma
    check classificarMidiaComRotulo("ptt", "", "Áudio") == mcVoz
    check classificarMidiaComRotulo("chat", "", "Olá") == mcNenhuma

suite "rótulos":
  test "3 estados do botão":
    check rotuloBotaoMidia(mcVideo, false) == "Reproduzir vídeo"
    check rotuloBotaoMidia(mcVideo, true) == "Pausar vídeo"
    check rotuloBotaoMidia(mcAudio, false) == "Reproduzir mensagem de áudio"
    check rotuloBotaoMidia(mcAudio, true) == "Pausar mensagem de áudio"
  test "texto na lista":
    check textoExibicaoMidia(mcAudio, "Áudio: show") == "Mensagem de áudio: show"
    check textoExibicaoMidia(mcAudio, "Documento musica.mp3 (3 MB)") == "Mensagem de áudio musica.mp3 (3 MB)"
    check textoExibicaoMidia(mcVideo, "Documento clipe.mp4") == "Vídeo clipe.mp4"
    check textoExibicaoMidia(mcVideo, "Vídeo: praia") == "Vídeo: praia"
    check textoExibicaoMidia(mcNenhuma, "Documento a.pdf") == "Documento a.pdf"
