## Módulo de Áudio Embutido (miniaudio.h + captura WASAPI + libopus externa + Media Foundation)
import winim/lean
import std/[os, strutils, base64, tables]
import winutil, acessibilidade, registro, sons, config, i18n
import opusdec
from midia import pastaCategoria, cmVoz

# Configuração de inclusão de diretórios e linkagem com a biblioteca libopus pré-compilada (.a/.lib) e Media Foundation
# Os caminhos (-I e -L) ficam no config.nims da raiz do projeto.
{.passC: "-DHAVE_CONFIG_H -DMA_NO_WEBAUDIO -DMA_NO_JACK".}
{.passL: "-lole32 -lmfuuid -lmingw32 -lopus".}

# Decodificador OGG Vorbis (stb_vorbis, domínio público), compilado à parte. O arquivo stb_vorbis.c
# fica na mesma pasta deste .nim. Serve para os sons do sistema em .ogg (a voz do WhatsApp é Opus).
{.compile: "stb_vorbis.c".}
proc stb_vorbis_decode_memory(mem: ptr uint8, len: cint, channels: ptr cint, sampleRate: ptr cint,
                              output: ptr ptr int16): cint {.importc, cdecl.}

{.emit: """
#define MINIAUDIO_IMPLEMENTATION
#include "miniaudio.h"
#include <opus.h>

#include <windows.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <mferror.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

/* Media Foundation sob demanda (sem import estático): o exe abre em Windows N/KN sem Media Feature Pack;
   lá só a decodificação via MF falha (mf_decode_file_to_pcm devolve -2). DLLs ficam carregadas até o fim. */
#define AUD_MF_FUNCOES(X) \
    X(mfplat, MFStartup) X(mfplat, MFShutdown) X(mfplat, MFCreateMediaType) X(mfrw, MFCreateSourceReaderFromURL)
#define AUD_MF_PTR(dll, f) static __typeof__(f) *aud_##f;
AUD_MF_FUNCOES(AUD_MF_PTR)

static INIT_ONCE audMfUma = INIT_ONCE_STATIC_INIT;
static BOOL audMfOk;

static BOOL CALLBACK audMfCarregar(PINIT_ONCE uma, PVOID param, PVOID *ctx) {
    (void)uma; (void)param; (void)ctx;
    HMODULE mfplat = LoadLibraryExW(L"mfplat.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
    HMODULE mfrw = LoadLibraryExW(L"mfreadwrite.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
    BOOL ok = mfplat && mfrw;
#define AUD_MF_SYM(dll, f) if (ok) ok = (aud_##f = (__typeof__(f) *)(void *)GetProcAddress(dll, #f)) != NULL;
    AUD_MF_FUNCOES(AUD_MF_SYM)
    if (!ok) {
        if (mfrw) FreeLibrary(mfrw);
        if (mfplat) FreeLibrary(mfplat);
    }
    audMfOk = ok;
    return TRUE;
}

static HRESULT audMFStartup(ULONG versao, DWORD flags) {
    InitOnceExecuteOnce(&audMfUma, audMfCarregar, NULL, NULL);
    return audMfOk ? aud_MFStartup(versao, flags) : HRESULT_FROM_WIN32(ERROR_MOD_NOT_FOUND);
}

#define MFStartup audMFStartup
#define MFShutdown aud_MFShutdown
#define MFCreateMediaType aud_MFCreateMediaType
#define MFCreateSourceReaderFromURL aud_MFCreateSourceReaderFromURL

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
    if (!out) return;
    int16_t* loop = (int16_t*)g_capBuffer;
    int16_t* mic = (int16_t*)g_micBuffer;
    for (size_t i = 0; i < n; i++) {
        int32_t m = i < nM ? (int32_t)mic[i] : 0;
        for (size_t c = 0; c < ch; c++) {
            int32_t s = (i < nL ? (int32_t)loop[i * ch + c] : 0) + m;
            if (s > 32767) s = 32767;
            if (s < -32768) s = -32768;
            out[i * ch + c] = (int16_t)s;
        }
    }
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

/* Captura só a árvore de processos pedida (loopback por PID, Windows 10 2004+). */
#define LZ_NPROC 8
static char* g_pbBuf[LZ_NPROC];
static size_t g_pbSize[LZ_NPROC];
static size_t g_pbLim[LZ_NPROC];
static int g_pbRate[LZ_NPROC];
static int g_pbCh[LZ_NPROC];
static int g_pbFloat[LZ_NPROC];
static void* g_pbClient[LZ_NPROC];
static void* g_pbCapCli[LZ_NPROC];
static double g_pbFase[LZ_NPROC];
static int g_pbN = 0;
static volatile int g_pbRun = 0;
static HANDLE g_pbThread = NULL;
static HANDLE g_pbPronto = NULL;
static DWORD g_pbPids[LZ_NPROC];
static int g_pbPedidos = 0;
static int g_pbResultado = -1;

static const GUID LZ_IID_IUnknown = {0x00000000,0x0000,0x0000,{0xC0,0x00,0x00,0x00,0x00,0x00,0x00,0x46}};
static const GUID LZ_IID_AudioClient = {0x1CB9AD4C,0xDBFA,0x4c32,{0xB1,0x78,0xC2,0xF5,0x68,0xA7,0x03,0xB2}};
static const GUID LZ_IID_Capture = {0xC8ADBD64,0xE71E,0x48a0,{0xA4,0xDE,0x18,0x5C,0x39,0x5C,0xD3,0x17}};
static const GUID LZ_IID_Handler = {0x41D949AB,0x9862,0x444A,{0x80,0xF6,0xC2,0x61,0x33,0x4D,0xA5,0xEB}};
static const GUID LZ_IID_Agile = {0x94EA2B94,0xE9CC,0x49E0,{0xC0,0xFF,0xEE,0x64,0xCA,0x8F,0x5B,0x90}};

typedef struct LzHandler {
    void** lpVtbl;
    LONG ref;
    HANDLE done;
    HRESULT hr;
    void* client;
} LzHandler;

static HRESULT STDMETHODCALLTYPE lz_h_qi(void* This, const GUID* riid, void** ppv) {
    LzHandler* h = (LzHandler*)This;
    if (!ppv) return (HRESULT)0x80004003;
    *ppv = NULL;
    if (memcmp(riid, &LZ_IID_IUnknown, sizeof(GUID)) == 0 || memcmp(riid, &LZ_IID_Handler, sizeof(GUID)) == 0 ||
        memcmp(riid, &LZ_IID_Agile, sizeof(GUID)) == 0) {
        *ppv = This;
        InterlockedIncrement(&h->ref);
        return 0;
    }
    return (HRESULT)0x80004002;
}
static ULONG STDMETHODCALLTYPE lz_h_add(void* This) { return (ULONG)InterlockedIncrement(&((LzHandler*)This)->ref); }
static ULONG STDMETHODCALLTYPE lz_h_rel(void* This) {
    ULONG r = (ULONG)InterlockedDecrement(&((LzHandler*)This)->ref);
    if (r == 0) free(This);
    return r;
}
static HRESULT STDMETHODCALLTYPE lz_h_done(void* This, void* op) {
    LzHandler* h = (LzHandler*)This;
    void** ov = *(void***)op;
    typedef HRESULT (STDMETHODCALLTYPE *FnGAR)(void*, HRESULT*, void**);
    HRESULT hrAct = 0;
    void* unk = NULL;
    HRESULT hr = ((FnGAR)ov[3])(op, &hrAct, &unk);
    h->hr = hr < 0 ? hr : hrAct;
    if (h->hr >= 0 && unk) {
        void** uv = *(void***)unk;
        typedef HRESULT (STDMETHODCALLTYPE *FnQI)(void*, const GUID*, void**);
        typedef ULONG (STDMETHODCALLTYPE *FnRel)(void*);
        ((FnQI)uv[0])(unk, &LZ_IID_AudioClient, &h->client);
        ((FnRel)uv[2])(unk);
    }
    SetEvent(h->done);
    return 0;
}

static int16_t lz_pb_s16(float x) {
    int32_t s = (int32_t)(x * 32767.0f);
    if (s > 32767) s = 32767;
    if (s < -32768) s = -32768;
    return (int16_t)s;
}

static void lz_pb_emit(int idx, float esq, float dir) {
    if (g_pbRate[idx] < 1000) g_pbRate[idx] = 48000;
    g_pbFase[idx] += 48000.0 / (double)g_pbRate[idx];
    while (g_pbFase[idx] >= 1.0) {
        g_pbFase[idx] -= 1.0;
        int16_t v[2] = { lz_pb_s16(esq), lz_pb_s16(dir) };
        if (g_pbSize[idx] + 4 > g_pbLim[idx]) {
            size_t ncap = g_pbLim[idx] ? g_pbLim[idx] * 2 : 1024 * 128;
            char* nb = (char*)realloc(g_pbBuf[idx], ncap);
            if (!nb) return;
            g_pbBuf[idx] = nb;
            g_pbLim[idx] = ncap;
        }
        memcpy(g_pbBuf[idx] + g_pbSize[idx], v, 4);
        g_pbSize[idx] += 4;
    }
}

static void lz_pb_quadro(int idx, const BYTE* data, UINT32 frames, DWORD flags) {
    int ch = g_pbCh[idx] > 0 ? g_pbCh[idx] : 1;
    for (UINT32 i = 0; i < frames; i++) {
        float esq = 0.0f, dir = 0.0f;
        if (!(flags & 2)) {   /* 2 = silêncio */
            int cd = ch >= 2 ? 1 : 0;
            if (g_pbFloat[idx]) {
                esq = ((const float*)data)[i * ch];
                dir = ((const float*)data)[i * ch + cd];
            } else {
                esq = ((const int16_t*)data)[i * ch] / 32768.0f;
                dir = ((const int16_t*)data)[i * ch + cd] / 32768.0f;
            }
        }
        lz_pb_emit(idx, esq, dir);
    }
}

static int lz_abrir_pid(DWORD pid) {
    if (g_pbN >= LZ_NPROC || pid == 0) return -1;
    static void* vtbl[4];
    static int vtblOk = 0;
    if (!vtblOk) { vtbl[0] = (void*)lz_h_qi; vtbl[1] = (void*)lz_h_add; vtbl[2] = (void*)lz_h_rel; vtbl[3] = (void*)lz_h_done; vtblOk = 1; }
    LzHandler* h = (LzHandler*)calloc(1, sizeof(LzHandler));
    if (!h) return -1;
    h->lpVtbl = vtbl;
    h->ref = 1;
    h->done = CreateEventW(NULL, TRUE, FALSE, NULL);
    h->hr = (HRESULT)0x80004005;

    struct { int tipo; DWORD alvo; int modo; } act;
    memset(&act, 0, sizeof act);
    act.tipo = 1;
    act.alvo = pid;
    struct { WORD vt, a, b, c; DWORD cb; void* dados; } prop;
    memset(&prop, 0, sizeof prop);
    prop.vt = 65;
    prop.cb = (DWORD)sizeof(act);
    prop.dados = &act;

    HMODULE dll = LoadLibraryW(L"mmdevapi.dll");
    typedef HRESULT (STDMETHODCALLTYPE *FnAct)(const wchar_t*, const GUID*, void*, void*, void**);
    FnAct fn = dll ? (FnAct)GetProcAddress(dll, "ActivateAudioInterfaceAsync") : NULL;
    void* op = NULL;
    HRESULT hr = fn ? fn(L"VAD\\Process_Loopback", &LZ_IID_AudioClient, &prop, h, &op) : (HRESULT)0x80004001;
    if (hr >= 0 && op) WaitForSingleObject(h->done, 5000);
    if (op) {
        void** ov = *(void***)op;
        typedef ULONG (STDMETHODCALLTYPE *FnRel)(void*);
        ((FnRel)ov[2])(op);
    }
    void* client = h->client;
    HRESULT hrCli = h->hr;
    CloseHandle(h->done);
    typedef ULONG (STDMETHODCALLTYPE *FnRelH)(void*);
    ((FnRelH)vtbl[2])(h);
    if (hr < 0 || hrCli < 0 || !client) return -1;

    void** cv = *(void***)client;
    typedef HRESULT (STDMETHODCALLTYPE *FnMix)(void*, WAVEFORMATEX**);
    typedef HRESULT (STDMETHODCALLTYPE *FnInit)(void*, int, DWORD, long long, long long, const WAVEFORMATEX*, const GUID*);
    typedef HRESULT (STDMETHODCALLTYPE *FnSvc)(void*, const GUID*, void**);
    typedef HRESULT (STDMETHODCALLTYPE *FnStart)(void*);
    typedef ULONG (STDMETHODCALLTYPE *FnRel)(void*);
    /* Mesmo formato do exemplo da Microsoft: PCM 16 bits, estéreo, 44100.
       LOOPBACK | AUTOCONVERTPCM isola o processo e converte para este formato. */
    WAVEFORMATEX pcm;
    memset(&pcm, 0, sizeof pcm);
    pcm.wFormatTag = 1;
    pcm.nChannels = 2;
    pcm.nSamplesPerSec = 44100;
    pcm.wBitsPerSample = 16;
    pcm.nBlockAlign = 4;
    pcm.nAvgBytesPerSec = 44100 * 4;
    int idx = g_pbN;
    g_pbCh[idx] = 2;
    g_pbRate[idx] = 44100;
    g_pbFloat[idx] = 0;
    HRESULT hrI = ((FnInit)cv[3])(client, 0, 0x00020000u | 0x80000000u, 0, 0, &pcm, NULL);
    if (hrI < 0) { ((FnRel)cv[2])(client); return -1; }
    void* cap = NULL;
    if (((FnSvc)cv[14])(client, &LZ_IID_Capture, &cap) < 0 || !cap) { ((FnRel)cv[2])(client); return -1; }
    if (((FnStart)cv[10])(client) < 0) {
        void** capv = *(void***)cap;
        ((FnRel)capv[2])(cap);
        ((FnRel)cv[2])(client);
        return -1;
    }
    g_pbClient[idx] = client;
    g_pbCapCli[idx] = cap;
    g_pbFase[idx] = 0;
    g_pbN++;
    return 0;
}

static void lz_ler_processos(void) {
    for (int i = 0; i < g_pbN; i++) {
        if (g_capPaused || !g_pbCapCli[i]) continue;
        void** v = *(void***)g_pbCapCli[i];
        typedef HRESULT (STDMETHODCALLTYPE *FnNext)(void*, UINT32*);
        typedef HRESULT (STDMETHODCALLTYPE *FnBuf)(void*, BYTE**, UINT32*, DWORD*, UINT64*, UINT64*);
        typedef HRESULT (STDMETHODCALLTYPE *FnRelB)(void*, UINT32);
        UINT32 pacote = 0;
        while (((FnNext)v[5])(g_pbCapCli[i], &pacote) >= 0 && pacote > 0) {
            BYTE* data = NULL;
            UINT32 frames = 0;
            DWORD flags = 0;
            if (((FnBuf)v[3])(g_pbCapCli[i], &data, &frames, &flags, NULL, NULL) < 0) break;
            lz_pb_quadro(i, data, frames, flags);
            ((FnRelB)v[4])(g_pbCapCli[i], frames);
        }
    }
}

static void lz_fechar_processos(void) {
    for (int i = 0; i < g_pbN; i++) {
        if (g_pbClient[i]) {
            void** cv = *(void***)g_pbClient[i];
            typedef HRESULT (STDMETHODCALLTYPE *FnStop)(void*);
            typedef ULONG (STDMETHODCALLTYPE *FnRel)(void*);
            ((FnStop)cv[11])(g_pbClient[i]);
            if (g_pbCapCli[i]) {
                void** capv = *(void***)g_pbCapCli[i];
                ((FnRel)capv[2])(g_pbCapCli[i]);
            }
            ((FnRel)cv[2])(g_pbClient[i]);
        }
        g_pbClient[i] = NULL;
        g_pbCapCli[i] = NULL;
    }
}

static void lz_misturar_processos(void) {
    size_t n = 0;
    for (int i = 0; i < g_pbN; i++) {
        size_t ns = g_pbSize[i] / 2;
        if (ns > n) n = ns;
    }
    if (n > 0) {
        int32_t* acc = (int32_t*)calloc(n, sizeof(int32_t));
        int16_t* out = acc ? (int16_t*)malloc(n * 2) : NULL;
        if (acc && out) {
            for (int i = 0; i < g_pbN; i++) {
                int16_t* s = (int16_t*)g_pbBuf[i];
                size_t ns = g_pbSize[i] / 2;
                for (size_t j = 0; j < ns; j++) acc[j] += s[j];
            }
            for (size_t j = 0; j < n; j++) {
                int32_t s = acc[j];
                if (s > 32767) s = 32767;
                if (s < -32768) s = -32768;
                out[j] = (int16_t)s;
            }
            free(g_capBuffer);
            g_capBuffer = (char*)out;
            g_capSize = n * 2;
            g_capCap = n * 2;
        } else {
            free(out);
        }
        free(acc);
    }
    for (int i = 0; i < LZ_NPROC; i++) {
        free(g_pbBuf[i]);
        g_pbBuf[i] = NULL;
        g_pbSize[i] = 0;
        g_pbLim[i] = 0;
    }
    g_pbN = 0;
}

static DWORD WINAPI lz_thread_processos(void* unused) {
    (void)unused;
    CoInitializeEx(NULL, 0);
    g_pbN = 0;
    g_pbResultado = -5;
    for (int i = 0; i < g_pbPedidos; i++) {
        if (lz_abrir_pid(g_pbPids[i]) == 0) g_pbResultado = 0;
    }
    SetEvent(g_pbPronto);
    if (g_pbResultado < 0) { CoUninitialize(); return 0; }
    while (g_pbRun) {
        lz_ler_processos();
        Sleep(10);
    }
    lz_fechar_processos();
    CoUninitialize();
    return 0;
}

/* 0 = abriu ao menos um processo. Negativo = nenhum. O microfone, se pedido, é o mesmo de sempre. */
int start_captura_processos(const uint32_t* pids, int n, int comMic) {
    if (g_isCapturing || !pids || n < 1) return -1;
    if (n > LZ_NPROC) n = LZ_NPROC;
    g_capSize = 0;
    g_capCanais = 2;
    g_capPaused = 0;
    g_micAtivo = 0;
    g_micSize = 0;
    g_pbPedidos = n;
    for (int i = 0; i < n; i++) g_pbPids[i] = pids[i];
    if (!g_capBuffer) {
        g_capCap = 1024 * 128;
        g_capBuffer = (char*)malloc(g_capCap);
    }
    if (!g_capBuffer) return -2;
    if (!g_pbPronto) g_pbPronto = CreateEventW(NULL, TRUE, FALSE, NULL);
    ResetEvent(g_pbPronto);
    g_pbRun = 1;
    g_pbThread = CreateThread(NULL, 0, lz_thread_processos, NULL, 0, NULL);
    if (!g_pbThread) return -3;
    WaitForSingleObject(g_pbPronto, 8000);
    if (g_pbResultado < 0) {
        g_pbRun = 0;
        WaitForSingleObject(g_pbThread, 3000);
        CloseHandle(g_pbThread);
        g_pbThread = NULL;
        return g_pbResultado;
    }
    g_isCapturing = true;
    if (!comMic) return 0;

    ma_device_config mic = ma_device_config_init(ma_device_type_capture);
    mic.capture.format   = ma_format_s16;
    mic.capture.channels = 1;
    mic.sampleRate       = 48000;
    mic.dataCallback     = ma_mic_mix_callback;
    static ma_device_id idEntrada;
    ma_context* pCtx = NULL;
    if (g_capCtxValido) { ma_context_uninit(&g_capCtx); g_capCtxValido = 0; }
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

int pcm_time_stretch(const short* in, unsigned long long frames, unsigned int ch, float rate,
                     void** outPcm, unsigned long long* outFrames) {
    if (!in || !outPcm || !outFrames || ch < 1 || rate < 0.25f || rate > 4.0f) return -1;
    *outPcm = NULL; *outFrames = 0;
    const int WIN = 1536, HS = 768, DELTA = 384, STRIDE = 4;
    if (frames < (unsigned long long)(WIN * 4)) return -2;
    long n = (long)frames;
    float* mono = (float*)malloc((size_t)n * sizeof(float));
    float* hann = (float*)malloc((size_t)WIN * sizeof(float));
    size_t outCap = (size_t)((double)n / rate) + (size_t)WIN * 3;
    float* acc = (float*)calloc(outCap * ch, sizeof(float));
    if (!mono || !hann || !acc) { free(mono); free(hann); free(acc); return -3; }
    for (long i = 0; i < n; i++) {
        float s = 0;
        for (unsigned c = 0; c < ch; c++) s += (float)in[(size_t)i * ch + c];
        mono[i] = s / (float)ch;
    }
    for (int i = 0; i < WIN; i++) hann[i] = 0.5f * (1.0f - cosf(6.28318530718f * (float)i / (float)WIN));

    double Ha = (double)HS * (double)rate;
    long prevPos = 0;
    size_t nf = 0;
    for (size_t k = 0; ; k++) {
        long tgt = (long)((double)k * Ha + 0.5);
        long pos = 0;
        if (k > 0) {
            long lo = tgt - DELTA, hi = tgt + DELTA;
            long maxPos = n - WIN;
            if (lo < 0) lo = 0;
            if (hi > maxPos) hi = maxPos;
            if (lo > hi) break;
            long nat = prevPos + HS;
            if (nat + HS > n) break;
            double best = 1e30;
            pos = lo;
            for (long c = lo; c <= hi; c += 2) {
                double d = 0;
                for (int i = 0; i < HS; i += STRIDE) d += fabs((double)mono[nat + i] - (double)mono[c + i]);
                if (d < best) { best = d; pos = c; }
            }
        }
        size_t o = k * (size_t)HS;
        if (o + (size_t)WIN > outCap) break;
        for (int i = 0; i < WIN; i++) {
            float w = (k == 0 && i < HS) ? 1.0f : hann[i];
            for (unsigned c = 0; c < ch; c++)
                acc[(o + (size_t)i) * ch + c] += w * (float)in[(size_t)(pos + i) * ch + c];
        }
        prevPos = pos;
        nf++;
        if (tgt >= n - WIN) break;
    }
    size_t outLen = (nf > 0) ? (nf - 1) * (size_t)HS + (size_t)WIN : 0;
    if (outLen == 0) { free(mono); free(hann); free(acc); return -4; }
    short* out = (short*)malloc(outLen * ch * sizeof(short));
    if (!out) { free(mono); free(hann); free(acc); return -3; }
    for (size_t i = 0; i < outLen * ch; i++) {
        float v = acc[i];
        if (v > 32767.0f) v = 32767.0f;
        if (v < -32768.0f) v = -32768.0f;
        out[i] = (short)v;
    }
    free(mono); free(hann); free(acc);
    *outPcm = out;
    *outFrames = (unsigned long long)outLen;
    return 0;
}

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

int mf_decode_file_to_pcm(const wchar_t* pathW, void** outPcmData, ma_uint64* outFrames, ma_uint32* outChannels, ma_uint32* outSampleRate) {
    if (!pathW || !outPcmData || !outFrames) return -1;
    *outPcmData = NULL;
    *outFrames = 0;
    *outChannels = 2;
    *outSampleRate = 44100;

    CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
    HRESULT hr = MFStartup(MF_VERSION, MFSTARTUP_NOSOCKET);
    if (FAILED(hr)) return -2;

    IMFSourceReader* pReader = NULL;
    hr = MFCreateSourceReaderFromURL(pathW, NULL, &pReader);
    if (FAILED(hr) || !pReader) {
        MFShutdown();
        return -3;
    }

    pReader->lpVtbl->SetStreamSelection(pReader, (DWORD)MF_SOURCE_READER_ALL_STREAMS, FALSE);
    pReader->lpVtbl->SetStreamSelection(pReader, (DWORD)MF_SOURCE_READER_FIRST_AUDIO_STREAM, TRUE);

    IMFMediaType* pPartialType = NULL;
    MFCreateMediaType(&pPartialType);
    pPartialType->lpVtbl->SetGUID(pPartialType, &MF_MT_MAJOR_TYPE, &MFMediaType_Audio);
    pPartialType->lpVtbl->SetGUID(pPartialType, &MF_MT_SUBTYPE, &MFAudioFormat_PCM);
    pPartialType->lpVtbl->SetUINT32(pPartialType, &MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
    pPartialType->lpVtbl->SetUINT32(pPartialType, &MF_MT_AUDIO_NUM_CHANNELS, 2);
    pPartialType->lpVtbl->SetUINT32(pPartialType, &MF_MT_AUDIO_SAMPLES_PER_SECOND, 44100);

    hr = pReader->lpVtbl->SetCurrentMediaType(pReader, (DWORD)MF_SOURCE_READER_FIRST_AUDIO_STREAM, NULL, pPartialType);
    pPartialType->lpVtbl->Release(pPartialType);
    if (FAILED(hr)) {
        pReader->lpVtbl->Release(pReader);
        MFShutdown();
        return -4;
    }

    size_t cap = 1024 * 1024;
    size_t used = 0;
    unsigned char* buf = (unsigned char*)malloc(cap);
    if (!buf) {
        pReader->lpVtbl->Release(pReader);
        MFShutdown();
        return -5;
    }

    while (1) {
        DWORD streamIndex = 0, flags = 0;
        LONGLONG llTimeStamp = 0;
        IMFSample* pSample = NULL;
        hr = pReader->lpVtbl->ReadSample(pReader, (DWORD)MF_SOURCE_READER_FIRST_AUDIO_STREAM, 0, &streamIndex, &flags, &llTimeStamp, &pSample);
        if (FAILED(hr)) break;
        if (flags & MF_SOURCE_READERF_ENDOFSTREAM) {
            if (pSample) pSample->lpVtbl->Release(pSample);
            break;
        }
        if (pSample) {
            IMFMediaBuffer* pBuffer = NULL;
            if (SUCCEEDED(pSample->lpVtbl->ConvertToContiguousBuffer(pSample, &pBuffer))) {
                BYTE* pAudioData = NULL;
                DWORD cbCurrentLength = 0;
                if (SUCCEEDED(pBuffer->lpVtbl->Lock(pBuffer, &pAudioData, NULL, &cbCurrentLength))) {
                    if (used + cbCurrentLength > cap) {
                        while (used + cbCurrentLength > cap) cap *= 2;
                        unsigned char* nb = (unsigned char*)realloc(buf, cap);
                        if (!nb) {
                            pBuffer->lpVtbl->Unlock(pBuffer);
                            pBuffer->lpVtbl->Release(pBuffer);
                            pSample->lpVtbl->Release(pSample);
                            free(buf);
                            pReader->lpVtbl->Release(pReader);
                            MFShutdown();
                            return -6;
                        }
                        buf = nb;
                    }
                    memcpy(buf + used, pAudioData, cbCurrentLength);
                    used += cbCurrentLength;
                    pBuffer->lpVtbl->Unlock(pBuffer);
                }
                pBuffer->lpVtbl->Release(pBuffer);
            }
            pSample->lpVtbl->Release(pSample);
        }
    }

    pReader->lpVtbl->Release(pReader);
    MFShutdown();

    if (used < 16) {
        free(buf);
        return -7;
    }

    *outPcmData = buf;
    *outFrames = (ma_uint64)(used / 4);
    return 0;
}

void mf_free_pcm(void* p) {
    if (p) free(p);
}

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
    OpusEncoder* encoder = opus_encoder_create(sample_rate, channels, OPUS_APPLICATION_VOIP, &err);
    if (err != OPUS_OK || !encoder) return -1;

    opus_encoder_ctl(encoder, OPUS_SET_BITRATE(64000));
    opus_encoder_ctl(encoder, OPUS_SET_VBR(1));
    opus_encoder_ctl(encoder, OPUS_SET_SIGNAL(channels == 2 ? OPUS_SIGNAL_MUSIC : OPUS_SIGNAL_VOICE));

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
    size_t nframes = (per_ch + (size_t)frame_size - 1) / (size_t)frame_size;
    long long realGranule = (long long)preskip + (long long)((double)per_ch * 48000.0 / (double)sample_rate);

    short* tmp = (short*)calloc((size_t)frame_size * (size_t)channels, sizeof(short));
    unsigned char out_packet[4000];
    int rc = 0;
    if (!tmp) rc = -3;

    for (size_t i = 0; i < nframes && rc == 0; i++) {
        size_t off = i * (size_t)frame_size;
        const short* src = pcm_data + off * (size_t)channels;
        if (off + (size_t)frame_size > per_ch) {
            size_t resta = per_ch - off;
            memset(tmp, 0, (size_t)frame_size * (size_t)channels * sizeof(short));
            memcpy(tmp, src, resta * (size_t)channels * sizeof(short));
            src = tmp;
        }
        int nb = opus_encode(encoder, src, frame_size, out_packet, (opus_int32)sizeof(out_packet));
        if (nb < 0) { rc = -4; break; }
        int ultimo = (i + 1 == nframes);
        long long gran = ultimo ? realGranule : (long long)preskip + (long long)(i + 1) * 960;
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
""".}

