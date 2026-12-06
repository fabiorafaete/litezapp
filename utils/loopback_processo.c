/* Captura WASAPI loopback por processo (árvore de processos) para compartilhar o áudio de um
   aplicativo nas chamadas. O miniaudio incluído não ativa o dispositivo virtual
   "VAD\Process_Loopback" em builds Desktop (só pelo caminho UWP), por isso a ativação é feita aqui
   com ActivateAudioInterfaceAsync, carregado em tempo de execução de mmdevapi.dll.

   Saída: PCM s16 estéreo 48 kHz numa fila circular em memória, por slot (0 = aplicativo,
   1 = leitor de tela). Nada é gravado em arquivo. Requer Windows build 20348 ou posterior. */
#define COBJMACROS
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <initguid.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <string.h>

/* audioclientactivationparams.h não vem no MinGW. */
typedef enum { LZ_ATIVACAO_PADRAO = 0, LZ_ATIVACAO_LOOPBACK_PROCESSO = 1 } LzTipoAtivacao;
typedef enum { LZ_INCLUIR_ARVORE = 0, LZ_EXCLUIR_ARVORE = 1 } LzModoLoopback;
typedef struct { DWORD TargetProcessId; LzModoLoopback ProcessLoopbackMode; } LzParamsLoopback;
typedef struct { LzTipoAtivacao ActivationType; LzParamsLoopback ProcessLoopbackParams; } LzParamsAtivacao;

typedef HRESULT (WINAPI *LzPfnAtivar)(LPCWSTR, REFIID, PROPVARIANT*, IActivateAudioInterfaceCompletionHandler*,
                                      IActivateAudioInterfaceAsyncOperation**);

static const IID LZ_IID_IAgileObject = {0x94EA2B94, 0xE9CC, 0x49E0, {0xC0, 0xFF, 0xEE, 0x64, 0xCA, 0x8F, 0x5B, 0x90}};

#define LZ_TAXA 48000u
#define LZ_CANAIS 2u
#define LZ_QUADRO_BYTES 4u
#define LZ_ANEL_BYTES (LZ_TAXA * LZ_QUADRO_BYTES * 3u) /* 3 s */

/* Estados devolvidos por lz_audio_compartilhar_ativo. */
#define LZ_ESTADO_PARADA 0
#define LZ_ESTADO_ATIVA 1
#define LZ_ESTADO_FONTE_FECHOU 2
#define LZ_ESTADO_FALHA 3

typedef struct {
    CRITICAL_SECTION trava;
    int travaPronta;
    HANDLE thread;
    HANDLE eventoPronto;
    HANDLE eventoParar;
    volatile LONG estado;
    volatile LONG resultadoInicio;
    DWORD processoId;
    size_t posLeitura, posEscrita, usados;
    unsigned char anel[LZ_ANEL_BYTES];
} LzCapturaProcesso;

static LzCapturaProcesso g_lzCaptura[2];

/* --- IActivateAudioInterfaceCompletionHandler mínimo (objeto na pilha, ágil) --- */
typedef struct {
    IActivateAudioInterfaceCompletionHandlerVtbl* lpVtbl;
    HANDLE concluido;
} LzManipulador;

static HRESULT STDMETHODCALLTYPE lz_man_qi(IActivateAudioInterfaceCompletionHandler* self, REFIID riid, void** pp) {
    if (IsEqualIID(riid, &IID_IUnknown) || IsEqualIID(riid, &IID_IActivateAudioInterfaceCompletionHandler) ||
        IsEqualIID(riid, &LZ_IID_IAgileObject)) {
        *pp = self;
        return S_OK;
    }
    *pp = NULL;
    return E_NOINTERFACE;
}
static ULONG STDMETHODCALLTYPE lz_man_addref(IActivateAudioInterfaceCompletionHandler* self) { (void)self; return 1; }
static ULONG STDMETHODCALLTYPE lz_man_release(IActivateAudioInterfaceCompletionHandler* self) { (void)self; return 1; }
static HRESULT STDMETHODCALLTYPE lz_man_concluido(IActivateAudioInterfaceCompletionHandler* self,
                                                  IActivateAudioInterfaceAsyncOperation* op) {
    (void)op;
    SetEvent(((LzManipulador*)self)->concluido);
    return S_OK;
}
static IActivateAudioInterfaceCompletionHandlerVtbl g_lzManVtbl = {lz_man_qi, lz_man_addref, lz_man_release, lz_man_concluido};

