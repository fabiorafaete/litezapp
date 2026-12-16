/* LiteZapp: microfone e alto-falante da ligação em C puro. Ver lz_audio.h.
 *
 * Por que em C: com o malgo, o callback da miniaudio entrava no runtime do Go a cada período (cgo callback),
 * alocava memória e disputava um sync.Mutex com uma goroutine comum. Coleta de lixo ou CPU ocupada viravam
 * buraco no áudio. Aqui a thread de áudio só copia de/para o anel SPSC (lz_anel.h) e nunca chama o Go. */

#define MA_NO_DECODING
#define MA_NO_ENCODING
#define MA_NO_GENERATION
#define MA_NO_RESOURCE_MANAGER
#define MA_NO_NODE_GRAPH
#define MA_NO_ENGINE
#define MINIAUDIO_IMPLEMENTATION
#include "miniaudio.h"

#include "lz_anel.h"
#include "lz_audio.h"

#ifdef _WIN32
#include <windows.h>
#else
#include <time.h>
#endif

#define LZ_PERIODO_MS 10u
#define LZ_CAP_ENTRADA 16384u /* ~1 s a 16 kHz */
#define LZ_CAP_SAIDA 32768u   /* ~2 s a 16 kHz (o teto de atraso do Go mantém bem abaixo disto) */

struct LzAudio {
    ma_context ctx;
    ma_device captura, reproducao;
    int ctxOk, capturaOk, reproducaoOk;
    LzAnel entrada, saida;
    _Atomic uint32_t faltas;
    _Atomic int jaTocou;
#ifdef _WIN32
    HANDLE temEntrada; /* auto-reset: a captura sinaliza a cada período */
#endif
};

static void lz_cb_entrada(ma_device *d, void *out, const void *in, ma_uint32 n) {
    (void)out;
    LzAudio *a = (LzAudio *)d->pUserData;
    if (in) lz_anel_escrever(&a->entrada, (const int16_t *)in, n); /* fila cheia: o excesso é descartado */
#ifdef _WIN32
    SetEvent(a->temEntrada);
#endif
}

static void lz_cb_saida(ma_device *d, void *out, const void *in, ma_uint32 n) {
    (void)in;
    LzAudio *a = (LzAudio *)d->pUserData;
    uint32_t k = lz_anel_ler(&a->saida, (int16_t *)out, n);
    if (k > 0) atomic_store_explicit(&a->jaTocou, 1, memory_order_relaxed);
    if (k < n) {
        memset((int16_t *)out + k, 0, (size_t)(n - k) * sizeof(int16_t)); /* falta de dados: silêncio */
        if (atomic_load_explicit(&a->jaTocou, memory_order_relaxed))
            atomic_fetch_add_explicit(&a->faltas, 1, memory_order_relaxed);
    }
}

static ma_result lz_abrir_dispositivo(LzAudio *a, ma_device_type tipo, uint32_t taxa, ma_device *d) {
    ma_device_config dc = ma_device_config_init(tipo);
    dc.sampleRate = taxa;
    dc.periodSizeInMilliseconds = LZ_PERIODO_MS;
    dc.performanceProfile = ma_performance_profile_low_latency;
    dc.pUserData = a;
    dc.alsa.noMMap = MA_TRUE;
    if (tipo == ma_device_type_capture) {
        dc.capture.format = ma_format_s16;
        dc.capture.channels = 1;
        dc.dataCallback = lz_cb_entrada;
    } else {
        dc.playback.format = ma_format_s16;
        dc.playback.channels = 1;
        dc.dataCallback = lz_cb_saida;
    }
    ma_result r = ma_device_init(&a->ctx, &dc, d);
    if (r != MA_SUCCESS) return r;
    r = ma_device_start(d);
    if (r != MA_SUCCESS) ma_device_uninit(d);
    return r;
}