proc start_miniaudio_capture(): cint {.importc, nodecl.}
proc start_miniaudio_loopback(comMic: cint): cint {.importc, nodecl.}
proc start_captura_processos(pids: ptr uint32, n: cint, comMic: cint): cint {.importc, nodecl.}
proc stop_miniaudio_capture(outData: ptr pointer): csize_t {.importc, nodecl.}
proc lz_cap_canais(): cint {.importc, nodecl.}
proc pause_miniaudio_capture(p: cint) {.importc, nodecl.}
proc lz_audio_listar_dispositivos(tipoCaptura: cint, outNomes: pointer, maxN: cint): cint {.importc, nodecl.}
proc lz_audio_definir_entrada_preferida(nome: cstring) {.importc, nodecl.}
proc lz_audio_nivel_captura_atual(): cfloat {.importc, nodecl.}
proc lz_monitor_microfone_iniciar(): cint {.importc, nodecl.}
proc lz_monitor_microfone_parar() {.importc, nodecl.}
proc gravar_pcm_para_ogg_opus(filename: cstring, pcmData: ptr int16, totalSamples: csize_t, sampleRate: cint, channels: cint): cint {.importc, nodecl.}

type
  ma_result* = cint
  ma_format* = cint
  ma_uint32* = uint32
  ma_uint64* = uint64
  ma_bool32* = uint32

  ma_engine* {.importc: "ma_engine", header: "miniaudio.h", incompleteStruct.} = object
  ma_sound* {.importc: "ma_sound", header: "miniaudio.h", incompleteStruct.} = object
  ma_audio_buffer* {.importc: "ma_audio_buffer", header: "miniaudio.h", incompleteStruct.} = object
  ma_audio_buffer_config* {.importc: "ma_audio_buffer_config", header: "miniaudio.h", bycopy.} = object

