/* LiteZapp — captura do som do PC para a ligação (usado por ui/somdopc.nim).
 *
 * Captura (WASAPI, numa thread própria em MTA):
 *   pid != 0: loopback POR PROCESSO. ActivateAudioInterfaceAsync (Mmdevapi.dll, carregada só aqui) com
 *   VIRTUAL_AUDIO_DEVICE_PROCESS_LOOPBACK: incluir a árvore do aplicativo escolhido, ou excluir a do LiteZapp para
 *   "todo o som do PC, exceto esta chamada" (sem eco da voz do outro lado). Existe a partir do build 20348.
 *   Sem ele: loopback comum do alto-falante padrão (inclui a ligação) e sompc_iniciar devolve SOMPC_GERAL.
 *   Nos dois casos o IAudioClient já entrega 16 kHz mono float32 (AUTOCONVERTPCM: o próprio Windows converte),
 *   o formato do codificador da ligação, e a thread chama direto a DLL (LzSomPcEnviar): sem fila nem alocação.
 *   (O miniaudio do projeto não serve aqui: no desktop ele não ativa o loopback por processo.)
 * Lista: janelas visíveis de aplicativos (como no Alt+Tab) e quem está tocando som agora (sessões de áudio ativas
 *   em qualquer saída), atribuindo o som de um processo filho (ex.: serviço de áudio do navegador) à janela do pai.
 */
#include <windows.h>
#include <tlhelp32.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <audiopolicy.h>
#include <wchar.h>

#define SOMPC_TAXA 16000
#define SOMPC_BUFFER_HNS 2000000      /* 200 ms de buffer no Windows */
#define SOMPC_ESPERA_MS 20            /* acorda a cada 20 ms mesmo sem evento (o loopback comum pode não sinalizar) */
#define SOMPC_INICIO_MS 5000          /* quanto sompc_iniciar espera a ativação */

enum { SOMPC_FALHOU = -1, SOMPC_SEPARADO = 0, SOMPC_GERAL = 1 };

typedef int (*SomPcEnviar)(int alca, const float *dados, int n);

/* GUIDs locais (como no miniaudio): nem todo mingw exporta estes na libuuid. */
static const CLSID SOMPC_CLSID_Enumerador = {0xBCDE0395, 0xE52F, 0x467C, {0x8E, 0x3D, 0xC4, 0x57, 0x92, 0x91, 0x69, 0x2E}};
static const IID SOMPC_IID_Enumerador = {0xA95664D2, 0x9614, 0x4F35, {0xA7, 0x46, 0xDE, 0x8D, 0xB6, 0x36, 0x17, 0xE6}};
static const IID SOMPC_IID_Sessoes2 = {0x77AA99A0, 0x1BD6, 0x484F, {0x8B, 0xC7, 0x2C, 0x65, 0x4C, 0x9A, 0x9B, 0x6F}};
static const IID SOMPC_IID_Sessao2 = {0xBFB7FF88, 0x7239, 0x4FC9, {0x8F, 0xA2, 0x07, 0xC9, 0x50, 0xBE, 0x9C, 0x6D}};
static const IID SOMPC_IID_Cliente = {0x1CB9AD4C, 0xDBFA, 0x4C32, {0xB1, 0x78, 0xC2, 0xF5, 0x68, 0xA7, 0x03, 0xB2}};
static const IID SOMPC_IID_Captura = {0xC8ADBD64, 0xE71E, 0x48A0, {0xA4, 0xDE, 0x18, 0x5C, 0x39, 0x5C, 0xD3, 0x17}};
static const IID SOMPC_IID_Desconhecido = {0x00000000, 0x0000, 0x0000, {0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46}};
static const IID SOMPC_IID_Agil = {0x94EA2B94, 0xE9CC, 0x49E0, {0xC0, 0xFF, 0xEE, 0x64, 0xCA, 0x8F, 0x5B, 0x90}};
static const IID SOMPC_IID_AoAtivar = {0x41D949AB, 0x9862, 0x444A, {0x80, 0xF6, 0xC2, 0x61, 0x33, 0x4D, 0xA5, 0xEB}};

/* ---- Ativação assíncrona (audioclientactivationparams.h / mmdeviceapi.h, declarados aqui) ---- */
typedef struct { DWORD TargetProcessId; int ProcessLoopbackMode; } SomPcParamsLoop;   /* 0 incluir, 1 excluir */
typedef struct { int ActivationType; SomPcParamsLoop ProcessLoopbackParams; } SomPcParamsAtiv;   /* 1 = loopback */

