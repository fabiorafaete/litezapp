/* Sound devices, recording and the miniaudio engine. Used by audio_native.nim. */
#define MINIAUDIO_IMPLEMENTATION
#include "miniaudio.h"
#include <windows.h>
#include <mmreg.h>
#include <objbase.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

static ma_device g_capDevice;
static ma_device g_micDevice;
static int g_micAtivo = 0;
static char* g_micBuffer = NULL;
static size_t g_micSize = 0;
static size_t g_micCap = 0;
static bool g_isCapturing = false;
static char* g_capBuffer = NULL;
static size_t g_capSize = 0;
static int g_capCanais = 1;   /* 1 = microfone (mono); 2 = som do computador (estéreo) */
int lz_cap_canais(void) { return g_capCanais; }
static size_t g_capCap = 0;
static volatile int g_capPaused = 0;
static int g_capDeviceLigado = 0;
static volatile float g_capNivelAtual = 0.0f;     /* pico 0..1 do bloco mais recente, para o medidor */
static char g_dispositivoEntradaPreferido[256] = ""; /* "" = padrão do sistema */
static char g_dispositivoSaidaPreferido[256] = "";  /* "" = padrão do sistema */

/* ma_device/ma_engine guardam o PONTEIRO do contexto que recebem (não copiam) e o usam durante toda
   a vida deles — por isso o contexto de cada um precisa ser global/persistente, nunca uma variável
   local de função, senão o ponteiro fica pendurado (use-after-return) na primeira reprodução/captura
   seguinte. g_capCtxValido/g_outCtxValido controlam se há um ma_context já inicializado para liberar
   antes de criar outro. */
static ma_context g_capCtx;
static int g_capCtxValido = 0;
static ma_context g_outCtx;
static int g_outCtxValido = 0;

void ma_capture_data_callback(ma_device* pDevice, void* pOutput, const void* pInput, ma_uint32 frameCount) {
    if (!pInput || frameCount == 0 || g_capPaused) return;
    size_t bytes = (size_t)frameCount * pDevice->capture.channels * ma_get_bytes_per_sample(pDevice->capture.format);

    /* Pico do bloco (amostras s16 mono), para o medidor de volume do microfone na tela de Configurações. */
    const int16_t* amostras = (const int16_t*)pInput;
    ma_uint32 nAmostras = frameCount * pDevice->capture.channels;
    int32_t pico = 0;   /* int32: -v de um int16_t no mínimo (-32768) não cabe de volta em int16_t */
    for (ma_uint32 i = 0; i < nAmostras; i++) {
        int32_t v = (int32_t)amostras[i];
        int32_t a = v < 0 ? -v : v;
        if (a > pico) pico = a;
    }
    g_capNivelAtual = (float)pico / 32768.0f;

    if (g_capSize + bytes > g_capCap) {
        size_t ncap = g_capCap ? g_capCap * 2 : 1024 * 64;
        while (g_capSize + bytes > ncap) ncap *= 2;
        char* nb = (char*)realloc(g_capBuffer, ncap);
        if (!nb) return;
        g_capBuffer = nb;
        g_capCap = ncap;
    }
    memcpy(g_capBuffer + g_capSize, pInput, bytes);
    g_capSize += bytes;
}

/* Segundo dispositivo (microfone) enquanto o loopback enche g_capBuffer. */
void ma_mic_mix_callback(ma_device* pDevice, void* pOutput, const void* pInput, ma_uint32 frameCount) {
    (void)pOutput;
    if (!pInput || frameCount == 0 || g_capPaused) return;
    size_t bytes = (size_t)frameCount * pDevice->capture.channels * ma_get_bytes_per_sample(pDevice->capture.format);
    if (!g_micBuffer) {
        g_micCap = 1024 * 128;
        g_micBuffer = (char*)malloc(g_micCap);
        if (!g_micBuffer) return;
    }
    if (g_micSize + bytes > g_micCap) {
        size_t ncap = g_micCap ? g_micCap * 2 : 1024 * 64;
        while (g_micSize + bytes > ncap) ncap *= 2;
        char* nb = (char*)realloc(g_micBuffer, ncap);
        if (!nb) return;
        g_micBuffer = nb;
        g_micCap = ncap;
    }
    memcpy(g_micBuffer + g_micSize, pInput, bytes);
    g_micSize += bytes;
}