const
  MA_SUCCESS* = 0.ma_result
  MA_FORMAT_S16* = 2.ma_format
  MA_SOUND_FLAG_NO_SPATIALIZATION* = 0x00004000'u32

proc ma_engine_init(pConfig: pointer, pEngine: ptr ma_engine): ma_result {.importc, header: "miniaudio.h".}
proc ma_engine_uninit(pEngine: ptr ma_engine) {.importc, header: "miniaudio.h".}
proc lz_audio_definir_saida(engine: ptr ma_engine, nome: cstring): cint {.importc, nodecl.}
proc ma_sound_init_from_file(pEngine: ptr ma_engine, pFilePath: cstring, flags: ma_uint32,
                             pGroup: pointer, pFence: pointer, pSound: ptr ma_sound): ma_result {.importc, header: "miniaudio.h".}
proc ma_sound_init_from_data_source(pEngine: ptr ma_engine, pDataSource: pointer, flags: ma_uint32,
                                    pGroup: pointer, pSound: ptr ma_sound): ma_result {.importc, header: "miniaudio.h".}
proc ma_sound_uninit(pSound: ptr ma_sound) {.importc, header: "miniaudio.h".}
proc ma_sound_start(pSound: ptr ma_sound): ma_result {.importc, header: "miniaudio.h".}
proc ma_sound_set_volume(pSound: ptr ma_sound, volume: cfloat) {.importc, header: "miniaudio.h".}
proc ma_sound_stop(pSound: ptr ma_sound): ma_result {.importc, header: "miniaudio.h".}
proc ma_sound_at_end(pSound: ptr ma_sound): ma_bool32 {.importc, header: "miniaudio.h".}
proc ma_sound_set_pitch(pSound: ptr ma_sound, pitch: cfloat) {.importc, header: "miniaudio.h".}
proc ma_sound_seek_to_pcm_frame(pSound: ptr ma_sound, frameIndex: ma_uint64): ma_result {.importc, header: "miniaudio.h".}
proc ma_sound_get_cursor_in_pcm_frames(pSound: ptr ma_sound, pCursor: ptr ma_uint64): ma_result {.importc, header: "miniaudio.h".}
proc ma_sound_get_length_in_pcm_frames(pSound: ptr ma_sound, pLength: ptr ma_uint64): ma_result {.importc, header: "miniaudio.h".}
proc ma_sound_get_data_format(pSound: ptr ma_sound, pFormat: pointer, pChannels: pointer,
                              pSampleRate: ptr ma_uint32, pChannelMap: pointer, channelMapCap: csize_t): ma_result {.importc, header: "miniaudio.h".}

