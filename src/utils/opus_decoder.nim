## opus_decoder.nim — Decodificador OGG/Opus 100% embutido (libopus + demuxer Ogg em C).
## É o formato das mensagens de voz do WhatsApp. Não precisa de codec do Windows,
## DLL, extensão da Microsoft Store nem programa de terceiros.
##
## Estrutura esperada (tudo ao lado deste arquivo):
##   opus_decoder.nim
##   opus_ogg.c
##   opus/            <- fontes do libopus (somente decodificador) + config.h

# Os caminhos (-I) ficam no config.nims da raiz do projeto.
import std/[algorithm, math]
import i18n
{.passC: "-DHAVE_CONFIG_H".}

{.compile: "opus/celt/bands.c".}
{.compile: "opus/celt/celt.c".}
{.compile: "opus/celt/celt_decoder.c".}
{.compile: "opus/celt/cwrs.c".}
{.compile: "opus/celt/entcode.c".}
{.compile: "opus/celt/entdec.c".}
{.compile: "opus/celt/entenc.c".}
{.compile: "opus/celt/kiss_fft.c".}
{.compile: "opus/celt/laplace.c".}
{.compile: "opus/celt/mathops.c".}
{.compile: "opus/celt/mdct.c".}
{.compile: "opus/celt/modes.c".}
{.compile: "opus/celt/pitch.c".}
{.compile: "opus/celt/celt_lpc.c".}
{.compile: "opus/celt/quant_bands.c".}
{.compile: "opus/celt/rate.c".}
{.compile: "opus/celt/vq.c".}
{.compile: "opus/silk/CNG.c".}
{.compile: "opus/silk/code_signs.c".}
{.compile: "opus/silk/init_decoder.c".}
{.compile: "opus/silk/decode_core.c".}
{.compile: "opus/silk/decode_frame.c".}
{.compile: "opus/silk/decode_parameters.c".}
{.compile: "opus/silk/decode_indices.c".}
{.compile: "opus/silk/decode_pulses.c".}
{.compile: "opus/silk/decoder_set_fs.c".}
{.compile: "opus/silk/dec_API.c".}
{.compile: "opus/silk/gain_quant.c".}
{.compile: "opus/silk/interpolate.c".}
{.compile: "opus/silk/LP_variable_cutoff.c".}
{.compile: "opus/silk/NLSF_decode.c".}
{.compile: "opus/silk/PLC.c".}
{.compile: "opus/silk/shell_coder.c".}
{.compile: "opus/silk/tables_gain.c".}
{.compile: "opus/silk/tables_LTP.c".}
{.compile: "opus/silk/tables_NLSF_CB_NB_MB.c".}
{.compile: "opus/silk/tables_NLSF_CB_WB.c".}
{.compile: "opus/silk/tables_other.c".}
{.compile: "opus/silk/tables_pitch_lag.c".}
{.compile: "opus/silk/tables_pulses_per_block.c".}
{.compile: "opus/silk/bwexpander_32.c".}
{.compile: "opus/silk/bwexpander.c".}
{.compile: "opus/silk/decode_pitch.c".}
{.compile: "opus/silk/lin2log.c".}
{.compile: "opus/silk/log2lin.c".}
{.compile: "opus/silk/LPC_analysis_filter.c".}
{.compile: "opus/silk/LPC_inv_pred_gain.c".}
{.compile: "opus/silk/table_LSF_cos.c".}
{.compile: "opus/silk/NLSF2A.c".}
{.compile: "opus/silk/NLSF_stabilize.c".}
{.compile: "opus/silk/NLSF_unpack.c".}
{.compile: "opus/silk/pitch_est_tables.c".}
{.compile: "opus/silk/resampler.c".}
{.compile: "opus/silk/resampler_down2_3.c".}
{.compile: "opus/silk/resampler_down2.c".}
{.compile: "opus/silk/resampler_private_AR2.c".}
{.compile: "opus/silk/resampler_private_down_FIR.c".}
{.compile: "opus/silk/resampler_private_IIR_FIR.c".}
{.compile: "opus/silk/resampler_private_up2_HQ.c".}
{.compile: "opus/silk/resampler_rom.c".}
{.compile: "opus/silk/sigm_Q15.c".}
{.compile: "opus/silk/sort.c".}
{.compile: "opus/silk/sum_sqr_shift.c".}
{.compile: "opus/silk/stereo_decode_pred.c".}
{.compile: "opus/silk/stereo_MS_to_LR.c".}
{.compile: "opus/silk/inner_prod_aligned.c".}
{.compile: "opus/silk/biquad_alt.c".}
{.compile: "opus/silk/LPC_fit.c".}
{.compile: "opus/src/opus.c".}
{.compile: "opus/src/opus_decoder.c".}
{.compile: "opus/src/extensions.c".}
{.compile: "opus_ogg.c".}