/* Sum of several sources to 16 bits. A sum above the limit lowers the whole recording: cutting only the peaks distorts. */
static void lz_soma_para_s16(const int32_t* soma, int16_t* out, size_t n) {
    int32_t pico = 0;
    for (size_t i = 0; i < n; i++) {
        int32_t a = soma[i] < 0 ? -soma[i] : soma[i];
        if (a > pico) pico = a;
    }
    double ganho = pico > 32767 ? 32767.0 / (double)pico : 1.0;
    for (size_t i = 0; i < n; i++)
        out[i] = ganho == 1.0 ? (int16_t)soma[i] : (int16_t)lrint((double)soma[i] * ganho);
}

static void lz_misturar_microfone(void) {
    if (g_micSize < 2 || !g_micBuffer) {
        free(g_micBuffer);
        g_micBuffer = NULL;
        g_micSize = 0;
        g_micCap = 0;
        return;
    }
    /* O microfone é mono: a mesma voz vai nos dois lados do som do computador. */
    size_t ch = g_capCanais > 1 ? 2 : 1;
    size_t nL = g_capSize / 2 / ch;     /* quadros do computador */
    size_t nM = g_micSize / 2;          /* quadros do microfone */
    size_t n = nL > nM ? nL : nM;
    int16_t* out = (int16_t*)malloc(n * ch * 2);
    int32_t* soma = (int32_t*)malloc(n * ch * sizeof(int32_t));
    if (!out || !soma) { free(out); free(soma); return; }
    int16_t* loop = (int16_t*)g_capBuffer;
    int16_t* mic = (int16_t*)g_micBuffer;
    for (size_t i = 0; i < n; i++) {
        int32_t m = i < nM ? (int32_t)mic[i] : 0;
        for (size_t c = 0; c < ch; c++) soma[i * ch + c] = (i < nL ? (int32_t)loop[i * ch + c] : 0) + m;
    }
    lz_soma_para_s16(soma, out, n * ch);
    free(soma);
    free(g_capBuffer);
    g_capBuffer = (char*)out;
    g_capSize = n * ch * 2;
    g_capCap = n * ch * 2;
    free(g_micBuffer);
    g_micBuffer = NULL;
    g_micSize = 0;
    g_micCap = 0;
}

/* Preenche *pId com o id do dispositivo de áudio (playback=0 / capture=1) cujo nome é `nome`.
   Retorna 1 se achou, 0 se não (nome vazio ou não encontrado: usa-se NULL = padrão do sistema). */
static int lz_audio_achar_id(ma_context* ctx, int tipoCaptura, const char* nome, ma_device_id* pId) {
    if (!nome || nome[0] == '\0') return 0;
    ma_device_info* pPlayback; ma_uint32 nPlayback;
    ma_device_info* pCapture; ma_uint32 nCapture;
    if (ma_context_get_devices(ctx, &pPlayback, &nPlayback, &pCapture, &nCapture) != MA_SUCCESS) return 0;
    ma_device_info* lista = tipoCaptura ? pCapture : pPlayback;
    ma_uint32 n = tipoCaptura ? nCapture : nPlayback;
    for (ma_uint32 i = 0; i < n; i++) {
        if (strcmp(lista[i].name, nome) == 0) { *pId = lista[i].id; return 1; }
    }
    return 0;
}

/* Lista os nomes dos dispositivos (playback=0 / capture=1) em out[][256]; retorna a quantidade. */
int lz_audio_listar_dispositivos(int tipoCaptura, char out[][256], int maxN) {
    ma_context ctx;
    if (ma_context_init(NULL, 0, NULL, &ctx) != MA_SUCCESS) return 0;
    ma_device_info* pPlayback; ma_uint32 nPlayback;
    ma_device_info* pCapture; ma_uint32 nCapture;
    if (ma_context_get_devices(&ctx, &pPlayback, &nPlayback, &pCapture, &nCapture) != MA_SUCCESS) {
        ma_context_uninit(&ctx);
        return 0;
    }
    ma_device_info* lista = tipoCaptura ? pCapture : pPlayback;
    ma_uint32 n = tipoCaptura ? nCapture : nPlayback;
    int count = 0;
    for (ma_uint32 i = 0; i < n && count < maxN; i++) {
        strncpy(out[count], lista[i].name, 255);
        out[count][255] = 0;
        count++;
    }
    ma_context_uninit(&ctx);
    return count;
}