proc ma_audio_buffer_config_init(format: ma_format, channels: ma_uint32, sizeInFrames: ma_uint64,
                                  pData: pointer, pAllocationCallbacks: pointer): ma_audio_buffer_config {.importc, header: "miniaudio.h".}
proc ma_audio_buffer_init(pConfig: ptr ma_audio_buffer_config, pAudioBuffer: ptr ma_audio_buffer): ma_result {.importc, header: "miniaudio.h".}
proc ma_audio_buffer_uninit(pAudioBuffer: ptr ma_audio_buffer) {.importc, header: "miniaudio.h".}

proc ma_abuf_init_rate(format: ma_format, channels, rate: ma_uint32, frames: ma_uint64,
                       data: pointer, buf: ptr ma_audio_buffer): ma_result
  {.importc: "ma_abuf_init_rate", nodecl.}

proc c_alloc_engine(): ptr ma_engine {.importc: "ma_alloc_engine_helper", nodecl.}
proc c_free_engine(p: ptr ma_engine) {.importc: "ma_free_engine_helper", nodecl.}
proc c_alloc_sound(): ptr ma_sound {.importc: "ma_alloc_sound_helper", nodecl.}
proc c_free_sound(p: ptr ma_sound) {.importc: "ma_free_sound_helper", nodecl.}
proc c_alloc_abuf(): ptr ma_audio_buffer {.importc: "ma_alloc_abuf_helper", nodecl.}
proc c_free_abuf(p: ptr ma_audio_buffer) {.importc: "ma_free_abuf_helper", nodecl.}

proc mf_decode_file_to_pcm(pathW: ptr WCHAR, outPcmData: ptr pointer, outFrames: ptr ma_uint64,
                           outChannels: ptr ma_uint32, outSampleRate: ptr ma_uint32): cint {.importc, nodecl.}
proc mf_free_pcm(p: pointer) {.importc, nodecl.}
proc pcm_time_stretch(inp: pointer, frames: uint64, ch: uint32, rate: cfloat,
                      outPcm: ptr pointer, outFrames: ptr uint64): cint {.importc, nodecl.}

var
  gravando* = false
  tocando* = false
  pausado* = false
  velocidadeAtual*: float32 = 1.0

  enginePtr: ptr ma_engine = nil
  engineOk = false
  soundPtr: ptr ma_sound = nil
  soundAtivo = false

  abufPtr: ptr ma_audio_buffer = nil
  abufAtivo = false
  pcmMemPtr: pointer = nil
  origPtr: pointer = nil
  origFrames: uint64 = 0
  origCanais, origTaxa: uint32 = 0
  fatorBuf: float = 1.0

  filaAudios*: seq[string]
  indiceFilaAtual*: int = -1
  msgIdTocandoAtual*: string = ""
  volumeReproducao*: int = 100  ## 0..100, aplicado a cada novo som (voz, status) ao ser criado

var
  gravacaoPausada* = false   ## gravação em pausa (Espaço): o microfone fica aberto mas nada é gravado

proc esticarVoz(velocidade: float, saida: var pointer, saidaFrames: var uint64): bool
proc tocarEfeitoSistema*(caminho: string, volume: int): bool
proc tocarEfeitoLoop*(caminho: string, volume: int): bool
proc pararEfeitoLoop*()
proc tocarEfeitoPrevia*(caminho: string, volume, limiteSeg: int): bool
proc pararEfeitoPrevia*()
proc pcmEfeitosPreCarregar()
proc motorAudioEmUso(): bool
  ## true se o ma_engine está com algum som ativo agora — mensagem de voz/status (`tocando`) OU
  ## efeito de sistema (notificação, toque de ligação — `efeitosAtivos`). Reinicializar o engine
  ## (troca de dispositivo de saída) com qualquer um dos dois ativo invalidaria o ma_sound em uso.
proc liberarEfeitosSistema()
proc montarSomPcm(pcm: pointer, frames: uint64, canais, taxa: uint32, erroOut: var string): bool

proc pastaCacheMidia*(): string =
  ## Áudios ficam em <dados>\media\voice (a mesma pasta da sincronização inicial).
  pastaCategoria(cmVoz)

proc nomeSeguroId(msgId: string): string =
  result = ""
  for c in msgId:
    if c in {'a'..'z', 'A'..'Z', '0'..'9', '_', '-'}:
      result.add(c)
    else:
      result.add('_')
  if result.len > 120:
    result = result[^120 .. ^1]

proc caminhoCacheParaId*(msgId: string): string =
  let dir = pastaCacheMidia()
  let prefixo = nomeSeguroId(msgId)
  for ext in [".ogg", ".opus", ".mp3", ".m4a", ".wav", ".mp4", ".aac"]:
    let cand = dir / (prefixo & ext)
    if fileExists(cand) and getFileSize(cand) > 64:
      return cand
  ""