typedef struct SomPcOperacao SomPcOperacao;
typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(SomPcOperacao *, REFIID, void **);
    ULONG (STDMETHODCALLTYPE *AddRef)(SomPcOperacao *);
    ULONG (STDMETHODCALLTYPE *Release)(SomPcOperacao *);
    HRESULT (STDMETHODCALLTYPE *GetActivateResult)(SomPcOperacao *, HRESULT *, IUnknown **);
} SomPcOperacaoVtbl;
struct SomPcOperacao { const SomPcOperacaoVtbl *lpVtbl; };

typedef struct SomPcAoAtivar SomPcAoAtivar;
typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(SomPcAoAtivar *, REFIID, void **);
    ULONG (STDMETHODCALLTYPE *AddRef)(SomPcAoAtivar *);
    ULONG (STDMETHODCALLTYPE *Release)(SomPcAoAtivar *);
    HRESULT (STDMETHODCALLTYPE *ActivateCompleted)(SomPcAoAtivar *, SomPcOperacao *);
} SomPcAoAtivarVtbl;
struct SomPcAoAtivar { const SomPcAoAtivarVtbl *lpVtbl; HANDLE pronto; };   /* na pilha: a espera é síncrona */

typedef HRESULT (WINAPI *SomPcAtivarFn)(LPCWSTR, REFIID, PROPVARIANT *, SomPcAoAtivar *, SomPcOperacao **);

static HRESULT STDMETHODCALLTYPE aoAtivarQI(SomPcAoAtivar *o, REFIID r, void **pp) {
    if (IsEqualIID(r, &SOMPC_IID_Desconhecido) || IsEqualIID(r, &SOMPC_IID_Agil) || IsEqualIID(r, &SOMPC_IID_AoAtivar)) {
        *pp = o;
        return S_OK;
    }
    *pp = NULL;
    return E_NOINTERFACE;
}
static ULONG STDMETHODCALLTYPE aoAtivarRef(SomPcAoAtivar *o) { (void)o; return 1; }
static HRESULT STDMETHODCALLTYPE aoAtivarFim(SomPcAoAtivar *o, SomPcOperacao *op) {
    (void)op;
    SetEvent(o->pronto);
    return S_OK;
}
static const SomPcAoAtivarVtbl aoAtivarVtbl = { aoAtivarQI, aoAtivarRef, aoAtivarRef, aoAtivarFim };

