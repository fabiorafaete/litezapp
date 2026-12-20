## Computer sound in a call (ui/pc_sound.nim and litezapp_somdopc.go in the DLL).
## Protocol limit: a call sends MLow (a voice codec by Meta), 16 kHz mono, in 60 ms frames. The computer sound is
## mixed with the microphone in this format, so music arrives with call quality and the bitrate cannot change.

import std/[strutils, algorithm]
import i18n

# Som do PC na ligação (pc_sound.nim + litezapp_somdopc.go na DLL)
# Limite do protocolo: a ligação envia MLow (codec de voz da Meta), 16 kHz mono, quadros de 60 ms. O som do PC é
# misturado ao microfone nesse formato: música chega com qualidade de ligação, sem ajuste de bitrate possível.
const
  BUILD_MINIMO_SOM_PC_SEPARADO* = 20348   ## loopback por processo do WASAPI (Windows 11)

template ROTULO_SOM_PC_LIGAR*: string =
  t("Compartilhar som do PC", "Share PC sound", "Compartir el sonido del PC")

template ROTULO_SOM_PC_PARAR*: string =
  t("Parar som do PC", "Stop PC sound", "Detener el sonido del PC")

template TITULO_SELETOR_SOM_PC*: string =
  t("Compartilhar som do PC", "Share PC sound", "Compartir el sonido del PC")

template ROTULO_LISTA_SOM_PC*: string =
  t("Escolha o som que a outra pessoa vai ouvir", "Choose the sound the other person will hear", "Elige el sonido que oirá la otra persona")

template TEXTO_SOM_PC_PARADO*: string =
  t("Som do PC parado.", "PC sound stopped.", "Sonido del PC detenido.")

template TEXTO_SOM_PC_PAROU*: string =
  t("O som do PC parou de ser compartilhado.", "PC sound is no longer being shared.", "El sonido del PC dejó de compartirse.")

template TEXTO_SOM_PC_FALHOU*: string =
  t("Não foi possível capturar o som do PC.", "Couldn't capture the PC sound.", "No se pudo capturar el sonido del PC.")

template TEXTO_SOM_PC_SEM_AUDIO*: string =
  t("A ligação ainda não está com o áudio aberto. Tente de novo em instantes.", "The call audio isn't open yet. Try again in a moment.", "El audio de la llamada aún no está abierto. Inténtalo de nuevo en unos instantes.")

template TEXTO_SOM_PC_GERAL*: string =
  t("Este Windows não separa o som por aplicativo: vai todo o som do PC, inclusive o desta ligação, e o outro lado pode ouvir o eco da própria voz.", "This Windows can't separate sound by app: all PC sound is sent, including this call, and the other side may hear an echo of their own voice.", "Este Windows no separa el sonido por aplicación: se envía todo el sonido del PC, incluido el de esta llamada, y la otra parte puede oír el eco de su propia voz.")

type
  FonteSomPc* = object
    pid*: uint32       ## 0 = todo o som do PC, exceto esta chamada
    tocando*: bool     ## tem sessão de áudio ativa agora
    titulo*, exe*: string

proc rotuloSomPc*(ativo: bool): string =
  if ativo: ROTULO_SOM_PC_PARAR else: ROTULO_SOM_PC_LIGAR

proc nomeFonteSomPc*(f: FonteSomPc): string =
  ## Nome curto para a fala: o título da janela ou, sem ele, o executável sem ".exe".
  if f.pid == 0: t("todo o som do PC", "all PC sound", "todo el sonido del PC")
  elif f.titulo.len > 0: f.titulo
  elif f.exe.toLowerAscii.endsWith(".exe"): f.exe[0 ..< f.exe.len - 4]
  else: f.exe

proc rotuloFonteSomPc*(f: FonteSomPc, separado, leitorDeTela: bool): string =
  ## Linha da lista do seletor. `separado` = o Windows captura por aplicativo (sem isso só existe "todo o som").
  if f.pid == 0:
    if not separado: return t("Todo o som do PC, inclusive esta ligação (este Windows não separa por aplicativo)", "All PC sound, including this call (this Windows can't separate by app)", "Todo el sonido del PC, incluida esta llamada (este Windows no separa por aplicación)")
    return t("Todo o som do PC, exceto esta ligação", "All PC sound, except this call", "Todo el sonido del PC, excepto esta llamada") & (if leitorDeTela: t(", inclusive a voz do leitor de tela", ", including the screen reader voice", ", incluida la voz del lector de pantalla") else: "")
  result = if f.titulo.len > 0 and f.exe.len > 0: f.titulo & ", " & f.exe
           elif f.titulo.len > 0: f.titulo
           else: f.exe
  if f.tocando: result.add t(", tocando som", ", playing sound", ", reproduciendo sonido")

proc ordenarFontesSomPc*(v: var seq[FonteSomPc]) =
  ## Quem está tocando primeiro; depois pelo nome, sem diferenciar maiúsculas.
  v.sort(proc(a, b: FonteSomPc): int =
    result = cmp(ord(b.tocando), ord(a.tocando))
    if result == 0: result = cmpIgnoreCase(nomeFonteSomPc(a), nomeFonteSomPc(b)))

proc textoSomPcIniciado*(f: FonteSomPc, geral: bool): string =
  ## Fala ao começar. `geral` = o Windows não separou por aplicativo (foi todo o som, com a chamada).
  if geral: return t("Compartilhando o som do PC. ", "Sharing PC sound. ", "Compartiendo el sonido del PC. ") & TEXTO_SOM_PC_GERAL
  if f.pid == 0: t("Compartilhando todo o som do PC.", "Sharing all PC sound.", "Compartiendo todo el sonido del PC.") else: t("Compartilhando o som de ", "Sharing the sound of ", "Compartiendo el sonido de ") & nomeFonteSomPc(f) & "."

proc textoSomPcFonteFechou*(f: FonteSomPc): string =
  nomeFonteSomPc(f) & t(" foi fechado. ", " was closed. ", " se cerró. ") & TEXTO_SOM_PC_PAROU
