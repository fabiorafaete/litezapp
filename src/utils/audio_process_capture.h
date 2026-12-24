/* Part of audio_native.c: shares its buffers, so it is included there and not compiled alone. */
/* Captura só a árvore de processos pedida (loopback por PID, Windows 10 2004+). */
#define LZ_NPROC 8
#define LZ_PB_BUFFER_100NS 2000000LL   /* 200 ms */
static char* g_pbBuf[LZ_NPROC];
static size_t g_pbSize[LZ_NPROC];
static size_t g_pbLim[LZ_NPROC];
static int g_pbCh[LZ_NPROC];
static int g_pbFloat[LZ_NPROC];
static void* g_pbClient[LZ_NPROC];
static void* g_pbCapCli[LZ_NPROC];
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
    float s = x * 32768.0f;
    if (s >= 32767.0f) return 32767;
    if (s <= -32768.0f) return -32768;
    return (int16_t)lrintf(s);
}

/* Windows already delivers 48 kHz, the rate of the recording: no sample is repeated or dropped here. */
static void lz_pb_emit(int idx, float esq, float dir) {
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
    /* 48 kHz, the rate of the recording, so Windows does any conversion with its own resampler. Float first, which
       is what the mixer uses; 16 bits if this Windows refuses it. */
    int idx = g_pbN;
    HRESULT hrI = -1;
    for (int tentativa = 0; tentativa < 2 && hrI < 0; tentativa++) {
        WAVEFORMATEX fmt;
        memset(&fmt, 0, sizeof fmt);
        g_pbFloat[idx] = tentativa == 0;
        fmt.wFormatTag = g_pbFloat[idx] ? 3 : 1;   /* IEEE float or PCM */
        fmt.nChannels = 2;
        fmt.nSamplesPerSec = 48000;
        fmt.wBitsPerSample = g_pbFloat[idx] ? 32 : 16;
        fmt.nBlockAlign = (WORD)(fmt.nChannels * fmt.wBitsPerSample / 8);
        fmt.nAvgBytesPerSec = fmt.nSamplesPerSec * fmt.nBlockAlign;
        /* LOOPBACK | AUTOCONVERTPCM. 200 ms of buffer: the reading thread can be late without losing sound. */
        hrI = ((FnInit)cv[3])(client, 0, 0x00020000u | 0x80000000u, LZ_PB_BUFFER_100NS, 0, &fmt, NULL);
    }
    g_pbCh[idx] = 2;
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
    g_pbN++;
    return 0;
}

static void lz_ler_processos(void) {
    for (int i = 0; i < g_pbN; i++) {
        if (!g_pbCapCli[i]) continue;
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
            if (!g_capPaused) lz_pb_quadro(i, data, frames, flags);   /* paused: read and thrown away */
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
            lz_soma_para_s16(acc, out, n);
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
    lz_ler_processos();   /* what was still in the buffer when the recording ended */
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