/* IAudioClient do loopback por processo, ou NULL (Windows sem suporte, ou falha). */
static IAudioClient *somPcClienteProcesso(DWORD pid, int excluir) {
    static SomPcAtivarFn ativar;
    static int tentou;
    IAudioClient *cliente = NULL;
    if (!tentou) {
        HMODULE mmdev = LoadLibraryExW(L"Mmdevapi.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
        tentou = 1;
        if (mmdev) ativar = (SomPcAtivarFn)(void *)GetProcAddress(mmdev, "ActivateAudioInterfaceAsync");
    }
    if (ativar == NULL) return NULL;
    SomPcParamsAtiv params = { 1, { pid, excluir ? 1 : 0 } };
    PROPVARIANT pv;
    ZeroMemory(&pv, sizeof(pv));
    pv.vt = VT_BLOB;
    pv.blob.cbSize = sizeof(params);
    pv.blob.pBlobData = (BYTE *)&params;
    SomPcAoAtivar aoAtivar = { &aoAtivarVtbl, CreateEventW(NULL, TRUE, FALSE, NULL) };
    SomPcOperacao *op = NULL;
    if (aoAtivar.pronto == NULL) return NULL;
    if (SUCCEEDED(ativar(L"VAD\\Process_Loopback", &SOMPC_IID_Cliente, &pv, &aoAtivar, &op)) && op != NULL) {
        HRESULT hr = E_FAIL;
        IUnknown *unk = NULL;
        if (WaitForSingleObject(aoAtivar.pronto, SOMPC_INICIO_MS) == WAIT_OBJECT_0 &&
            SUCCEEDED(op->lpVtbl->GetActivateResult(op, &hr, &unk)) && SUCCEEDED(hr) && unk != NULL) {
            unk->lpVtbl->QueryInterface(unk, &SOMPC_IID_Cliente, (void **)&cliente);
        }
        if (unk) unk->lpVtbl->Release(unk);
        op->lpVtbl->Release(op);
    }
    CloseHandle(aoAtivar.pronto);
    return cliente;
}

/* IAudioClient do alto-falante padrão (para o loopback comum), ou NULL. */
static IAudioClient *somPcClientePadrao(void) {
    IMMDeviceEnumerator *en = NULL;
    IMMDevice *dev = NULL;
    IAudioClient *cliente = NULL;
    if (FAILED(CoCreateInstance(&SOMPC_CLSID_Enumerador, NULL, CLSCTX_ALL, &SOMPC_IID_Enumerador, (void **)&en)))
        return NULL;
    if (SUCCEEDED(en->lpVtbl->GetDefaultAudioEndpoint(en, eRender, eConsole, &dev))) {
        dev->lpVtbl->Activate(dev, &SOMPC_IID_Cliente, CLSCTX_ALL, NULL, (void **)&cliente);
        dev->lpVtbl->Release(dev);
    }
    en->lpVtbl->Release(en);
    return cliente;
}

/* ---- Thread de captura ---- */
static HANDLE g_thread, g_parar, g_pronto, g_evento;
static SomPcEnviar g_enviar;
static int g_alca, g_pidAlvo, g_excluir;
static volatile LONG g_modo;        /* resultado da abertura (SOMPC_*) */
static volatile LONG g_recusado;    /* a DLL recusou um bloco: a ligação acabou ou o compartilhamento foi parado */
static volatile LONG g_caiu;        /* o dispositivo deixou de funcionar (ex.: saída desconectada) */

static int somPcAbrir(IAudioClient **pc, IAudioCaptureClient **pcap, int *modo) {
    /* 16 kHz mono float32: o Windows converte (AUTOCONVERTPCM com resampler de boa qualidade). */
    WAVEFORMATEX wf = { WAVE_FORMAT_IEEE_FLOAT, 1, SOMPC_TAXA, SOMPC_TAXA * 4, 4, 32, 0 };
    DWORD flags = AUDCLNT_STREAMFLAGS_LOOPBACK | AUDCLNT_STREAMFLAGS_EVENTCALLBACK |
                  AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM | AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY;
    for (int tentativa = 0; tentativa < 2; tentativa++) {
        int separado = tentativa == 0 && g_pidAlvo != 0;
        if (tentativa == 0 && !separado) continue;
        IAudioClient *c = separado ? somPcClienteProcesso((DWORD)g_pidAlvo, g_excluir) : somPcClientePadrao();
        if (c == NULL) continue;
        IAudioCaptureClient *cap = NULL;
        if (SUCCEEDED(c->lpVtbl->Initialize(c, AUDCLNT_SHAREMODE_SHARED, flags, SOMPC_BUFFER_HNS, 0, &wf, NULL)) &&
            SUCCEEDED(c->lpVtbl->SetEventHandle(c, g_evento)) &&
            SUCCEEDED(c->lpVtbl->GetService(c, &SOMPC_IID_Captura, (void **)&cap)) &&
            SUCCEEDED(c->lpVtbl->Start(c))) {
            *pc = c;
            *pcap = cap;
            *modo = separado ? SOMPC_SEPARADO : SOMPC_GERAL;
            return 1;
        }
        if (cap) cap->lpVtbl->Release(cap);
        c->lpVtbl->Release(c);
    }
    return 0;
}

static DWORD WINAPI somPcThread(LPVOID arg) {
    static const float silencio[SOMPC_TAXA / 10];   /* pacote "silencioso" do Windows: 100 ms de zeros por vez */
    IAudioClient *c = NULL;
    IAudioCaptureClient *cap = NULL;
    int modo = SOMPC_FALHOU;
    HANDLE espera[2] = { g_parar, g_evento };
    (void)arg;
    CoInitializeEx(NULL, COINIT_MULTITHREADED);
    SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_HIGHEST);
    if (!somPcAbrir(&c, &cap, &modo)) modo = SOMPC_FALHOU;
    InterlockedExchange(&g_modo, modo);
    SetEvent(g_pronto);
    while (modo != SOMPC_FALHOU && WaitForMultipleObjects(2, espera, FALSE, SOMPC_ESPERA_MS) != WAIT_OBJECT_0) {
        UINT32 n = 0;
        HRESULT hr;
        while ((hr = cap->lpVtbl->GetNextPacketSize(cap, &n)) == S_OK && n > 0) {
            BYTE *dados;
            DWORD f = 0;
            if (FAILED(hr = cap->lpVtbl->GetBuffer(cap, &dados, &n, &f, NULL, NULL))) break;
            if (!g_recusado) {
                int r = 0;
                if (f & AUDCLNT_BUFFERFLAGS_SILENT) {
                    for (UINT32 i = 0; i < n && r == 0; i += SOMPC_TAXA / 10) {
                        UINT32 k = n - i < SOMPC_TAXA / 10 ? n - i : SOMPC_TAXA / 10;
                        r = g_enviar(g_alca, silencio, (int)k);
                    }
                } else {
                    r = g_enviar(g_alca, (const float *)dados, (int)n);
                }
                if (r != 0) InterlockedExchange(&g_recusado, 1);
            }
            cap->lpVtbl->ReleaseBuffer(cap, n);
        }
        if (FAILED(hr)) {   /* AUDCLNT_E_DEVICE_INVALIDATED e afins: a saída sumiu */
            InterlockedExchange(&g_caiu, 1);
            break;
        }
    }
    if (c) c->lpVtbl->Stop(c);
    if (cap) cap->lpVtbl->Release(cap);
    if (c) c->lpVtbl->Release(c);
    CoUninitialize();
    return 0;
}