proc garantirEngineAudio(): bool =
  if engineOk and enginePtr != nil:
    return true
  enginePtr = c_alloc_engine()
  if enginePtr == nil:
    return false
  if ma_engine_init(nil, enginePtr) == MA_SUCCESS:
    engineOk = true
    return true
  c_free_engine(enginePtr)
  enginePtr = nil
  false

proc preaquecerMotorAudio*() =
  discard garantirEngineAudio()
  tocadorSistema = tocarEfeitoSistema      # sons nativos (k70, k69, k67, new-message-1, k4q) tocam por aqui
  tocadorLoop = tocarEfeitoLoop            # tom de chamada e toque da ligação recebida
  pararTocadorLoop = pararEfeitoLoop
  tocadorPrevia = tocarEfeitoPrevia        # prévia dos sons nas Configurações
  pararTocadorPrevia = pararEfeitoPrevia
  pcmEfeitosPreCarregar()

# ---- Dispositivos de áudio (aba "Dispositivos de Som" das Configurações) ------------------------

const MAX_DISPOSITIVOS = 32

proc listarDispositivos(tipoCaptura: cint): seq[string] =
  var buf = newSeq[byte](MAX_DISPOSITIVOS * 256)
  let n = lz_audio_listar_dispositivos(tipoCaptura, buf[0].addr, MAX_DISPOSITIVOS.cint)
  for i in 0 ..< n.int:
    result.add $cast[cstring](buf[i * 256].addr)

proc listarDispositivosSaida*(): seq[string] = listarDispositivos(0)
proc listarDispositivosEntrada*(): seq[string] = listarDispositivos(1)

proc definirDispositivoSaida*(nome: string): bool =
  ## Troca o dispositivo de saída do motor de reprodução. "" = padrão do sistema. Recusa trocar
  ## enquanto algo está tocando (ver nota em lz_audio_definir_saida, no bloco C): reinicializar o
  ## engine com algo tocando invalidaria o ma_sound em uso.
  ## Retorna true só quando o dispositivo PEDIDO (ou o padrão, se nome == "") ficou realmente em
  ## uso — se `nome` não existir mais, a função C já recupera o padrão sozinha, mas aqui isso conta
  ## como false, para quem chama não persistir um nome que não está de fato ativo.
  if not engineOk or enginePtr == nil or motorAudioEmUso(): return false
  pararEfeitoPrevia()   # só uma prévia das Configurações: não impede a troca, mas não pode sobrar no motor antigo
  let r = lz_audio_definir_saida(enginePtr, nome.cstring)
  engineOk = r != 0
  r == 1

proc definirDispositivoEntrada*(nome: string) =
  ## Dispositivo a usar na PRÓXIMA captura (gravação de voz, ou teste de microfone). "" = padrão.
  ## Não afeta uma captura já em andamento.
  lz_audio_definir_entrada_preferida(nome.cstring)

proc nivelCapturaAtual*(): float =
  ## Pico 0..1 do bloco de áudio mais recente, enquanto uma captura está ativa (ver `gravando`/
  ## start_miniaudio_capture). Para o medidor de volume do microfone na tela de Configurações.
  lz_audio_nivel_captura_atual().float

var testandoMicrofone = false

proc iniciarTesteMicrofone*(): bool =
  ## Abre o microfone só para o medidor de volume da aba "Dispositivos de Som" — sem gravar
  ## nenhuma mensagem de voz. Recusa se já há uma gravação real em andamento.
  if gravando or testandoMicrofone: return false
  # Com retorno: a voz sai na hora no fone/alto-falante escolhido.
  if lz_monitor_microfone_iniciar() != 0: return false
  testandoMicrofone = true
  true

proc pararTesteMicrofone*() =
  if not testandoMicrofone: return
  lz_monitor_microfone_parar()
  testandoMicrofone = false

var saidaJaAvisada = ""   ## evita repetir o aviso de voz a cada 5s enquanto a troca fica bloqueada

proc verificarDispositivosDesconectados*() =
  ## Chamado periodicamente (ver main.nim): se o dispositivo de saída/entrada escolhido pelo usuário
  ## não existe mais na lista atual, avisa por voz e volta ao padrão do sistema. Roda mesmo com a
  ## tela de Configurações fechada. Nada customizado (ambos "" = padrão): sai sem nem enumerar os
  ## dispositivos, para não gastar esse custo a cada 5s no caso comum.
  let saida = config.dispositivoSaidaId()
  let entrada = config.dispositivoEntradaId()
  if saida.len == 0 and entrada.len == 0: return

  if saida.len > 0 and saida notin listarDispositivosSaida():
    if saida != saidaJaAvisada:
      falar(t("Dispositivo ", "Device ", "Dispositivo ") & saida &
        t(" desconectado. O padrão do sistema está em uso agora.",
          " disconnected. The system default is in use now.",
          " desconectado. El predeterminado del sistema está en uso ahora."))
      saidaJaAvisada = saida   # avisa uma vez só; não repete a cada tick enquanto fica bloqueado
    if definirDispositivoSaida(""):
      config.definirDispositivoSaidaId("")
      saidaJaAvisada = ""
    # senão (algo tocando agora, ver definirDispositivoSaida): tenta de novo no próximo tick, em
    # silêncio — a preferência salva não é apagada até a troca para o padrão realmente acontecer.
  if entrada.len > 0 and entrada notin listarDispositivosEntrada():
    config.definirDispositivoEntradaId("")
    definirDispositivoEntrada("")
    falar(t("Dispositivo ", "Device ", "Dispositivo ") & entrada &
      t(" desconectado. O padrão do sistema está em uso agora.",
        " disconnected. The system default is in use now.",
        " desconectado. El predeterminado del sistema está en uso ahora."))

proc pararSomAtual*() =
  if soundAtivo and soundPtr != nil:
    discard ma_sound_stop(soundPtr)
    ma_sound_uninit(soundPtr)
    c_free_sound(soundPtr)
    soundPtr = nil
    soundAtivo = false
  if abufAtivo and abufPtr != nil:
    ma_audio_buffer_uninit(abufPtr)
    c_free_abuf(abufPtr)
    abufPtr = nil
    abufAtivo = false
  if pcmMemPtr != nil:
    mf_free_pcm(pcmMemPtr)
  if origPtr != nil and origPtr != pcmMemPtr:
    mf_free_pcm(origPtr)
  pcmMemPtr = nil
  origPtr = nil
  fatorBuf = 1.0
  tocando = false
  pausado = false
  msgIdTocandoAtual = ""

proc pararReproducao*() =
  pararSomAtual()
  filaAudios.setLen(0)
  indiceFilaAtual = -1

proc encerrarMotorAudio*() =
  try:
    if gravando:
      var pcmSobra: pointer = nil
      discard stop_miniaudio_capture(addr pcmSobra)
      if pcmSobra != nil:
        {.emit: "free(`pcmSobra`);".}
      gravando = false
    pararTesteMicrofone()   # não deixa o microfone aberto se a janela de Configurações não fechou
    pararReproducao()
    liberarEfeitosSistema()
    if engineOk and enginePtr != nil:
      ma_engine_uninit(enginePtr)
      c_free_engine(enginePtr)
      enginePtr = nil
      engineOk = false
  except Exception:
    registrarExcecao("Erro ao encerrar o motor de áudio")

proc definirVolumeReproducao*(vol: int): int =
  ## Define o volume (0..100) do som em reprodução agora e dos próximos a serem criados.
  volumeReproducao = max(0, min(100, vol))
  if soundAtivo and soundPtr != nil:
    ma_sound_set_volume(soundPtr, (volumeReproducao.float / 100.0).cfloat)
  volumeReproducao

proc pausarReproducao*(): bool =
  if tocando and not pausado and soundAtivo and soundPtr != nil:
    discard ma_sound_stop(soundPtr)
    pausado = true
    return true
  false

proc retomarReproducao*(): bool =
  if tocando and pausado and soundAtivo and soundPtr != nil:
    if ma_sound_start(soundPtr) == MA_SUCCESS:
      pausado = false
      return true
  false

proc taxaSomAtual(): uint32 =
  var rate: ma_uint32 = 0
  if soundAtivo and soundPtr != nil:
    discard ma_sound_get_data_format(soundPtr, nil, nil, rate.addr, nil, 0)
  rate

proc posicaoAudio*(pos, dur: var float): bool =
  let rate = taxaSomAtual()
  if rate == 0: return false
  var cur, total: ma_uint64 = 0
  if ma_sound_get_cursor_in_pcm_frames(soundPtr, cur.addr) != MA_SUCCESS: return false
  discard ma_sound_get_length_in_pcm_frames(soundPtr, total.addr)
  pos = cur.float / rate.float * fatorBuf
  dur = total.float / rate.float * fatorBuf
  true

proc reconstruirSomVoz() =
  if origPtr == nil or not soundAtivo or soundPtr == nil: return
  var posOrig, dur: float
  discard posicaoAudio(posOrig, dur)
  let estavaPausado = pausado
  discard ma_sound_stop(soundPtr)
  ma_sound_uninit(soundPtr)
  c_free_sound(soundPtr)
  soundPtr = nil
  soundAtivo = false
  if abufPtr != nil:
    ma_audio_buffer_uninit(abufPtr)
    c_free_abuf(abufPtr)
    abufPtr = nil
    abufAtivo = false
  if pcmMemPtr != nil and pcmMemPtr != origPtr:
    mf_free_pcm(pcmMemPtr)
  pcmMemPtr = nil

  var uso = origPtr
  var usoFrames = origFrames
  fatorBuf = 1.0
  var esticado: pointer = nil
  var esticadoFrames: uint64 = 0
  if esticarVoz(velocidadeAtual.float, esticado, esticadoFrames):
    uso = esticado
    usoFrames = esticadoFrames
    fatorBuf = velocidadeAtual.float
  pcmMemPtr = uso
  var erro = ""
  if not montarSomPcm(uso, usoFrames, origCanais, origTaxa, erro):
    pararSomAtual()
    return
  discard ma_sound_seek_to_pcm_frame(soundPtr, (posOrig / fatorBuf * origTaxa.float).uint64)
  if not estavaPausado:
    discard ma_sound_start(soundPtr)

