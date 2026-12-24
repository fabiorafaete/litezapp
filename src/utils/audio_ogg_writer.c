/* Writes a recording as an Ogg Opus file, the format of WhatsApp voice messages. */
#include <opus.h>
#include <windows.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* ---- Encapsulamento Ogg (RFC 3533) para Opus (RFC 7845) ---- */
static unsigned int g_oggCrcTab[256];
static int g_oggCrcOk = 0;

static void ogg_crc_init(void) {
    if (g_oggCrcOk) return;
    for (unsigned int i = 0; i < 256; i++) {
        unsigned int r = i << 24;
        for (int j = 0; j < 8; j++)
            r = (r & 0x80000000u) ? ((r << 1) ^ 0x04c11db7u) : (r << 1);
        g_oggCrcTab[i] = r;
    }
    g_oggCrcOk = 1;
}

static unsigned int ogg_crc(const unsigned char* d, size_t n) {
    unsigned int crc = 0;
    for (size_t i = 0; i < n; i++)
        crc = (crc << 8) ^ g_oggCrcTab[((crc >> 24) & 0xFF) ^ d[i]];
    return crc;
}

typedef struct {
    FILE* f;
    unsigned int serial;
    unsigned int seq;
    unsigned char seg[255];
    int nseg;
    unsigned char* data;
    size_t dlen;
    long long granule;
    int werr;
} OggW;

static void ogg_flush(OggW* w, int flags) {
    if (w->nseg == 0 && !(flags & 0x04)) return;
    unsigned char hdr[27 + 255];
    memcpy(hdr, "OggS", 4);
    hdr[4] = 0;
    hdr[5] = (unsigned char)flags;
    for (int i = 0; i < 8; i++) hdr[6 + i] = (unsigned char)((unsigned long long)w->granule >> (8 * i));
    for (int i = 0; i < 4; i++) hdr[14 + i] = (unsigned char)(w->serial >> (8 * i));
    for (int i = 0; i < 4; i++) hdr[18 + i] = (unsigned char)(w->seq >> (8 * i));
    hdr[22] = hdr[23] = hdr[24] = hdr[25] = 0;
    hdr[26] = (unsigned char)w->nseg;
    memcpy(hdr + 27, w->seg, (size_t)w->nseg);
    size_t hlen = 27 + (size_t)w->nseg;

    unsigned int crc = 0;
    for (size_t i = 0; i < hlen; i++)
        crc = (crc << 8) ^ g_oggCrcTab[((crc >> 24) & 0xFF) ^ hdr[i]];
    for (size_t i = 0; i < w->dlen; i++)
        crc = (crc << 8) ^ g_oggCrcTab[((crc >> 24) & 0xFF) ^ w->data[i]];
    for (int i = 0; i < 4; i++) hdr[22 + i] = (unsigned char)(crc >> (8 * i));

    if (fwrite(hdr, 1, hlen, w->f) != hlen) w->werr = 1;
    if (w->dlen && fwrite(w->data, 1, w->dlen, w->f) != w->dlen) w->werr = 1;
    w->seq++;
    w->nseg = 0;
    w->dlen = 0;
}

/* adiciona um pacote; granule = posição (48 kHz) ao fim deste pacote */
static void ogg_add_packet(OggW* w, const unsigned char* p, size_t len, long long granule, int flagsPagina) {
    int need = (int)(len / 255) + 1;
    if (w->nseg + need > 255) ogg_flush(w, 0);
    size_t rest = len;
    while (rest >= 255) { w->seg[w->nseg++] = 255; rest -= 255; }
    w->seg[w->nseg++] = (unsigned char)rest;
    memcpy(w->data + w->dlen, p, len);
    w->dlen += len;
    w->granule = granule;
    (void)flagsPagina;
}

static FILE* abrir_arquivo_utf8(const char* utf8, const wchar_t* modo) {
    int n = MultiByteToWideChar(CP_UTF8, 0, utf8, -1, NULL, 0);
    if (n <= 0) return NULL;
    wchar_t* wp = (wchar_t*)malloc((size_t)n * sizeof(wchar_t));
    if (!wp) return NULL;
    MultiByteToWideChar(CP_UTF8, 0, utf8, -1, wp, n);
    FILE* f = _wfopen(wp, modo);
    free(wp);
    return f;
}