static HRESULT lz_ativar_cliente(DWORD processoId, IAudioClient** cliente) {
    static LzPfnAtivar ativar = NULL;
    if (!ativar) {
        HMODULE mod = LoadLibraryW(L"mmdevapi.dll");
        if (!mod) return HRESULT_FROM_WIN32(GetLastError());
        ativar = (LzPfnAtivar)(void*)GetProcAddress(mod, "ActivateAudioInterfaceAsync");
        if (!ativar) return HRESULT_FROM_WIN32(ERROR_PROC_NOT_FOUND);
    }
    LzParamsAtivacao params;
    params.ActivationType = LZ_ATIVACAO_LOOPBACK_PROCESSO;
    params.ProcessLoopbackParams.TargetProcessId = processoId;
    params.ProcessLoopbackParams.ProcessLoopbackMode = LZ_INCLUIR_ARVORE;
    PROPVARIANT pv;
    PropVariantInit(&pv);
    pv.vt = VT_BLOB;
    pv.blob.cbSize = sizeof(params);
    pv.blob.pBlobData = (BYTE*)&params;

    LzManipulador man = {&g_lzManVtbl, CreateEventW(NULL, FALSE, FALSE, NULL)};
    if (!man.concluido) return HRESULT_FROM_WIN32(GetLastError());
    IActivateAudioInterfaceAsyncOperation* op = NULL;
    HRESULT hr = ativar(L"VAD\\Process_Loopback", &IID_IAudioClient, &pv,
                        (IActivateAudioInterfaceCompletionHandler*)&man, &op);
    if (SUCCEEDED(hr)) {
        if (WaitForSingleObject(man.concluido, 5000) != WAIT_OBJECT_0) hr = HRESULT_FROM_WIN32(WAIT_TIMEOUT);
        else {
            HRESULT hrAtivacao = E_FAIL;
            IUnknown* unk = NULL;
            hr = IActivateAudioInterfaceAsyncOperation_GetActivateResult(op, &hrAtivacao, &unk);
            if (SUCCEEDED(hr)) hr = hrAtivacao;
            if (SUCCEEDED(hr) && unk) hr = IUnknown_QueryInterface(unk, &IID_IAudioClient, (void**)cliente);
            if (unk) IUnknown_Release(unk);
        }
    }
    if (op) IActivateAudioInterfaceAsyncOperation_Release(op);
    CloseHandle(man.concluido);
    return hr;
}

static void lz_anel_escrever(LzCapturaProcesso* c, const unsigned char* src, size_t bytes, int silencio) {
    if (bytes > LZ_ANEL_BYTES) {
        size_t excesso = bytes - LZ_ANEL_BYTES;
        if (!silencio) src += excesso;
        bytes -= excesso;
    }
    EnterCriticalSection(&c->trava);
    size_t livre = LZ_ANEL_BYTES - c->usados;
    if (bytes > livre) { /* descarta o mais antigo: preferimos atraso curto a fila longa */
        size_t descartar = bytes - livre;
        c->posLeitura = (c->posLeitura + descartar) % LZ_ANEL_BYTES;
        c->usados -= descartar;
    }
    size_t primeiro = LZ_ANEL_BYTES - c->posEscrita;
    if (primeiro > bytes) primeiro = bytes;
    if (silencio) {
        memset(c->anel + c->posEscrita, 0, primeiro);
        if (bytes > primeiro) memset(c->anel, 0, bytes - primeiro);
    } else {
        memcpy(c->anel + c->posEscrita, src, primeiro);
        if (bytes > primeiro) memcpy(c->anel, src + primeiro, bytes - primeiro);
    }
    c->posEscrita = (c->posEscrita + bytes) % LZ_ANEL_BYTES;
    c->usados += bytes;
    LeaveCriticalSection(&c->trava);
}

