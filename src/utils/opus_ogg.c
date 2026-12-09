/*
 * opus_ogg.c — Decodifica arquivos OGG/Opus (mensagens de voz do WhatsApp)
 * direto da memória para PCM int16 a 48000 Hz.
 *
 * Contém um demuxer Ogg mínimo (só o necessário) + chamadas ao libopus.
 * Não depende de nada do Windows: nenhum codec externo, nenhuma DLL.
 *
 * Retorno de ogg_opus_decode_memory():
 *    0  = ok
 *   -1  = argumentos inválidos
 *   -2  = não é Ogg/Opus
 *   -3  = Opus com mapeamento de canais não suportado (só mono/estéreo)
 *   -4  = falha ao criar decodificador
 *   -5  = sem memória
 *   -6  = nenhum áudio decodificado
 */
#include <stdlib.h>
#include <string.h>
#include "opus.h"

#define OPUS_OUT_RATE   48000
#define MAX_FRAME       5760            /* 120 ms @ 48 kHz */

static unsigned rd16(const unsigned char *p) { return p[0] | (p[1] << 8); }
static unsigned long rd32(const unsigned char *p) {
    return (unsigned long)p[0] | ((unsigned long)p[1] << 8) |
           ((unsigned long)p[2] << 16) | ((unsigned long)p[3] << 24);
}
static long long rd64(const unsigned char *p) {
    return (long long)((unsigned long long)rd32(p) | ((unsigned long long)rd32(p + 4) << 32));
}

typedef struct {
    short *pcm;
    size_t frames;       /* frames (amostras por canal) decodificados */
    size_t cap;          /* capacidade em frames */
    int channels;
} PcmBuf;

static int pcm_reserve(PcmBuf *b, size_t extra) {
    if (b->frames + extra <= b->cap) return 1;
    size_t ncap = b->cap ? b->cap : 48000;
    while (b->frames + extra > ncap) ncap *= 2;
    short *n = (short *)realloc(b->pcm, ncap * (size_t)b->channels * sizeof(short));
    if (!n) return 0;
    b->pcm = n;
    b->cap = ncap;
    return 1;
}