int gravar_pcm_para_ogg_opus(const char* filename, const short* pcm_data, size_t total_samples, int sample_rate, int channels) {
    if (!filename || !pcm_data || total_samples == 0 || channels < 1 || channels > 2) return -5;
    ogg_crc_init();

    int err = 0;
    /* Stereo is the sound of the computer. The voice mode filters it and 64 kbps is too little for music, so it goes
       in the audio mode at a rate where the loss of Opus is not heard. */
    int somDoPc = channels == 2;
    OpusEncoder* encoder = opus_encoder_create(sample_rate, channels,
        somDoPc ? OPUS_APPLICATION_AUDIO : OPUS_APPLICATION_VOIP, &err);
    if (err != OPUS_OK || !encoder) return -1;

    opus_encoder_ctl(encoder, OPUS_SET_BITRATE(somDoPc ? 256000 : 64000));
    opus_encoder_ctl(encoder, OPUS_SET_VBR(1));
    opus_encoder_ctl(encoder, OPUS_SET_SIGNAL(somDoPc ? OPUS_SIGNAL_MUSIC : OPUS_SIGNAL_VOICE));

    int lookahead = 0;
    opus_encoder_ctl(encoder, OPUS_GET_LOOKAHEAD(&lookahead));
    int preskip = (int)((long long)lookahead * 48000 / sample_rate);

    FILE* f = abrir_arquivo_utf8(filename, L"wb");
    if (!f) { opus_encoder_destroy(encoder); return -2; }

    OggW w;
    memset(&w, 0, sizeof(w));
    w.f = f;
    w.serial = (unsigned int)GetTickCount() ^ 0x5A415041u;
    w.data = (unsigned char*)malloc(255 * 255 + 16);
    if (!w.data) { fclose(f); opus_encoder_destroy(encoder); return -3; }

    /* Página 1: OpusHead (BOS) */
    unsigned char head[19];
    memcpy(head, "OpusHead", 8);
    head[8]  = 1;
    head[9]  = (unsigned char)channels;
    head[10] = (unsigned char)(preskip & 0xFF);
    head[11] = (unsigned char)((preskip >> 8) & 0xFF);
    head[12] = (unsigned char)(sample_rate & 0xFF);
    head[13] = (unsigned char)((sample_rate >> 8) & 0xFF);
    head[14] = (unsigned char)((sample_rate >> 16) & 0xFF);
    head[15] = (unsigned char)((sample_rate >> 24) & 0xFF);
    head[16] = 0; head[17] = 0;
    head[18] = 0;
    ogg_add_packet(&w, head, 19, 0, 0);
    ogg_flush(&w, 0x02);

    /* Página 2: OpusTags */
    const char vendor[] = "ZapAcessivel";
    unsigned char tags[8 + 4 + 12 + 4];
    memcpy(tags, "OpusTags", 8);
    tags[8] = 12; tags[9] = 0; tags[10] = 0; tags[11] = 0;
    memcpy(tags + 12, vendor, 12);
    tags[24] = tags[25] = tags[26] = tags[27] = 0;
    ogg_add_packet(&w, tags, sizeof(tags), 0, 0);
    ogg_flush(&w, 0);

    /* Áudio */
    int frame_size = sample_rate / 50; /* 20 ms por canal */
    size_t per_ch = total_samples / (size_t)channels;
    /* The encoder delays the sound by the lookahead: without room for it, the last milliseconds are cut. */
    size_t nframes = (per_ch + (size_t)lookahead + (size_t)frame_size - 1) / (size_t)frame_size;
    long long realGranule = (long long)preskip + (long long)((double)per_ch * 48000.0 / (double)sample_rate);

    short* tmp = (short*)calloc((size_t)frame_size * (size_t)channels, sizeof(short));
    unsigned char out_packet[4000];
    int rc = 0;
    if (!tmp) rc = -3;

    for (size_t i = 0; i < nframes && rc == 0; i++) {
        size_t off = i * (size_t)frame_size;
        const short* src = pcm_data + off * (size_t)channels;
        if (off + (size_t)frame_size > per_ch) {
            size_t resta = off < per_ch ? per_ch - off : 0;
            memset(tmp, 0, (size_t)frame_size * (size_t)channels * sizeof(short));
            if (resta) memcpy(tmp, src, resta * (size_t)channels * sizeof(short));
            src = tmp;
        }
        int nb = opus_encode(encoder, src, frame_size, out_packet, (opus_int32)sizeof(out_packet));
        if (nb < 0) { rc = -4; break; }
        int ultimo = (i + 1 == nframes);
        long long gran = ultimo ? realGranule : (long long)preskip + (long long)(i + 1) * 960;
        if (gran > realGranule) gran = realGranule;
        ogg_add_packet(&w, out_packet, (size_t)nb, gran, 0);
        if (ultimo) ogg_flush(&w, 0x04); /* EOS */
    }

    if (rc == 0 && w.nseg > 0) ogg_flush(&w, 0x04);
    if (w.werr && rc == 0) rc = -6;

    free(tmp);
    free(w.data);
    fclose(f);
    opus_encoder_destroy(encoder);
    return rc;
}