LzAudio *lz_audio_abrir(uint32_t taxa, int captura, int reproducao, int *erro) {
    *erro = 0;
    LzAudio *a = (LzAudio *)calloc(1, sizeof(LzAudio));
    if (!a) { *erro = MA_OUT_OF_MEMORY; return NULL; }
    atomic_init(&a->faltas, 0);
    atomic_init(&a->jaTocou, 0);
    if (!lz_anel_iniciar(&a->entrada, LZ_CAP_ENTRADA) || !lz_anel_iniciar(&a->saida, LZ_CAP_SAIDA)) {
        *erro = MA_OUT_OF_MEMORY;
        lz_audio_liberar(a);
        return NULL;
    }
#ifdef _WIN32
    a->temEntrada = CreateEventW(NULL, FALSE, FALSE, NULL);
#endif
    ma_context_config cc = ma_context_config_init();
    cc.threadPriority = ma_thread_priority_realtime;
    ma_result r = ma_context_init(NULL, 0, &cc, &a->ctx);
    if (r != MA_SUCCESS) { *erro = r; lz_audio_liberar(a); return NULL; }
    a->ctxOk = 1;
    if (captura) {
        r = lz_abrir_dispositivo(a, ma_device_type_capture, taxa, &a->captura);
        if (r != MA_SUCCESS) { *erro = r; lz_audio_liberar(a); return NULL; }
        a->capturaOk = 1;
    }
    if (reproducao) {
        r = lz_abrir_dispositivo(a, ma_device_type_playback, taxa, &a->reproducao);
        if (r != MA_SUCCESS) { *erro = r; lz_audio_fechar_captura(a); lz_audio_liberar(a); return NULL; }
        a->reproducaoOk = 1;
    }
    return a;
}

void lz_audio_fechar_captura(LzAudio *a) {
    if (a && a->capturaOk) {
        ma_device_uninit(&a->captura); /* para o dispositivo e espera o callback terminar */
        a->capturaOk = 0;
    }
    lz_audio_acordar_entrada(a);
}

void lz_audio_fechar_reproducao(LzAudio *a) {
    if (a && a->reproducaoOk) {
        ma_device_uninit(&a->reproducao);
        a->reproducaoOk = 0;
    }
}

void lz_audio_liberar(LzAudio *a) {
    if (!a) return;
    lz_audio_fechar_captura(a);
    lz_audio_fechar_reproducao(a);
    if (a->ctxOk) ma_context_uninit(&a->ctx);
#ifdef _WIN32
    if (a->temEntrada) CloseHandle(a->temEntrada);
#endif
    lz_anel_liberar(&a->entrada);
    lz_anel_liberar(&a->saida);
    free(a);
}

uint32_t lz_audio_entrada_disponivel(LzAudio *a) { return lz_anel_disponivel(&a->entrada); }
uint32_t lz_audio_ler_entrada(LzAudio *a, int16_t *dst, uint32_t n) { return lz_anel_ler(&a->entrada, dst, n); }
uint32_t lz_audio_descartar_entrada(LzAudio *a, uint32_t n) { return lz_anel_descartar(&a->entrada, n); }

void lz_audio_esperar_entrada(LzAudio *a, uint32_t ms) {
#ifdef _WIN32
    WaitForSingleObject(a->temEntrada, ms);
#else
    (void)a;
    struct timespec ts = { 0, 2 * 1000000L }; /* sem evento portátil: espera curta */
    if (ms < 2) ts.tv_nsec = (long)ms * 1000000L;
    nanosleep(&ts, NULL);
#endif
}

void lz_audio_acordar_entrada(LzAudio *a) {
#ifdef _WIN32
    if (a && a->temEntrada) SetEvent(a->temEntrada);
#else
    (void)a;
#endif
}

uint32_t lz_audio_saida_disponivel(LzAudio *a) { return lz_anel_disponivel(&a->saida); }
uint32_t lz_audio_escrever_saida(LzAudio *a, const int16_t *src, uint32_t n) { return lz_anel_escrever(&a->saida, src, n); }
uint32_t lz_audio_faltas_saida(LzAudio *a) { return atomic_load_explicit(&a->faltas, memory_order_relaxed); }

LzAudio *lz_audio_abrir_sem_hw(void) {
    LzAudio *a = (LzAudio *)calloc(1, sizeof(LzAudio));
    if (!a) return NULL;
    atomic_init(&a->faltas, 0);
    atomic_init(&a->jaTocou, 0);
    if (!lz_anel_iniciar(&a->entrada, LZ_CAP_ENTRADA) || !lz_anel_iniciar(&a->saida, LZ_CAP_SAIDA)) {
        lz_audio_liberar(a);
        return NULL;
    }
#ifdef _WIN32
    a->temEntrada = CreateEventW(NULL, FALSE, FALSE, NULL);
#endif
    return a;
}

uint32_t lz_audio_injetar_entrada(LzAudio *a, const int16_t *src, uint32_t n) {
    uint32_t k = lz_anel_escrever(&a->entrada, src, n);
#ifdef _WIN32
    if (a && a->temEntrada) SetEvent(a->temEntrada);
#endif
    return k;
}

uint32_t lz_audio_drenar_saida(LzAudio *a, int16_t *dst, uint32_t n) {
    return lz_anel_ler(&a->saida, dst, n);
}