int ogg_opus_decode_memory(const unsigned char *data, size_t size,
                           void **outPcm, unsigned long long *outFrames,
                           unsigned int *outChannels, unsigned int *outRate)
{
    if (!data || !outPcm || !outFrames || !outChannels || !outRate) return -1;
    *outPcm = NULL; *outFrames = 0; *outChannels = 0; *outRate = OPUS_OUT_RATE;

    if (size < 27 || memcmp(data, "OggS", 4) != 0) return -2;

    OpusDecoder *dec = NULL;
    PcmBuf out = {0};
    int ret = 0;

    unsigned char *pkt = NULL;          /* pacote em montagem */
    size_t pktLen = 0, pktCap = 0;

    unsigned long serial = 0;
    int haveSerial = 0;
    int packetIndex = 0;                /* 0 = OpusHead, 1 = OpusTags, >=2 áudio */
    unsigned preskip = 0;
    long long lastGranule = -1;
    size_t toSkip = 0;                  /* amostras de pre-skip ainda a descartar */
    int channels = 0;

    short *frame = NULL;

    size_t pos = 0;
    while (pos + 27 <= size) {
        const unsigned char *h = data + pos;
        if (memcmp(h, "OggS", 4) != 0) {
            /* ressincroniza procurando a próxima página */
            size_t k = pos + 1;
            while (k + 4 <= size && memcmp(data + k, "OggS", 4) != 0) k++;
            pos = k;
            continue;
        }
        unsigned htype = h[5];
        long long granule = rd64(h + 6);
        unsigned long pserial = rd32(h + 14);
        unsigned nseg = h[26];
        if (pos + 27 + nseg > size) break;
        const unsigned char *segs = h + 27;
        size_t bodyLen = 0;
        for (unsigned i = 0; i < nseg; i++) bodyLen += segs[i];
        size_t bodyPos = pos + 27 + nseg;
        if (bodyPos + bodyLen > size) bodyLen = size - bodyPos;   /* arquivo truncado */
        const unsigned char *body = data + bodyPos;

        /* Escolhe o primeiro stream que for Opus */
        if (!haveSerial) {
            if ((htype & 0x02) && bodyLen >= 19 && memcmp(body, "OpusHead", 8) == 0) {
                serial = pserial;
                haveSerial = 1;
            } else {
                pos = bodyPos + bodyLen;
                continue;
            }
        }
        if (pserial != serial) { pos = bodyPos + bodyLen; continue; }

        if (!(htype & 0x01)) pktLen = 0;      /* página não é continuação: descarta resto */

        size_t off = 0;
        for (unsigned i = 0; i < nseg; i++) {
            unsigned l = segs[i];
            if (off + l > bodyLen) l = (unsigned)(bodyLen - off);
            if (pktLen + l > pktCap) {
                size_t nc = pktCap ? pktCap : 4096;
                while (pktLen + l > nc) nc *= 2;
                unsigned char *np = (unsigned char *)realloc(pkt, nc);
                if (!np) { ret = -5; goto done; }
                pkt = np; pktCap = nc;
            }
            memcpy(pkt + pktLen, body + off, l);
            pktLen += l;
            off += l;

            if (segs[i] < 255) {              /* pacote completo */
                if (packetIndex == 0) {
                    if (pktLen < 19 || memcmp(pkt, "OpusHead", 8) != 0) { ret = -2; goto done; }
                    channels = pkt[9];
                    preskip = rd16(pkt + 10);
                    int gainQ8 = (short)rd16(pkt + 16);
                    int family = pkt[18];
                    if (family != 0 || channels < 1 || channels > 2) { ret = -3; goto done; }
                    int err = 0;
                    dec = opus_decoder_create(OPUS_OUT_RATE, channels, &err);
                    if (!dec || err != OPUS_OK) { ret = -4; goto done; }
                    if (gainQ8 != 0) opus_decoder_ctl(dec, OPUS_SET_GAIN(gainQ8));
                    out.channels = channels;
                    toSkip = preskip;
                    frame = (short *)malloc((size_t)MAX_FRAME * channels * sizeof(short));
                    if (!frame) { ret = -5; goto done; }
                } else if (packetIndex == 1) {
                    /* OpusTags: ignora */
                } else if (pktLen > 0) {
                    int n = opus_decode(dec, pkt, (opus_int32)pktLen, frame, MAX_FRAME, 0);
                    if (n > 0) {
                        size_t start = 0, cnt = (size_t)n;
                        if (toSkip > 0) {
                            size_t d = toSkip < cnt ? toSkip : cnt;
                            start = d; cnt -= d; toSkip -= d;
                        }
                        if (cnt > 0) {
                            if (!pcm_reserve(&out, cnt)) { ret = -5; goto done; }
                            memcpy(out.pcm + out.frames * (size_t)channels,
                                   frame + start * (size_t)channels,
                                   cnt * (size_t)channels * sizeof(short));
                            out.frames += cnt;
                        }
                    }
                    /* n < 0: pacote corrompido — pula e segue (como o player oficial) */
                }
                packetIndex++;
                pktLen = 0;
            }
        }

        if (granule >= 0) lastGranule = granule;
        pos = bodyPos + bodyLen;
        if (htype & 0x04) break;              /* fim do stream */
    }

    if (!dec) { ret = -2; goto done; }
    if (out.frames == 0) { ret = -6; goto done; }

    /* Corta o excedente final conforme a posição de grânulo da última página */
    if (lastGranule > 0) {
        long long valid = lastGranule - (long long)preskip;
        if (valid > 0 && (size_t)valid < out.frames) out.frames = (size_t)valid;
    }

    *outPcm = (void *)out.pcm;
    out.pcm = NULL;
    *outFrames = out.frames;
    *outChannels = (unsigned)channels;
    *outRate = OPUS_OUT_RATE;
    ret = 0;

done:
    if (dec) opus_decoder_destroy(dec);
    free(frame);
    free(pkt);
    free(out.pcm);
    return ret;
}

void ogg_opus_free(void *p) { free(p); }

/* Detecção rápida: o arquivo é Ogg com OpusHead nos primeiros bytes? */
int ogg_opus_sniff(const unsigned char *data, size_t size) {
    if (!data || size < 47) return 0;
    if (memcmp(data, "OggS", 4) != 0) return 0;
    size_t lim = size < 128 ? size : 128;
    for (size_t i = 27; i + 8 <= lim; i++)
        if (memcmp(data + i, "OpusHead", 8) == 0) return 1;
    return 0;
}