proc anuncioVelocidade*(nova: float, passo: int, mudou: bool): string =
  ## O que se fala depois de V / Shift+V; nas pontas, avisa que não há mais para onde ir.
  t("Velocidade ", "Speed ", "Velocidad ") & textoVelocidade(nova) &
    (if mudou: ""
     elif passo > 0: t(", já é a máxima", ", already the fastest", ", ya es la máxima")
     else: t(", já é a mínima", ", already the slowest", ", ya es la mínima"))

proc mudarVelocidade*(passo: int): string =
  ## V sobe e Shift+V desce um passo. Quem chama decide se fica salva (a prévia da gravação não salva).
  let nova = proximaVelocidade(velocidadeAtual.float, passo)
  let mudou = abs(nova - velocidadeAtual.float) >= 0.01
  if mudou:
    velocidadeAtual = nova.float32
    if soundAtivo and origPtr != nil:
      reconstruirSomVoz()
  anuncioVelocidade(nova, passo, mudou)

proc formatarTempo(seg: float): string =
  let t = max(0, int(seg + 0.5))
  $(t div 60) & ":" & align($(t mod 60), 2, '0')

proc textoPosicaoAudio*(): string =
  var p, d: float
  if not posicaoAudio(p, d): return ""
  if d > 0: formatarTempo(p) & " de " & formatarTempo(d) else: formatarTempo(p)

proc buscarRelativo*(deltaSeg: float): int =
  if not tocando: return -1
  var p, d: float
  if not posicaoAudio(p, d): return -1
  var novo = p + deltaSeg
  if novo < 0: novo = 0
  if d > 0 and novo >= d: return 1
  discard ma_sound_seek_to_pcm_frame(soundPtr, (novo / fatorBuf * taxaSomAtual().float).uint64)
  0

proc verificarFimDeFaixa*(): bool =
  if not tocando or pausado:
    return false
  if soundAtivo and soundPtr != nil:
    if ma_sound_at_end(soundPtr) != 0:
      pararSomAtual()
      return true
  false

proc arquivoEhOggOpus(caminho: string): bool =
  try:
    var f = open(caminho, fmRead)
    defer: f.close()
    var cab = newString(128)
    let n = f.readBuffer(addr cab[0], 128)
    cab.setLen(max(n, 0))
    return ehOggOpus(cab)
  except Exception:
    return false

proc arquivoEhOgg(caminho: string): bool =
  ## Contêiner Ogg pelo CONTEÚDO (não pela extensão): começa com "OggS".
  try:
    var f = open(caminho, fmRead)
    defer: f.close()
    var cab = newString(4)
    let n = f.readBuffer(addr cab[0], 4)
    return n == 4 and cab == "OggS"
  except Exception:
    return false

proc decodificarOggVorbis(bytes: string, pcm: var pointer, frames: var uint64,
                          canais, taxa: var uint32): bool {.gcsafe.} =
  ## OGG Vorbis (stb_vorbis) -> PCM s16 intercalado. O buffer vem de malloc e é liberado com mf_free_pcm (free).
  if bytes.len < 32 or bytes[0 .. 3] != "OggS": return false
  var ch, tx: cint
  var saida: ptr int16 = nil
  let n = stb_vorbis_decode_memory(cast[ptr uint8](bytes[0].unsafeAddr), bytes.len.cint,
                                   ch.addr, tx.addr, saida.addr)
  if n > 0 and saida != nil and ch >= 1 and ch <= 2 and tx > 0:
    pcm = saida
    frames = n.uint64
    canais = ch.uint32
    taxa = tx.uint32
    return true
  if saida != nil: mf_free_pcm(saida)
  false

proc decodificarAudioPara16kMono*(caminho: string, saida: var seq[float32], erro: var string): bool {.gcsafe.} =
  ## Decodifica arquivo de áudio (OGG/Opus nativo em memória, ou Vorbis/Media Foundation) para 16 kHz mono float32.
  saida.setLen(0)
  erro = ""
  if caminho.len == 0 or not fileExists(caminho):
    erro = t("Arquivo de áudio não encontrado.", "Audio file not found.", "Archivo de audio no encontrado.")
    return false

  var cab = ""
  try:
    let f = open(caminho, fmRead)
    defer: f.close()
    cab = newString(64)
    cab.setLen(max(f.readChars(cab), 0))
  except CatchableError as e:
    erro = t("Não foi possível ler o áudio: ", "Could not read the audio: ", "No se pudo leer el audio: ") & e.msg
    return false

  if cab.len < 32:
    erro = t("Arquivo de áudio inválido ou vazio.", "Invalid or empty audio file.", "Archivo de audio no válido o vacío.")
    return false

  if ehOggOpus(cab) or (cab.len >= 4 and cab[0 .. 3] == "OggS"):
    var bytes = ""
    try:
      bytes = readFile(caminho)
    except CatchableError as e:
      erro = t("Não foi possível ler o áudio: ", "Could not read the audio: ", "No se pudo leer el audio: ") & e.msg
      return false
    if ehOggOpus(bytes):
      let r = decodificarOpus16kMono(bytes, saida)
      if r == 0 and saida.len > 0:
        return true
      erro = mensagemErroOpus(r)
      return false
    var pcm: pointer = nil
    var frames: uint64 = 0
    var ch, rate: uint32 = 0
    if decodificarOggVorbis(bytes, pcm, frames, ch, rate):
      try:
        saida = pcmInt16ParaMono16k(pcm, frames, ch, rate)
      finally:
        mf_free_pcm(pcm)
      if saida.len > 0: return true

  var wCaminho = newWideCString(caminho)
  var pcm: pointer = nil
  var frames: ma_uint64 = 0
  var ch, rate: ma_uint32 = 0
  let rc = mf_decode_file_to_pcm(cast[ptr WCHAR](wCaminho[0].addr), pcm.addr, frames.addr, ch.addr, rate.addr)
  if rc == 0 and pcm != nil and frames > 0:
    try:
      saida = pcmInt16ParaMono16k(pcm, frames.uint64, ch.uint32, rate.uint32)
    finally:
      mf_free_pcm(pcm)
    if saida.len > 0: return true

  erro = t("Formato de áudio não suportado para transcrição.", "Audio format not supported for transcription.", "Formato de audio no compatible con la transcripción.")
  false

proc montarSomPcm(pcm: pointer, frames: uint64, canais, taxa: uint32, erroOut: var string): bool =
  let bPtr = c_alloc_abuf()
  if bPtr == nil:
    erroOut = t("Memória insuficiente para o áudio.", "Not enough memory for the audio.", "Memoria insuficiente para el audio.")
    return false
  if ma_abuf_init_rate(MA_FORMAT_S16, canais, taxa, frames, pcm, bPtr) != MA_SUCCESS:
    c_free_abuf(bPtr)
    erroOut = t("Falha ao criar buffer de áudio.", "Couldn't create the audio buffer.", "No se pudo crear el búfer de audio.")
    return false
  let sPtr = c_alloc_sound()
  if sPtr == nil:
    ma_audio_buffer_uninit(bPtr)
    c_free_abuf(bPtr)
    erroOut = t("Memória insuficiente para o player.", "Not enough memory for the player.", "Memoria insuficiente para el reproductor.")
    return false
  if ma_sound_init_from_data_source(enginePtr, bPtr, MA_SOUND_FLAG_NO_SPATIALIZATION, nil, sPtr) != MA_SUCCESS:
    c_free_sound(sPtr)
    ma_audio_buffer_uninit(bPtr)
    c_free_abuf(bPtr)
    erroOut = t("Falha ao conectar áudio ao motor de som.", "Couldn't connect audio to the sound engine.", "No se pudo conectar el audio al motor de sonido.")
    return false
  ma_sound_set_pitch(sPtr, 1.0.cfloat)
  ma_sound_set_volume(sPtr, (max(0, min(100, volumeReproducao)).float / 100.0).cfloat)
  abufPtr = bPtr
  abufAtivo = true
  soundPtr = sPtr
  soundAtivo = true
  true

proc esticarVoz(velocidade: float, saida: var pointer, saidaFrames: var uint64): bool =
  if origPtr == nil or velocidade <= 1.01: return false
  var p: pointer = nil
  var f: uint64 = 0
  if pcm_time_stretch(origPtr, origFrames, origCanais, velocidade.cfloat, p.addr, f.addr) == 0 and p != nil:
    saida = p
    saidaFrames = f
    return true
  false

proc tocarPcmEmMemoria(pcmPtr: pointer, frames: uint64, canais, taxa: uint32,
                       msgId: string, voz: bool, erroOut: var string): bool =
  var uso = pcmPtr
  var usoFrames = frames
  fatorBuf = 1.0
  origPtr = nil
  if voz:
    origPtr = pcmPtr
    origFrames = frames
    origCanais = canais
    origTaxa = taxa
    var esticado: pointer = nil
    var esticadoFrames: uint64 = 0
    if esticarVoz(velocidadeAtual.float, esticado, esticadoFrames):
      uso = esticado
      usoFrames = esticadoFrames
      fatorBuf = velocidadeAtual.float
  pcmMemPtr = uso
  if not montarSomPcm(uso, usoFrames, canais, taxa, erroOut):
    pararSomAtual()
    return false
  if ma_sound_start(soundPtr) != MA_SUCCESS:
    erroOut = t("Falha ao iniciar reprodução.", "Couldn't start playback.", "No se pudo iniciar la reproducción.")
    pararSomAtual()
    return false
  tocando = true
  msgIdTocandoAtual = msgId
  true