static DWORD WINAPI lz_thread_captura(LPVOID arg) {
    LzCapturaProcesso* c = (LzCapturaProcesso*)arg;
    IAudioClient* cliente = NULL;
    IAudioCaptureClient* captura = NULL;
    HANDLE eventoAudio = NULL;
    HANDLE processo = NULL;
    HRESULT hr = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    int comPronto = SUCCEEDED(hr);

    /* Aberto antes da ativação: um PID que já terminou ativa sem erro e só entregaria silêncio. */
    processo = OpenProcess(SYNCHRONIZE, FALSE, c->processoId);
    if (!processo || WaitForSingleObject(processo, 0) == WAIT_OBJECT_0) hr = HRESULT_FROM_WIN32(ERROR_NOT_FOUND);
    if (comPronto && SUCCEEDED(hr)) hr = lz_ativar_cliente(c->processoId, &cliente);
    if (SUCCEEDED(hr)) {
        WAVEFORMATEX fmt;
        memset(&fmt, 0, sizeof(fmt));
        fmt.wFormatTag = WAVE_FORMAT_PCM;
        fmt.nChannels = LZ_CANAIS;
        fmt.nSamplesPerSec = LZ_TAXA;
        fmt.wBitsPerSample = 16;
        fmt.nBlockAlign = LZ_QUADRO_BYTES;
        fmt.nAvgBytesPerSec = LZ_TAXA * LZ_QUADRO_BYTES;
        hr = IAudioClient_Initialize(cliente, AUDCLNT_SHAREMODE_SHARED,
                                     AUDCLNT_STREAMFLAGS_LOOPBACK | AUDCLNT_STREAMFLAGS_EVENTCALLBACK |
                                         AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM | AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY,
                                     2000000 /* 200 ms */, 0, &fmt, NULL);
    }
    if (SUCCEEDED(hr)) {
        eventoAudio = CreateEventW(NULL, FALSE, FALSE, NULL);
        hr = eventoAudio ? IAudioClient_SetEventHandle(cliente, eventoAudio) : E_OUTOFMEMORY;
    }
    if (SUCCEEDED(hr)) hr = IAudioClient_GetService(cliente, &IID_IAudioCaptureClient, (void**)&captura);
    if (SUCCEEDED(hr)) hr = IAudioClient_Start(cliente);

    c->resultadoInicio = hr;
    InterlockedExchange(&c->estado, SUCCEEDED(hr) ? LZ_ESTADO_ATIVA : LZ_ESTADO_FALHA);
    SetEvent(c->eventoPronto);

    if (SUCCEEDED(hr)) {
        HANDLE espera[3] = {c->eventoParar, eventoAudio, processo}; /* processo: avisa se a fonte fechar */
        for (;;) {
            DWORD r = WaitForMultipleObjects(3, espera, FALSE, 200);
            if (r == WAIT_OBJECT_0) break;
            if (r == WAIT_OBJECT_0 + 2) { InterlockedExchange(&c->estado, LZ_ESTADO_FONTE_FECHOU); break; }
            UINT32 pacote = 0;
            while (SUCCEEDED(IAudioCaptureClient_GetNextPacketSize(captura, &pacote)) && pacote > 0) {
                BYTE* dados = NULL;
                UINT32 quadros = 0;
                DWORD flags = 0;
                if (FAILED(IAudioCaptureClient_GetBuffer(captura, &dados, &quadros, &flags, NULL, NULL))) break;
                if (quadros > 0)
                    lz_anel_escrever(c, dados, (size_t)quadros * LZ_QUADRO_BYTES, (flags & AUDCLNT_BUFFERFLAGS_SILENT) != 0);
                IAudioCaptureClient_ReleaseBuffer(captura, quadros);
            }
        }
        IAudioClient_Stop(cliente);
    }

    if (processo) CloseHandle(processo);
    if (captura) IAudioCaptureClient_Release(captura);
    if (cliente) IAudioClient_Release(cliente);
    if (eventoAudio) CloseHandle(eventoAudio);
    if (comPronto) CoUninitialize();
    return 0;
}

