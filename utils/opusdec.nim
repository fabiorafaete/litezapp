## opusdec.nim — Decodificador OGG/Opus 100% embutido (libopus + demuxer Ogg em C).
## É o formato das mensagens de voz do WhatsApp. Não precisa de codec do Windows,
## DLL, extensão da Microsoft Store nem programa de terceiros.
##
## Estrutura esperada (tudo ao lado deste arquivo):
##   opusdec.nim
##   opus_ogg.c
##   opus/            <- fontes do libopus (somente decodificador) + config.h

# Os caminhos (-I) ficam no config.nims da raiz do projeto.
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
  of -2: "Arquivo não é OGG/Opus válido."
  of -3: "Opus com layout de canais não suportado."
  of -4: "Falha ao iniciar o decodificador Opus."
  of -5: "Memória insuficiente para decodificar o áudio."
  of -6: "Nenhum áudio decodificável no arquivo."
  else: "Erro Opus " & $codigo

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