proc tocarArquivoLocal*(caminho: string, msgId: string = "", erroOut: var string): bool =
  pararSomAtual()
  erroOut = ""
  if not fileExists(caminho):
    erroOut = t("Arquivo não encontrado.", "File not found.", "Archivo no encontrado.")
    return false

  if not garantirEngineAudio():
    erroOut = t("Dispositivo de áudio indisponível.", "Audio device unavailable.", "Dispositivo de audio no disponible.")
    return false

  if arquivoEhOggOpus(caminho):
    var bytes = ""
    try:
      bytes = readFile(caminho)
    except Exception:
      erroOut = t("Não foi possível ler o arquivo de áudio.", "Couldn't read the audio file.", "No se pudo leer el archivo de audio.")
      return false
    var pcm: PcmOpus
    let r = decodificarOggOpus(bytes, pcm)
    if r != 0:
      erroOut = mensagemErroOpus(r)
      return false
    return tocarPcmEmMemoria(pcm.dados, pcm.frames, pcm.canais, pcm.taxa, msgId, true, erroOut)

  # OGG que não é Opus = Vorbis (alguns apps/clientes mandam voz assim). O miniaudio daqui não traz
  # decodificador Vorbis e o Media Foundation também não, então decodifica com o stb_vorbis.
  # Vai como voz (true): velocidade 1.5x/2x, posição e avançar/voltar funcionam igual ao Opus.
  if arquivoEhOgg(caminho):
    var bytesV = ""
    try:
      bytesV = readFile(caminho)
    except Exception:
      erroOut = t("Não foi possível ler o arquivo de áudio.", "Couldn't read the audio file.", "No se pudo leer el archivo de audio.")
      return false
    var pcmV: pointer = nil
    var framesV: uint64 = 0
    var canaisV, taxaV: uint32 = 0
    if decodificarOggVorbis(bytesV, pcmV, framesV, canaisV, taxaV):
      return tocarPcmEmMemoria(pcmV, framesV, canaisV, taxaV, msgId, true, erroOut)
    escreverLog("Áudio: OGG não-Opus não decodificou como Vorbis: " & caminho)

  let sPtr = c_alloc_sound()
  if sPtr != nil:
    if ma_sound_init_from_file(enginePtr, caminho.cstring, MA_SOUND_FLAG_NO_SPATIALIZATION,
                               nil, nil, sPtr) == MA_SUCCESS:
      ma_sound_set_pitch(sPtr, 1.0.cfloat)
      ma_sound_set_volume(sPtr, (max(0, min(100, volumeReproducao)).float / 100.0).cfloat)
      if ma_sound_start(sPtr) == MA_SUCCESS:
        soundPtr = sPtr
        soundAtivo = true
        tocando = true
        msgIdTocandoAtual = msgId
        return true
      ma_sound_uninit(sPtr)
    c_free_sound(sPtr)

  var wPath = utf8ToWchar(caminho)
  var pcmPtr: pointer = nil
  var frames: ma_uint64 = 0
  var channels: ma_uint32 = 2
  var sampleRate: ma_uint32 = 44100

  let mfRes = mf_decode_file_to_pcm(cast[ptr WCHAR](wPath[0].addr), pcmPtr.addr,
                                    frames.addr, channels.addr, sampleRate.addr)
  if mfRes != 0 or pcmPtr == nil or frames == 0:
    if pcmPtr != nil: mf_free_pcm(pcmPtr)
    erroOut = t("Formato de áudio não suportado (código ", "Unsupported audio format (code ", "Formato de audio no compatible (código ") & $mfRes & ")."
    return false

  tocarPcmEmMemoria(pcmPtr, frames, channels, sampleRate, msgId, false, erroOut)

# ---- Efeitos sonoros do sistema: tocam por cima de tudo, sem mexer no estado da reprodução de voz ----

type
  PcmEfeito = object
    dados: pointer
    frames: uint64
    canais, taxa: uint32
  EfeitoAtivo = object
    som: ptr ma_sound
    buf: ptr ma_audio_buffer

var
  pcmEfeitos = initTable[string, PcmEfeito]()   ## arquivo -> PCM decodificado (fica na memória, é pequeno)
  efeitosAtivos: seq[EfeitoAtivo]

proc motorAudioEmUso(): bool =
  tocando or efeitosAtivos.len > 0

proc decodificarEfeito(caminho: string, pe: var PcmEfeito): bool =
  if not fileExists(caminho): return false
  if arquivoEhOggOpus(caminho):
    var bytes = ""
    try: bytes = readFile(caminho)
    except Exception: return false
    var pcm: PcmOpus
    if decodificarOggOpus(bytes, pcm) != 0: return false
    pe = PcmEfeito(dados: pcm.dados, frames: pcm.frames, canais: pcm.canais, taxa: pcm.taxa)
    return pe.dados != nil and pe.frames > 0
  if caminho.toLowerAscii().endsWith(".ogg"):      # OGG que não é Opus: Vorbis
    var bytes = ""
    try: bytes = readFile(caminho)
    except Exception: return false
    if bytes.len > 4 and bytes[0 .. 3] == "OggS":
      var ch, taxa: cint
      var saida: ptr int16 = nil
      let n = stb_vorbis_decode_memory(cast[ptr uint8](bytes[0].addr), bytes.len.cint,
                                       ch.addr, taxa.addr, saida.addr)
      if n > 0 and saida != nil and ch >= 1 and ch <= 2:
        pe = PcmEfeito(dados: saida, frames: n.uint64, canais: ch.uint32, taxa: taxa.uint32)
        return true
      if saida != nil: mf_free_pcm(saida)
      return false
  # Media Foundation escolhe o decodificador pela EXTENSÃO. Se o arquivo tem extensão que não combina
  # com o conteúdo (ex.: m4a chamado .ogg), usa uma cópia com a extensão certa.
  var caminhoMf = caminho
  var cab = ""
  try:
    var f = open(caminho, fmRead)
    defer: f.close()
    cab = newString(12)
    cab.setLen(max(f.readBuffer(addr cab[0], 12), 0))
  except Exception: discard
  var extReal = ""
  if cab.len >= 12 and cab[4 .. 7] == "ftyp": extReal = ".m4a"
  elif cab.len >= 12 and cab[0 .. 3] == "RIFF": extReal = ".wav"
  elif cab.len >= 3 and (cab[0 .. 2] == "ID3" or (cab[0] == '\xFF' and (cab[1].ord and 0xE0) == 0xE0)): extReal = ".mp3"
  if extReal.len > 0 and not caminho.toLowerAscii().endsWith(extReal):
    try:
      let copia = getTempDir() / ("lz_efeito_" & extractFilename(caminho).changeFileExt("") & extReal)
      copyFile(caminho, copia)
      caminhoMf = copia
    except Exception: discard
  var wPath = utf8ToWchar(caminhoMf)
  var pcmPtr: pointer = nil
  var frames: ma_uint64 = 0
  var canais: ma_uint32 = 2
  var taxa: ma_uint32 = 44100
  let r = mf_decode_file_to_pcm(cast[ptr WCHAR](wPath[0].addr), pcmPtr.addr, frames.addr, canais.addr, taxa.addr)
  if r != 0 or pcmPtr == nil or frames == 0:
    if pcmPtr != nil: mf_free_pcm(pcmPtr)
    return false
  pe = PcmEfeito(dados: pcmPtr, frames: frames, canais: canais, taxa: taxa)
  true

proc pcmEfeitoDe(caminho: string, pe: var PcmEfeito): bool =
  if pcmEfeitos.hasKey(caminho):
    pe = pcmEfeitos[caminho]
    return true
  if not decodificarEfeito(caminho, pe): return false
  pcmEfeitos[caminho] = pe
  true

proc pcmEfeitosPreCarregar() =
  ## Decodifica os sons nativos na abertura: o primeiro toque (ex.: o atalho de gravar) sai sem demora.
  try:
    for c in caminhosSonsNativos():
      var pe: PcmEfeito
      discard pcmEfeitoDe(c, pe)
  except Exception:
    registrarExcecao("Erro ao pré-carregar sons do sistema")

proc liberarEfeito(e: EfeitoAtivo) =
  ma_sound_uninit(e.som)
  c_free_sound(e.som)
  ma_audio_buffer_uninit(e.buf)
  c_free_abuf(e.buf)

proc liberarEfeitosSistema() =
  pararEfeitoLoop()
  pararEfeitoPrevia()
  for e in efeitosAtivos: liberarEfeito(e)
  efeitosAtivos.setLen(0)

proc ma_sound_set_looping(pSound: ptr ma_sound, isLooping: ma_bool32) {.importc, header: "miniaudio.h".}

proc iniciarEfeito(caminho: string, volume: int, repetir: bool, ef: var EfeitoAtivo, limiteSeg = 0): bool =
  ## Cria e inicia o som a partir do PCM já decodificado (pré-carregado: começa sem atraso).
  ## O motor usa o dispositivo padrão do Windows em modo compartilhado: não toma o áudio de outros programas.
  ## `limiteSeg` > 0: entrega só esse começo do arquivo, e o som acaba ali sozinho.
  if not garantirEngineAudio(): return false
  var pe: PcmEfeito
  if not pcmEfeitoDe(caminho, pe): return false
  if limiteSeg > 0: pe.frames = min(pe.frames, pe.taxa.uint64 * limiteSeg.uint64)
  let bPtr = c_alloc_abuf()
  if bPtr == nil: return false
  if ma_abuf_init_rate(MA_FORMAT_S16, pe.canais, pe.taxa, pe.frames, pe.dados, bPtr) != MA_SUCCESS:
    c_free_abuf(bPtr)
    return false
  let sPtr = c_alloc_sound()
  if sPtr == nil or
     ma_sound_init_from_data_source(enginePtr, bPtr, MA_SOUND_FLAG_NO_SPATIALIZATION, nil, sPtr) != MA_SUCCESS:
    if sPtr != nil: c_free_sound(sPtr)
    ma_audio_buffer_uninit(bPtr)
    c_free_abuf(bPtr)
    return false
  ma_sound_set_volume(sPtr, (max(0, min(100, volume)).float / 100.0).cfloat)
  if repetir: ma_sound_set_looping(sPtr, ma_bool32(1))
  if ma_sound_start(sPtr) != MA_SUCCESS:
    liberarEfeito(EfeitoAtivo(som: sPtr, buf: bPtr))
    return false
  ef = EfeitoAtivo(som: sPtr, buf: bPtr)
  true