# Protótipos em C (GCC moderno não aceita chamar função sem declaração)
{.emit: """
#include <stddef.h>
int ogg_opus_decode_memory(const unsigned char* data, size_t size,
                           void** outPcm, unsigned long long* outFrames,
                           unsigned int* outChannels, unsigned int* outRate);
void ogg_opus_free(void* p);
int ogg_opus_sniff(const unsigned char* data, size_t size);
""".}

proc ogg_opus_decode_memory(data: pointer, size: csize_t,
                            outPcm: ptr pointer, outFrames: ptr uint64,
                            outChannels: ptr uint32, outRate: ptr uint32): cint
  {.importc, nodecl.}
proc ogg_opus_free(p: pointer) {.importc, nodecl.}
proc ogg_opus_sniff(data: pointer, size: csize_t): cint {.importc, nodecl.}

type
  PcmOpus* = object
    dados*: pointer        ## PCM int16 intercalado (liberar com liberarPcmOpus)
    frames*: uint64        ## amostras por canal
    canais*: uint32        ## 1 ou 2
    taxa*: uint32          ## sempre 48000

proc ehOggOpus*(bytes: string): bool =
  ## Detecta pelo CONTEÚDO (não pela extensão): Ogg contendo "OpusHead".
  bytes.len >= 47 and ogg_opus_sniff(unsafeAddr bytes[0], bytes.len.csize_t) != 0

proc mensagemErroOpus*(codigo: int): string =
  case codigo
  of -2: t("Arquivo não é OGG/Opus válido.", "File is not valid OGG/Opus.", "El archivo no es un OGG/Opus válido.")
  of -3: t("Opus com layout de canais não suportado.", "Opus channel layout is not supported.", "El diseño de canales de Opus no es compatible.")
  of -4: t("Falha ao iniciar o decodificador Opus.", "Could not start the Opus decoder.", "No se pudo iniciar el decodificador Opus.")
  of -5: t("Memória insuficiente para decodificar o áudio.", "Not enough memory to decode the audio.", "Memoria insuficiente para decodificar el audio.")
  of -6: t("Nenhum áudio decodificável no arquivo.", "No decodable audio in the file.", "No hay audio decodificable en el archivo.")
  else: t("Erro Opus ", "Opus error ", "Error de Opus ") & $codigo

proc decodificarOggOpus*(bytes: string, saida: var PcmOpus): int =
  ## 0 = ok. Qualquer outro valor: ver mensagemErroOpus.
  if bytes.len == 0: return -2
  var p: pointer = nil
  var fr: uint64 = 0
  var ch, rate: uint32
  let r = ogg_opus_decode_memory(unsafeAddr bytes[0], bytes.len.csize_t,
                                 p.addr, fr.addr, ch.addr, rate.addr).int
  if r == 0:
    saida = PcmOpus(dados: p, frames: fr, canais: ch, taxa: rate)
  r