/* Reinicia o motor de reprodução (ma_engine) usando o dispositivo de saída `nome` ("" = padrão).
   Quem chama garante que nada está tocando nesse momento (ver audio.nim: definirDispositivoSaida).
   Retorna 1 se o dispositivo PEDIDO (ou o padrão, quando nome == "") ficou de fato em uso; 2 se
   `nome` não foi encontrado (desconectado) e o engine caiu para o padrão do sistema; 0 se nem o
   padrão funcionou — sem motor de áudio até preaquecerMotorAudio tentar de novo. Em qualquer caso
   que não seja 0, o engine sai desta função num estado utilizável. */
int lz_audio_definir_saida(ma_engine* engine, const char* nome) {
    strncpy(g_dispositivoSaidaPreferido, nome ? nome : "", sizeof(g_dispositivoSaidaPreferido) - 1);
    g_dispositivoSaidaPreferido[sizeof(g_dispositivoSaidaPreferido) - 1] = 0;
    /* ma_engine guarda o PONTEIRO do contexto (cfg.pContext), não uma cópia — por isso o
       ma_context_init abaixo tem que ser direto em g_outCtx (endereço global estável), nunca numa
       variável local, senão o engine fica com um ponteiro para memória da pilha já desfeita. */
    int nomeVazio = (!nome || nome[0] == '\0');
    ma_engine_uninit(engine);                 /* para de usar o contexto antigo (se havia) */
    if (g_outCtxValido) { ma_context_uninit(&g_outCtx); g_outCtxValido = 0; }

    static ma_device_id idGuardado;
    int achouPedido = 0;
    if (!nomeVazio && ma_context_init(NULL, 0, NULL, &g_outCtx) == MA_SUCCESS) {
        g_outCtxValido = 1;
        achouPedido = lz_audio_achar_id(&g_outCtx, 0, nome, &idGuardado);
        if (!achouPedido) { ma_context_uninit(&g_outCtx); g_outCtxValido = 0; }
    }

    if (achouPedido) {
        ma_engine_config cfg = ma_engine_config_init();
        cfg.pContext = &g_outCtx;
        cfg.pPlaybackDeviceID = &idGuardado;
        if (ma_engine_init(&cfg, engine) == MA_SUCCESS) return 1;   /* dispositivo pedido, em uso */
        ma_context_uninit(&g_outCtx);
        g_outCtxValido = 0;
    }

    /* nome == "", ou o dispositivo pedido não existe mais, ou falhou ao abrir nele: cai no padrão
       do sistema (contexto interno automático do próprio engine). */
    ma_engine_config cfgPadrao = ma_engine_config_init();
    if (ma_engine_init(&cfgPadrao, engine) == MA_SUCCESS) return nomeVazio ? 1 : 2;
    return 0;
}

/* Define qual dispositivo de entrada start_miniaudio_capture deve abrir a partir de agora
   ("" = padrão do sistema). Não afeta uma captura já em andamento. */
void lz_audio_definir_entrada_preferida(const char* nome) {
    if (!nome) nome = "";
    strncpy(g_dispositivoEntradaPreferido, nome, sizeof(g_dispositivoEntradaPreferido) - 1);
    g_dispositivoEntradaPreferido[sizeof(g_dispositivoEntradaPreferido) - 1] = 0;
}

float lz_audio_nivel_captura_atual(void) { return g_capNivelAtual; }

/* Teste do microfone com retorno: o que entra no microfone sai na hora no dispositivo de saída escolhido
   (aparelho duplex: um callback lê o microfone e escreve na saída). Também mede o pico para o medidor. */

static ma_context g_monCtx;
static int g_monCtxValido = 0;
static ma_device g_monDevice;
static int g_monLigado = 0;

static void lz_monitor_callback(ma_device* pDevice, void* pOutput, const void* pInput, ma_uint32 frameCount) {
    (void)pDevice;
    if (!pOutput || frameCount == 0) return;
    if (!pInput) { memset(pOutput, 0, (size_t)frameCount * 2); return; }
    const int16_t* in = (const int16_t*)pInput;
    int32_t pico = 0;
    for (ma_uint32 i = 0; i < frameCount; i++) {
        int32_t v = (int32_t)in[i];
        int32_t a = v < 0 ? -v : v;
        if (a > pico) pico = a;
    }
    g_capNivelAtual = (float)pico / 32768.0f;
    memcpy(pOutput, pInput, (size_t)frameCount * 2);
}