void sompc_parar(void) {
    if (g_thread == NULL) return;
    SetEvent(g_parar);
    WaitForSingleObject(g_thread, INFINITE);   /* depois disto nada mais chega à DLL */
    CloseHandle(g_thread);
    CloseHandle(g_parar);
    CloseHandle(g_pronto);
    CloseHandle(g_evento);
    g_thread = g_parar = g_pronto = g_evento = NULL;
}

/* SOMPC_SEPARADO (por processo), SOMPC_GERAL (loopback comum, inclui a ligação) ou SOMPC_FALHOU.
   pid = 0: direto o loopback comum. */
int sompc_iniciar(unsigned pid, int excluir, SomPcEnviar enviar, int alca) {
    sompc_parar();
    if (enviar == NULL) return SOMPC_FALHOU;
    g_enviar = enviar;
    g_alca = alca;
    g_pidAlvo = (int)pid;
    g_excluir = excluir;
    g_modo = SOMPC_FALHOU;
    g_recusado = 0;
    g_caiu = 0;
    g_parar = CreateEventW(NULL, TRUE, FALSE, NULL);
    g_pronto = CreateEventW(NULL, TRUE, FALSE, NULL);
    g_evento = CreateEventW(NULL, FALSE, FALSE, NULL);
    g_thread = (g_parar && g_pronto && g_evento) ? CreateThread(NULL, 0, somPcThread, NULL, 0, NULL) : NULL;
    if (g_thread == NULL) {
        if (g_parar) CloseHandle(g_parar);
        if (g_pronto) CloseHandle(g_pronto);
        if (g_evento) CloseHandle(g_evento);
        g_parar = g_pronto = g_evento = NULL;
        return SOMPC_FALHOU;
    }
    /* A ativação roda na thread (MTA); aqui só espera o resultado. */
    if (WaitForSingleObject(g_pronto, SOMPC_INICIO_MS * 2) != WAIT_OBJECT_0 || g_modo == SOMPC_FALHOU) {
        sompc_parar();
        return SOMPC_FALHOU;
    }
    return (int)g_modo;
}

/* 0 = capturando; 1 = a DLL recusou (ligação acabou); 2 = o dispositivo parou sozinho; -1 = desligado. */
int sompc_estado(void) {
    if (g_thread == NULL) return -1;
    if (g_recusado) return 1;
    if (g_caiu || WaitForSingleObject(g_thread, 0) == WAIT_OBJECT_0) return 2;
    return 0;
}

/* ---------------------------------------------------------------------------------------------- */
/* Lista de fontes                                                                                */
/* ---------------------------------------------------------------------------------------------- */
typedef struct {
    DWORD pid;
    int tocando;
    WCHAR titulo[160];
    WCHAR exe[64];
} SomPcFonte;

typedef struct { DWORD pid, pai; WCHAR exe[64]; } SomPcProc;