proc tocarEfeitoSistema*(caminho: string, volume: int): bool =
  ## Toca o arquivo (m4a, ogg/opus, wav...) em segundo plano e volta na hora. volume: 0..100.
  try:
    var i = 0
    while i < efeitosAtivos.len:          # solta os que já terminaram
      if ma_sound_at_end(efeitosAtivos[i].som) != 0:
        liberarEfeito(efeitosAtivos[i])
        efeitosAtivos.delete(i)
      else: inc i
    var ef: EfeitoAtivo
    result = iniciarEfeito(caminho, volume, false, ef)
    if result: efeitosAtivos.add ef
  except Exception:
    registrarExcecao("Erro ao tocar efeito sonoro")
    result = false

var efeitoLoop: EfeitoAtivo   ## toque/tom da ligação em repetição: um por vez

proc pararEfeitoLoop*() =
  if efeitoLoop.som == nil: return
  discard ma_sound_stop(efeitoLoop.som)
  liberarEfeito(efeitoLoop)
  efeitoLoop = EfeitoAtivo()

proc tocarEfeitoLoop*(caminho: string, volume: int): bool =
  ## Repete o arquivo sem emenda (o loop é do próprio miniaudio) até pararEfeitoLoop. Troca o anterior.
  try:
    pararEfeitoLoop()
    result = iniciarEfeito(caminho, volume, true, efeitoLoop)
  except Exception:
    registrarExcecao("Erro ao tocar o som da ligação")
    result = false

var efeitoPrevia: EfeitoAtivo   ## prévia das Configurações: uma por vez, fora de efeitosAtivos

proc pararEfeitoPrevia*() =
  if efeitoPrevia.som == nil: return
  discard ma_sound_stop(efeitoPrevia.som)
  liberarEfeito(efeitoPrevia)
  efeitoPrevia = EfeitoAtivo()

proc tocarEfeitoPrevia*(caminho: string, volume, limiteSeg: int): bool =
  ## Toca uma vez, no máximo `limiteSeg` segundos. Corta a prévia anterior.
  try:
    pararEfeitoPrevia()
    result = iniciarEfeito(caminho, volume, false, efeitoPrevia, limiteSeg)
  except Exception:
    registrarExcecao("Erro ao tocar a prévia do som")
    result = false

proc extensaoPorMime(mime: string): string =
  let m = mime.toLowerAscii()
  if "ogg" in m or "opus" in m: ".ogg"
  elif "mp3" in m or "mpeg" in m: ".mp3"
  elif "mp4" in m or "video" in m: ".mp4"
  elif "m4a" in m or "aac" in m: ".m4a"
  elif "wav" in m: ".wav"
  else: ".ogg"

proc salvarNoCacheETocar*(msgId, dadosBase64, mime: string, apenasCache: bool, erroOut: var string): bool =
  erroOut = ""
  var limpo = dadosBase64.strip()
  let idx = limpo.find("base64,")
  if idx >= 0:
    limpo = limpo[idx + 7 .. ^1]
  limpo = limpo.replace("\r", "").replace("\n", "").strip()

  var bytes: string
  try:
    bytes = decode(limpo)
  except Exception:
    erroOut = t("Áudio inválido.", "Invalid audio.", "Audio no válido.")
    return false

  if bytes.len < 32:
    erroOut = t("Áudio vazio ou inválido.", "Empty or invalid audio.", "Audio vacío o no válido.")
    return false

  let ext = extensaoPorMime(mime)
  let destino = pastaCacheMidia() / (nomeSeguroId(msgId) & ext)
  try:
    writeFile(destino, bytes)
  except Exception:
    erroOut = t("Não foi possível salvar o áudio no computador.", "Couldn't save the audio on this computer.", "No se pudo guardar el audio en el equipo.")
    return false

  if apenasCache:
    return true

  tocarArquivoLocal(destino, msgId, erroOut)

proc iniciarGravacao*(): bool =
  pararReproducao()
  if gravando: return false

  tocarSom(sGravacaoInicio)        # k69 antes de abrir o microfone (abrir leva alguns décimos de segundo)
  let res = start_miniaudio_capture()
  if res != 0:
    falar(t("Microfone indisponível.", "Microphone unavailable.", "Micrófono no disponible."))
    escreverLog("Áudio: falha ao iniciar a captura do microfone (código " & $res & ").")
    return false

  gravando = true
  gravacaoPausada = false
  falar(t("Gravando.", "Recording.", "Grabando."))
  true

proc iniciarGravacaoComputador*(comVoz: bool): bool =
  ## Loopback do computador. Com `comVoz`, mistura o microfone na mesma gravação.
  pararReproducao()
  if gravando: return false
  tocarSom(sGravacaoInicio)
  let res = start_miniaudio_loopback(if comVoz: 1 else: 0)
  if res < 0:
    falar(t("Não foi possível gravar o áudio do computador.",
      "Couldn't record the computer audio.", "No se pudo grabar el audio del equipo."))
    escreverLog("Áudio: falha ao iniciar o loopback (código " & $res & ").")
    return false
  gravando = true
  gravacaoPausada = false
  if not comVoz:
    falar(t("Gravando só o áudio do computador.", "Recording only the computer audio.", "Grabando solo el audio del equipo."))
  elif res == 1:
    falar(t("Microfone indisponível. Gravando só o áudio do computador.",
      "Microphone unavailable. Recording only the computer audio.",
      "Micrófono no disponible. Grabando solo el audio del equipo."))
  else:
    falar(t("Gravando o áudio do computador e a sua voz.",
      "Recording the computer audio and your voice.",
      "Grabando el audio del equipo y tu voz."))
  true

proc iniciarGravacaoAplicativos*(pids: openArray[uint32], comVoz: bool): bool =
  ## Só os processos marcados. Não cai no áudio do computador inteiro.
  if pids.len == 0: return false
  pararReproducao()
  if gravando: return false
  tocarSom(sGravacaoInicio)
  var lista = @pids
  let res = start_captura_processos(addr lista[0], lista.len.cint, if comVoz: 1 else: 0)
  if res < 0:
    falar(t("Não foi possível gravar só esses aplicativos.",
      "Couldn't record only those apps.", "No se pudo grabar solo esas aplicaciones."))
    escreverLog("Áudio: falha na captura por aplicativo (código " & $res & ").")
    return false
  gravando = true
  gravacaoPausada = false
  if not comVoz:
    falar(t("Gravando o áudio dos aplicativos escolhidos.",
      "Recording audio from the chosen apps.", "Grabando el audio de las aplicaciones elegidas."))
  elif res == 1:
    falar(t("Microfone indisponível. Gravando só o áudio dos aplicativos escolhidos.",
      "Microphone unavailable. Recording only audio from the chosen apps.",
      "Micrófono no disponible. Grabando solo el audio de las aplicaciones elegidas."))
  else:
    falar(t("Gravando o áudio dos aplicativos escolhidos e a sua voz.",
      "Recording audio from the chosen apps and your voice.",
      "Grabando el audio de las aplicaciones elegidas y tu voz."))
  true

proc pararGravacao*(enviar: bool, somEnvio = true): string =
  if not gravando: return ""
  var pcmData: pointer = nil
  let pcmSize = stop_miniaudio_capture(addr pcmData)
  gravando = false
  gravacaoPausada = false

  if not enviar or pcmSize < 320 or pcmData == nil:
    if pcmData != nil:
      {.emit: "free(`pcmData`);".}
    return ""

  if somEnvio: tocarSom(sGravacaoEnvio)         # k67 na hora em que solta, antes de codificar (a codificação demora conforme o tamanho)
  # Nome único: uma gravação ainda na fila de envio (sem internet) não é sobrescrita pela próxima.
  let arqOgg = getTempDir() / ("zapacessivel_gravacao_" & $GetTickCount64() & ".ogg")
  if fileExists(arqOgg):
    try: removeFile(arqOgg)
    except Exception: discard

  let numSamples = pcmSize div csize_t(sizeof(int16))
  let res = gravar_pcm_para_ogg_opus(arqOgg.cstring, cast[ptr int16](pcmData), numSamples.csize_t, 48000, lz_cap_canais())
  
  {.emit: "free(`pcmData`);".}

  if res != 0:
    escreverLog("Áudio: falha ao codificar Opus (código " & $res & ").")
    return ""

  return arqOgg

proc alternarPausaGravacao*(): bool =
  ## Espaço durante a gravação: pausa/retoma (o que for falado em pausa não entra no áudio).
  if not gravando: return false
  gravacaoPausada = not gravacaoPausada
  pause_miniaudio_capture(if gravacaoPausada: 1 else: 0)
  falar(if gravacaoPausada: t("Gravação pausada.", "Recording paused.", "Grabación en pausa.")
        else: t("Gravação retomada.", "Recording resumed.", "Grabación reanudada."))
  true