int lz_monitor_microfone_iniciar(void) {
    if (g_monLigado || g_isCapturing) return -1;
    g_capNivelAtual = 0.0f;
    ma_device_config config = ma_device_config_init(ma_device_type_duplex);
    config.capture.format   = ma_format_s16;
    config.capture.channels = 1;
    config.playback.format   = ma_format_s16;
    config.playback.channels = 1;
    config.sampleRate       = 48000;
    config.periodSizeInMilliseconds = 10;   /* atraso curto: ouvir a própria voz quase na hora */
    config.dataCallback     = lz_monitor_callback;
    static ma_device_id idEnt, idSai;
    ma_context* pCtx = NULL;
    if (g_monCtxValido) { ma_context_uninit(&g_monCtx); g_monCtxValido = 0; }
    if (ma_context_init(NULL, 0, NULL, &g_monCtx) == MA_SUCCESS) {
        g_monCtxValido = 1;
        pCtx = &g_monCtx;
        if (lz_audio_achar_id(&g_monCtx, 1, g_dispositivoEntradaPreferido, &idEnt)) config.capture.pDeviceID = &idEnt;
        if (lz_audio_achar_id(&g_monCtx, 0, g_dispositivoSaidaPreferido, &idSai)) config.playback.pDeviceID = &idSai;
    }
    if (ma_device_init(pCtx, &config, &g_monDevice) != MA_SUCCESS) {
        if (g_monCtxValido) { ma_context_uninit(&g_monCtx); g_monCtxValido = 0; }
        return -3;
    }
    if (ma_device_start(&g_monDevice) != MA_SUCCESS) {
        ma_device_uninit(&g_monDevice);
        if (g_monCtxValido) { ma_context_uninit(&g_monCtx); g_monCtxValido = 0; }
        return -4;
    }
    g_monLigado = 1;
    return 0;
}

void lz_monitor_microfone_parar(void) {
    if (!g_monLigado) return;
    ma_device_uninit(&g_monDevice);
    if (g_monCtxValido) { ma_context_uninit(&g_monCtx); g_monCtxValido = 0; }
    g_monLigado = 0;
    g_capNivelAtual = 0.0f;
}

int start_miniaudio_capture(void) {
    if (g_isCapturing) return -1;
    g_capSize = 0;
    g_capCanais = 1;
    g_capPaused = 0;
    g_capNivelAtual = 0.0f;
    if (!g_capBuffer) {
        g_capCap = 1024 * 128;
        g_capBuffer = (char*)malloc(g_capCap);
    }
    if (!g_capBuffer) return -2;

    ma_device_config config = ma_device_config_init(ma_device_type_capture);
    config.capture.format   = ma_format_s16;
    config.capture.channels = 1;
    config.sampleRate       = 48000;
    config.dataCallback     = ma_capture_data_callback;
    config.pUserData        = NULL;

    /* ma_device guarda o PONTEIRO do contexto, não uma cópia — por isso usa-se g_capCtx (endereço
       global estável) em vez de uma variável local, e ele é liberado só no stop_miniaudio_capture
       (depois do ma_device_uninit), nunca aqui. */
    static ma_device_id idEntrada;
    if (g_capCtxValido) { ma_context_uninit(&g_capCtx); g_capCtxValido = 0; }
    ma_context* pCtxEntrada = NULL;
    if (ma_context_init(NULL, 0, NULL, &g_capCtx) == MA_SUCCESS) {
        g_capCtxValido = 1;
        pCtxEntrada = &g_capCtx;
        if (lz_audio_achar_id(&g_capCtx, 1, g_dispositivoEntradaPreferido, &idEntrada))
            config.capture.pDeviceID = &idEntrada;
    }

    if (ma_device_init(pCtxEntrada, &config, &g_capDevice) != MA_SUCCESS) {
        if (g_capCtxValido) { ma_context_uninit(&g_capCtx); g_capCtxValido = 0; }
        return -3;
    }

    if (ma_device_start(&g_capDevice) != MA_SUCCESS) {
        ma_device_uninit(&g_capDevice);
        if (g_capCtxValido) { ma_context_uninit(&g_capCtx); g_capCtxValido = 0; }
        return -4;
    }

    g_isCapturing = true;
    g_capDeviceLigado = 1;
    return 0;
}

/* Loopback do dispositivo de saída padrão. comMic != 0 abre também o microfone e mistura na hora de parar.
   Retorna 0 com os dois, 1 se o microfone falhou e ficou só o computador, negativo se o loopback falhou. */