proc liberarPcmOpus*(p: pointer) =
  if p != nil: ogg_opus_free(p)

const
  # FIR Hamming 7-taps (fc ≈ 7,2 kHz @ 48 kHz) para decimação 3:1 sem aliasing na fala.
  COEF_FIR_48_16 = [0.0033'f32, 0.0590'f32, 0.2492'f32, 0.3770'f32, 0.2492'f32, 0.0590'f32, 0.0033'f32]
  ALPHA_HP_85HZ = 0.967'f32
  QUADRO_20MS = 320

proc filtrarPassaAltaFala(amostras: var seq[float32]) {.gcsafe.} =
  ## Remove offset DC, vento, sopros e zumbido elétrico (< 85 Hz).
  var xAnt = 0.0'f32
  var yAnt = 0.0'f32
  for i in 0 ..< amostras.len:
    let x = amostras[i]
    let y = ALPHA_HP_85HZ * (yAnt + x - xAnt)
    xAnt = x
    yAnt = y
    amostras[i] = y

proc aplicarLimitadorSuave(x: float32): float32 {.inline.} =
  let a = abs(x)
  if a <= 0.86'f32: return x
  let ex = a - 0.86'f32
  let mag = 0.86'f32 + (ex * 0.13'f32) / (ex + 0.13'f32)
  if x >= 0.0'f32: mag else: -mag

proc estimarPicoFala(amostras: openArray[float32]): tuple[pico, rms: float32] {.gcsafe.} =
  if amostras.len < QUADRO_20MS:
    var p = 0.0'f32
    var soma = 0.0'f64
    for x in amostras:
      p = max(p, abs(x))
      soma += float64(x) * float64(x)
    return (p, float32(sqrt(soma / float64(amostras.len))))

  let nQ = amostras.len div QUADRO_20MS
  var ordPicos = newSeq[float32](nQ)
  var ordRms = newSeq[float32](nQ)
  for q in 0 ..< nQ:
    let ini = q * QUADRO_20MS
    var soma = 0.0'f64
    var p = 0.0'f32
    for j in ini ..< ini + QUADRO_20MS:
      let v = amostras[j]
      soma += float64(v) * float64(v)
      p = max(p, abs(v))
    ordPicos[q] = p
    ordRms[q] = float32(sqrt(soma / float64(QUADRO_20MS)))

  sort(ordPicos)
  sort(ordRms)
  (ordPicos[min(nQ - 1, (nQ * 95) div 100)], ordRms[min(nQ - 1, (nQ * 90) div 100)])

proc normalizarFala16k*(amostras: var seq[float32]) {.gcsafe.} =
  ## Limpa graves (< 85 Hz) e aplica ganho uniforme resistente a cliques isolados.
  if amostras.len == 0: return
  filtrarPassaAltaFala(amostras)
  let (pico, rms) = estimarPicoFala(amostras)
  if pico < 0.0025'f32 and rms < 0.0008'f32: return
  let refPico = max(pico, 0.003'f32)
  let ganho = if refPico < 0.78'f32: min(8.0'f32, 0.85'f32 / refPico) else: 1.0'f32
  if ganho != 1.0'f32:
    for x in amostras.mitems:
      x = aplicarLimitadorSuave(x * ganho)

proc apararSilencioBordas*(amostras: seq[float32]): seq[float32] {.gcsafe.} =
  ## Remove silêncio morto nas pontas (> 0,4 s), mantendo margem segura de 0,25 s ao redor da fala.
  if amostras.len < QUADRO_20MS * 30: return amostras
  let nQ = amostras.len div QUADRO_20MS
  var rmsQ = newSeq[float32](nQ)
  var maxRms = 0.0'f32
  for q in 0 ..< nQ:
    let ini = q * QUADRO_20MS
    var soma = 0.0'f64
    for j in ini ..< ini + QUADRO_20MS:
      let v = amostras[j]
      soma += float64(v) * float64(v)
    let r = float32(sqrt(soma / float64(QUADRO_20MS)))
    rmsQ[q] = r
    maxRms = max(maxRms, r)

  let limiar = max(0.0035'f32, maxRms * 0.06'f32)
  var prim = -1
  var ult = -1
  for q in 0 ..< nQ:
    if rmsQ[q] >= limiar:
      if prim < 0: prim = q
      ult = q
  if prim < 0: return amostras

  const MARGEM = 4000 # 0,25 s @ 16 kHz
  let ini = max(0, prim * QUADRO_20MS - MARGEM)
  let fim = min(amostras.len, (ult + 1) * QUADRO_20MS + MARGEM)
  if ini + (amostras.len - fim) < 4800 or fim <= ini:
    return amostras
  amostras[ini ..< fim]

proc pcmInt16ParaMono16k*(pcm: pointer, frames: uint64, canais, taxa: uint32): seq[float32] {.gcsafe.} =
  ## Converte PCM int16 intercalado em memória para float32 mono a 16 kHz (sem arquivos temporários).
  if pcm == nil or frames == 0 or canais == 0 or taxa == 0: return
  let src = cast[ptr UncheckedArray[int16]](pcm)
  let ch = canais.int
  let nFrames = frames.int
  const TAXA_ALVO = 16000

  template amostraMono(idxFrame: int): float32 =
    if ch == 1:
      float32(src[idxFrame]) / 32768.0'f32
    else:
      var soma = 0.0'f32
      let base = idxFrame * ch
      for c in 0 ..< ch:
        soma += float32(src[base + c])
      soma / (float32(ch) * 32768.0'f32)

  template amostraSuave(idxFrame: int): float32 =
    if taxa <= 24000'u32 or nFrames < 3:
      amostraMono(idxFrame)
    else:
      let a = amostraMono(max(0, idxFrame - 1))
      let b = amostraMono(idxFrame)
      let c = amostraMono(min(nFrames - 1, idxFrame + 1))
      0.25'f32 * a + 0.50'f32 * b + 0.25'f32 * c

  if taxa == 48000'u32:
    let outLen = nFrames div 3
    if outLen <= 0: return
    result = newSeq[float32](outLen)
    for i in 0 ..< outLen:
      let centro = i * 3 + 1
      var acc = 0.0'f32
      for k in -3 .. 3:
        let idx = clamp(centro + k, 0, nFrames - 1)
        acc += amostraMono(idx) * COEF_FIR_48_16[k + 3]
      result[i] = acc
  elif taxa == TAXA_ALVO.uint32:
    result = newSeq[float32](nFrames)
    for i in 0 ..< nFrames:
      result[i] = amostraMono(i)
  else:
    let outLen = max(1, int(float64(nFrames) * float64(TAXA_ALVO) / float64(taxa)))
    result = newSeq[float32](outLen)
    let passo = float64(taxa) / float64(TAXA_ALVO)
    for i in 0 ..< outLen:
      let pos = float64(i) * passo
      let i0 = min(nFrames - 1, int(pos))
      let i1 = min(nFrames - 1, i0 + 1)
      let frac = float32(pos - float64(i0))
      let s0 = amostraSuave(i0)
      let s1 = amostraSuave(i1)
      result[i] = s0 + (s1 - s0) * frac

  normalizarFala16k(result)

proc decodificarOpus16kMono*(bytes: string, saida: var seq[float32]): int {.gcsafe.} =
  ## Decodifica OGG/Opus direto da RAM para float32 mono a 16 kHz. 0 = ok.
  saida.setLen(0)
  var raw: PcmOpus
  let r = decodificarOggOpus(bytes, raw)
  if r != 0: return r
  try:
    saida = pcmInt16ParaMono16k(raw.dados, raw.frames, raw.canais, raw.taxa)
  finally:
    liberarPcmOpus(raw.dados)
  if saida.len == 0: -6 else: 0