typedef struct {
    SomPcFonte *v;
    int n, max;
    DWORD proprio;
} SomPcLista;

static SomPcProc *g_procs;
static int g_nprocs;

static int somPcProcIdx(DWORD pid) {
    for (int i = 0; i < g_nprocs; i++)
        if (g_procs[i].pid == pid) return i;
    return -1;
}

static void somPcLerProcessos(void) {
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    PROCESSENTRY32W pe;
    int cap = 512;
    g_nprocs = 0;
    g_procs = (SomPcProc *)HeapAlloc(GetProcessHeap(), 0, sizeof(SomPcProc) * cap);
    if (snap == INVALID_HANDLE_VALUE || g_procs == NULL) goto fim;
    pe.dwSize = sizeof(pe);
    for (BOOL ok = Process32FirstW(snap, &pe); ok; ok = Process32NextW(snap, &pe)) {
        if (g_nprocs == cap) {
            SomPcProc *maior = (SomPcProc *)HeapReAlloc(GetProcessHeap(), 0, g_procs, sizeof(SomPcProc) * cap * 2);
            if (maior == NULL) break;
            g_procs = maior;
            cap *= 2;
        }
        g_procs[g_nprocs].pid = pe.th32ProcessID;
        g_procs[g_nprocs].pai = pe.th32ParentProcessID;
        lstrcpynW(g_procs[g_nprocs].exe, pe.szExeFile, 64);
        g_nprocs++;
    }
fim:
    if (snap != INVALID_HANDLE_VALUE) CloseHandle(snap);
}

static SomPcFonte *somPcAchar(SomPcLista *l, DWORD pid) {
    for (int i = 0; i < l->n; i++)
        if (l->v[i].pid == pid) return &l->v[i];
    return NULL;
}

/* O LiteZapp e o que ele abriu não entram na lista. */
static int somPcEhProprio(SomPcLista *l, DWORD pid) {
    for (int salto = 0; salto < 16 && pid != 0; salto++) {
        if (pid == l->proprio) return 1;
        int i = somPcProcIdx(pid);
        if (i < 0) return 0;
        pid = g_procs[i].pai;
    }
    return 0;
}

static SomPcFonte *somPcNova(SomPcLista *l, DWORD pid) {
    if (l->n >= l->max) return NULL;
    SomPcFonte *f = &l->v[l->n++];
    ZeroMemory(f, sizeof(*f));
    f->pid = pid;
    int i = somPcProcIdx(pid);
    if (i >= 0) lstrcpynW(f->exe, g_procs[i].exe, 64);
    return f;
}

typedef HRESULT (WINAPI *SomPcDwmAttr)(HWND, DWORD, PVOID, DWORD);