int start_miniaudio_loopback(int comMic) {
    if (g_isCapturing) return -1;
    g_capSize = 0;
    g_capCanais = 2;
    g_capPaused = 0;
    g_capNivelAtual = 0.0f;
    g_micAtivo = 0;
    g_micSize = 0;
    if (!g_capBuffer) {
        g_capCap = 1024 * 128;
        g_capBuffer = (char*)malloc(g_capCap);
    }
    if (!g_capBuffer) return -2;
    if (g_capCtxValido) { ma_context_uninit(&g_capCtx); g_capCtxValido = 0; }

    ma_device_config config = ma_device_config_init(ma_device_type_loopback);
    config.capture.format    = ma_format_s16;
    config.capture.channels  = 2;
    config.playback.format   = ma_format_s16;
    config.playback.channels = 2;
    config.sampleRate        = 48000;
    config.dataCallback      = ma_capture_data_callback;

    if (ma_device_init(NULL, &config, &g_capDevice) != MA_SUCCESS) return -3;
    if (ma_device_start(&g_capDevice) != MA_SUCCESS) {
        ma_device_uninit(&g_capDevice);
        return -4;
    }
    g_isCapturing = true;
    g_capDeviceLigado = 1;

    if (!comMic) return 0;

    ma_device_config mic = ma_device_config_init(ma_device_type_capture);
    mic.capture.format   = ma_format_s16;
    mic.capture.channels = 1;
    mic.sampleRate       = 48000;
    mic.dataCallback     = ma_mic_mix_callback;

    static ma_device_id idEntrada;
    ma_context* pCtx = NULL;
    if (ma_context_init(NULL, 0, NULL, &g_capCtx) == MA_SUCCESS) {
        g_capCtxValido = 1;
        pCtx = &g_capCtx;
        if (lz_audio_achar_id(&g_capCtx, 1, g_dispositivoEntradaPreferido, &idEntrada))
            mic.capture.pDeviceID = &idEntrada;
    }
    if (ma_device_init(pCtx, &mic, &g_micDevice) != MA_SUCCESS) {
        if (g_capCtxValido) { ma_context_uninit(&g_capCtx); g_capCtxValido = 0; }
        return 1;
    }
    if (ma_device_start(&g_micDevice) != MA_SUCCESS) {
        ma_device_uninit(&g_micDevice);
        if (g_capCtxValido) { ma_context_uninit(&g_capCtx); g_capCtxValido = 0; }
        return 1;
    }
    g_micAtivo = 1;
    return 0;
}

#include "audio_process_capture.h"

size_t stop_miniaudio_capture(void** outData) {
    if (!g_isCapturing) return 0;
    g_capPaused = 0;
    if (g_pbThread) {
        g_pbRun = 0;
        WaitForSingleObject(g_pbThread, 5000);
        CloseHandle(g_pbThread);
        g_pbThread = NULL;
        lz_misturar_processos();
    }
    if (g_capDeviceLigado) {
        ma_device_stop(&g_capDevice);
        ma_device_uninit(&g_capDevice);
        g_capDeviceLigado = 0;
    }
    if (g_micAtivo) {
        ma_device_stop(&g_micDevice);
        ma_device_uninit(&g_micDevice);
        g_micAtivo = 0;
    }
    if (g_capCtxValido) { ma_context_uninit(&g_capCtx); g_capCtxValido = 0; }
    lz_misturar_microfone();
    g_isCapturing = false;
    g_capNivelAtual = 0.0f;
    *outData = g_capBuffer;
    size_t sz = g_capSize;
    g_capBuffer = NULL;
    g_capCap = 0;
    g_capSize = 0;
    return sz;
}

void pause_miniaudio_capture(int p) { g_capPaused = p ? 1 : 0; }

ma_engine* ma_alloc_engine_helper(void) { return (ma_engine*)calloc(1, sizeof(ma_engine)); }
void ma_free_engine_helper(ma_engine* p) { if (p) free(p); }
ma_sound* ma_alloc_sound_helper(void) { return (ma_sound*)calloc(1, sizeof(ma_sound)); }
void ma_free_sound_helper(ma_sound* p) { if (p) free(p); }
ma_audio_buffer* ma_alloc_abuf_helper(void) { return (ma_audio_buffer*)calloc(1, sizeof(ma_audio_buffer)); }
void ma_free_abuf_helper(ma_audio_buffer* p) { if (p) free(p); }

int ma_abuf_init_rate(ma_format fmt, ma_uint32 ch, ma_uint32 rate, ma_uint64 frames,
                      const void* data, ma_audio_buffer* buf) {
    ma_audio_buffer_config cfg = ma_audio_buffer_config_init(fmt, ch, frames, data, NULL);
    cfg.sampleRate = rate;
    return (int)ma_audio_buffer_init(&cfg, buf);
}