static void lz_liberar_thread(LzCapturaProcesso* c) {
    if (c->thread) {
        SetEvent(c->eventoParar);
        WaitForSingleObject(c->thread, 3000);
        CloseHandle(c->thread);
        c->thread = NULL;
    }
    if (c->eventoParar) { CloseHandle(c->eventoParar); c->eventoParar = NULL; }
    if (c->eventoPronto) { CloseHandle(c->eventoPronto); c->eventoPronto = NULL; }
}

/* 0 = ok; negativo = erro de parâmetro/recurso; senão o HRESULT da ativação/inicialização. */
int lz_audio_compartilhar_iniciar(int slot, unsigned int processoId) {
    if (slot < 0 || slot > 1 || processoId == 0) return -1;
    LzCapturaProcesso* c = &g_lzCaptura[slot];
    if (c->estado == LZ_ESTADO_ATIVA) return -2;
    lz_liberar_thread(c); /* restos de uma captura cuja fonte fechou */
    if (!c->travaPronta) {
        if (!InitializeCriticalSectionAndSpinCount(&c->trava, 0)) return -3;
        c->travaPronta = 1;
    }
    EnterCriticalSection(&c->trava);
    c->posLeitura = c->posEscrita = c->usados = 0;
    LeaveCriticalSection(&c->trava);
    c->processoId = processoId;
    c->resultadoInicio = E_FAIL;
    InterlockedExchange(&c->estado, LZ_ESTADO_PARADA);
    c->eventoPronto = CreateEventW(NULL, TRUE, FALSE, NULL);
    c->eventoParar = CreateEventW(NULL, TRUE, FALSE, NULL);
    if (!c->eventoPronto || !c->eventoParar) { lz_liberar_thread(c); return -3; }
    c->thread = CreateThread(NULL, 0, lz_thread_captura, c, 0, NULL);
    if (!c->thread) { lz_liberar_thread(c); return -3; }
    if (WaitForSingleObject(c->eventoPronto, 8000) != WAIT_OBJECT_0) {
        lz_liberar_thread(c);
        InterlockedExchange(&c->estado, LZ_ESTADO_PARADA);
        return -4;
    }
    if (c->estado != LZ_ESTADO_ATIVA) {
        int hr = (int)c->resultadoInicio;
        lz_liberar_thread(c);
        InterlockedExchange(&c->estado, LZ_ESTADO_PARADA);
        return hr ? hr : -5;
    }
    return 0;
}

size_t lz_audio_compartilhar_ler(int slot, void* destino, size_t maxBytes) {
    if (slot < 0 || slot > 1 || !destino || maxBytes == 0) return 0;
    LzCapturaProcesso* c = &g_lzCaptura[slot];
    if (!c->travaPronta) return 0;
    EnterCriticalSection(&c->trava);
    size_t bytes = c->usados < maxBytes ? c->usados : maxBytes;
    bytes -= bytes % LZ_QUADRO_BYTES;
    size_t primeiro = LZ_ANEL_BYTES - c->posLeitura;
    if (primeiro > bytes) primeiro = bytes;
    memcpy(destino, c->anel + c->posLeitura, primeiro);
    if (bytes > primeiro) memcpy((unsigned char*)destino + primeiro, c->anel, bytes - primeiro);
    c->posLeitura = (c->posLeitura + bytes) % LZ_ANEL_BYTES;
    c->usados -= bytes;
    LeaveCriticalSection(&c->trava);
    return bytes;
}

int lz_audio_compartilhar_parar(int slot) {
    if (slot < 0 || slot > 1) return 0;
    LzCapturaProcesso* c = &g_lzCaptura[slot];
    int tinha = c->thread != NULL;
    lz_liberar_thread(c);
    InterlockedExchange(&c->estado, LZ_ESTADO_PARADA);
    if (c->travaPronta) {
        EnterCriticalSection(&c->trava);
        c->posLeitura = c->posEscrita = c->usados = 0;
        LeaveCriticalSection(&c->trava);
    }
    return tinha;
}

int lz_audio_compartilhar_ativo(int slot) {
    if (slot < 0 || slot > 1) return LZ_ESTADO_PARADA;
    return (int)g_lzCaptura[slot].estado;
}