static BOOL CALLBACK somPcJanela(HWND h, LPARAM lp) {
    SomPcLista *l = (SomPcLista *)lp;
    static SomPcDwmAttr dwmAttr;
    static int dwmTentou;
    WCHAR titulo[160];
    DWORD pid = 0, oculta = 0;
    if (!IsWindowVisible(h) || GetWindow(h, GW_OWNER) != NULL) return TRUE;
    if (GetWindowLongPtrW(h, GWL_EXSTYLE) & WS_EX_TOOLWINDOW) return TRUE;
    if (GetWindowTextW(h, titulo, 160) <= 0) return TRUE;
    if (!dwmTentou) {   /* janelas "fantasma" de aplicativos da Loja suspensos ficam visíveis, mas ocultas pelo DWM */
        HMODULE dwm = LoadLibraryExW(L"dwmapi.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
        dwmTentou = 1;
        if (dwm) dwmAttr = (SomPcDwmAttr)(void *)GetProcAddress(dwm, "DwmGetWindowAttribute");
    }
    if (dwmAttr && SUCCEEDED(dwmAttr(h, 14 /* DWMWA_CLOAKED */, &oculta, sizeof(oculta))) && oculta) return TRUE;
    GetWindowThreadProcessId(h, &pid);
    if (pid == 0 || somPcEhProprio(l, pid) || somPcAchar(l, pid)) return TRUE;
    SomPcFonte *f = somPcNova(l, pid);
    if (f) lstrcpynW(f->titulo, titulo, 160);
    return TRUE;
}

/* Marca quem está tocando: a janela do próprio processo ou do ancestral mais próximo que tem janela. */
static void somPcMarcarTocando(SomPcLista *l, DWORD pid) {
    if (pid == 0 || somPcEhProprio(l, pid)) return;
    DWORD p = pid;
    for (int salto = 0; salto < 8 && p != 0; salto++) {
        SomPcFonte *f = somPcAchar(l, p);
        if (f) { f->tocando = 1; return; }
        int i = somPcProcIdx(p);
        if (i < 0) break;
        p = g_procs[i].pai;
    }
    SomPcFonte *f = somPcNova(l, pid);   /* toca sem janela (ex.: player na bandeja) */
    if (f) f->tocando = 1;
}

static void somPcSessoesAtivas(SomPcLista *l) {
    IMMDeviceEnumerator *en = NULL;
    IMMDeviceCollection *saidas = NULL;
    UINT nSaidas = 0;
    if (FAILED(CoCreateInstance(&SOMPC_CLSID_Enumerador, NULL, CLSCTX_ALL, &SOMPC_IID_Enumerador, (void **)&en)))
        return;
    if (SUCCEEDED(en->lpVtbl->EnumAudioEndpoints(en, eRender, DEVICE_STATE_ACTIVE, &saidas)))
        saidas->lpVtbl->GetCount(saidas, &nSaidas);
    for (UINT s = 0; s < nSaidas; s++) {
        IMMDevice *dev = NULL;
        IAudioSessionManager2 *ger = NULL;
        IAudioSessionEnumerator *ses = NULL;
        int nSes = 0;
        if (FAILED(saidas->lpVtbl->Item(saidas, s, &dev))) continue;
        if (SUCCEEDED(dev->lpVtbl->Activate(dev, &SOMPC_IID_Sessoes2, CLSCTX_ALL, NULL, (void **)&ger)) &&
            SUCCEEDED(ger->lpVtbl->GetSessionEnumerator(ger, &ses))) {
            ses->lpVtbl->GetCount(ses, &nSes);
            for (int i = 0; i < nSes; i++) {
                IAudioSessionControl *c1 = NULL;
                IAudioSessionControl2 *c2 = NULL;
                AudioSessionState st;
                DWORD pid = 0;
                if (FAILED(ses->lpVtbl->GetSession(ses, i, &c1))) continue;
                if (SUCCEEDED(c1->lpVtbl->GetState(c1, &st)) && st == AudioSessionStateActive &&
                    SUCCEEDED(c1->lpVtbl->QueryInterface(c1, &SOMPC_IID_Sessao2, (void **)&c2))) {
                    if (SUCCEEDED(c2->lpVtbl->GetProcessId(c2, &pid))) somPcMarcarTocando(l, pid);
                    c2->lpVtbl->Release(c2);
                }
                c1->lpVtbl->Release(c1);
            }
            ses->lpVtbl->Release(ses);
        }
        if (ger) ger->lpVtbl->Release(ger);
        dev->lpVtbl->Release(dev);
    }
    if (saidas) saidas->lpVtbl->Release(saidas);
    en->lpVtbl->Release(en);
}

/* Preenche até `max` fontes (sem ordem). Devolve quantas. */
int sompc_listar(SomPcFonte *v, int max) {
    SomPcLista l = { v, 0, max, GetCurrentProcessId() };
    HRESULT co = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
    somPcLerProcessos();
    EnumWindows(somPcJanela, (LPARAM)&l);
    somPcSessoesAtivas(&l);
    if (g_procs) HeapFree(GetProcessHeap(), 0, g_procs);
    g_procs = NULL;
    g_nprocs = 0;
    if (SUCCEEDED(co)) CoUninitialize();
    return l.n;
}

/* Build do Windows (RtlGetVersion não sofre o manifesto de compatibilidade). O loopback por processo existe a
   partir do 20348; antes dele só o loopback comum. */
int sompc_build_windows(void) {
    typedef LONG (WINAPI *RtlGetVersionFn)(OSVERSIONINFOW *);
    OSVERSIONINFOW v;
    HMODULE nt = GetModuleHandleW(L"ntdll.dll");
    RtlGetVersionFn f = nt ? (RtlGetVersionFn)(void *)GetProcAddress(nt, "RtlGetVersion") : NULL;
    ZeroMemory(&v, sizeof(v));
    v.dwOSVersionInfoSize = sizeof(v);
    if (f == NULL || f(&v) != 0) return 0;
    return (int)v.dwBuildNumber;
}
