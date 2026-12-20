/* LiteZapp — câmera -> H.264 Annex-B (Media Foundation) e tubo de bytes que alimenta o libmpv.
 *
 * A câmera é lida pelo Source Reader em NV12 (o Source Reader nunca insere codificador, só decodificador e
 * conversor) e codificada por um MFT H.264: primeiro o de hardware (GPU: Intel/AMD/NVIDIA, assíncrono), e, sem
 * ele, o da Microsoft (software). Tudo roda na thread de quem chama cam_rodar, que só volta ao parar.
 *
 * O tubo é a ponte para o mpv (mpv_stream_cb_add_ro): escrita nunca bloqueia; com o leitor atrasado, descarta
 * até o próximo quadro-chave (sem fila acumulada). Usado pelo vídeo do outro lado e pela miniatura local. */
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#define COBJMACROS
#define INITGUID
#include <windows.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <mferror.h>
#include <mftransform.h>
#include <codecapi.h>
#include <icodecapi.h>
#include <stdint.h>
#include <string.h>

/* Media Foundation carregado sob demanda (1ª vez que a câmera é consultada/ligada), sem import estático: o exe
 * abre em Windows N/KN sem Media Feature Pack; lá MFStartup falha e a câmera fica só indisponível. As DLLs ficam
 * carregadas até o fim do processo (sem FreeLibrary: threads da câmera podem ainda estar nelas). */
#define LZ_MF_FUNCOES(X) \
    X(mfplat, MFStartup) X(mfplat, MFShutdown) X(mfplat, MFCreateAttributes) X(mfplat, MFCreateMediaType) \
    X(mfplat, MFCreateMemoryBuffer) X(mfplat, MFCreateSample) X(mfplat, MFTEnumEx) \
    X(mf, MFEnumDeviceSources) X(mfrw, MFCreateSourceReaderFromMediaSource)
#define LZ_MF_PTR(dll, f) static __typeof__(f) *lz_##f;
LZ_MF_FUNCOES(LZ_MF_PTR)

static INIT_ONCE lzMfUma = INIT_ONCE_STATIC_INIT;
static BOOL lzMfOk;

static BOOL CALLBACK lzMfCarregar(PINIT_ONCE uma, PVOID param, PVOID *ctx) {
    (void)uma; (void)param; (void)ctx;
    HMODULE mfplat = LoadLibraryExW(L"mfplat.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
    HMODULE mf = LoadLibraryExW(L"mf.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
    HMODULE mfrw = LoadLibraryExW(L"mfreadwrite.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
    BOOL ok = mfplat && mf && mfrw;
#define LZ_MF_SYM(dll, f) if (ok) ok = (lz_##f = (__typeof__(f) *)(void *)GetProcAddress(dll, #f)) != NULL;
    LZ_MF_FUNCOES(LZ_MF_SYM)
    if (!ok) {
        if (mfrw) FreeLibrary(mfrw);
        if (mf) FreeLibrary(mf);
        if (mfplat) FreeLibrary(mfplat);
    }
    lzMfOk = ok;
    return TRUE;
}

static HRESULT lzMFStartup(ULONG versao, DWORD flags) {
    InitOnceExecuteOnce(&lzMfUma, lzMfCarregar, NULL, NULL);
    return lzMfOk ? lz_MFStartup(versao, flags) : HRESULT_FROM_WIN32(ERROR_MOD_NOT_FOUND);
}

/* Todo uso abaixo passa por MFStartup antes, então os ponteiros já estão prontos. */
#define MFStartup lzMFStartup
#define MFShutdown lz_MFShutdown
#define MFCreateAttributes lz_MFCreateAttributes
#define MFCreateMediaType lz_MFCreateMediaType
#define MFCreateMemoryBuffer lz_MFCreateMemoryBuffer
#define MFCreateSample lz_MFCreateSample
#define MFTEnumEx lz_MFTEnumEx
#define MFEnumDeviceSources lz_MFEnumDeviceSources
#define MFCreateSourceReaderFromMediaSource lz_MFCreateSourceReaderFromMediaSource

DEFINE_GUID(LZ_CLSID_MSH264Enc, 0x6ca50344, 0x051a, 0x4ded, 0x97, 0x79, 0xa4, 0x33, 0x05, 0x16, 0x5e, 0x35);
#define LZ_GUID(nome, ...) static const GUID nome = { __VA_ARGS__ }
#define LZ_G(l, w1, w2, b1, b2, b3, b4, b5, b6, b7, b8) l, w1, w2, { b1, b2, b3, b4, b5, b6, b7, b8 }
#define LZ_X(m) LZ_G(m)
LZ_GUID(LZ_BaixaLatencia, LZ_X(STATIC_CODECAPI_AVLowLatencyMode));
LZ_GUID(LZ_ModoTaxa, LZ_X(STATIC_CODECAPI_AVEncCommonRateControlMode));
LZ_GUID(LZ_TaxaMedia, LZ_X(STATIC_CODECAPI_AVEncCommonMeanBitRate));
LZ_GUID(LZ_Gop, LZ_X(STATIC_CODECAPI_AVEncMPVGOPSize));
LZ_GUID(LZ_ForcarChave, LZ_X(STATIC_CODECAPI_AVEncVideoForceKeyFrame));

/* MFGetAttributeSize/MFSetAttributeSize/Ratio são só C++ no mfapi.h. */
static HRESULT parSet(IMFAttributes *a, REFGUID g, UINT32 alto, UINT32 baixo) {
    return IMFAttributes_SetUINT64(a, g, ((UINT64)alto << 32) | baixo);
}
static void parGet(IMFAttributes *a, REFGUID g, UINT32 *alto, UINT32 *baixo) {
    UINT64 v;
    if (SUCCEEDED(IMFAttributes_GetUINT64(a, g, &v))) { *alto = (UINT32)(v >> 32); *baixo = (UINT32)v; }
}

#define SAIDA_BUF_MAX (2u * 1024u * 1024u)

typedef void (*cam_quadro_fn)(void *usuario, const unsigned char *au, int len, int idr);

enum { CAM_OK = 0, CAM_SEM_CAMERA = 1, CAM_OCUPADA = 2, CAM_SEM_CODIFICADOR = 3, CAM_FALHA = 4 };

typedef struct Cam {
    volatile LONG parar;
    volatile LONG pedirIdr;
    int largura, altura, fps, kbps;
    unsigned char *seqHeader;
    UINT32 seqHeaderLen;
    unsigned char *saida;
} Cam;

/* ------------------------------------------------------------------------------------------------ */
static int nalTipos(const unsigned char *p, int n, int *temSps) {
    int idr = 0;
    *temSps = 0;
    for (int i = 0; i + 3 < n; i++) {
        if (p[i] || p[i + 1]) continue;
        int j = i + 2;
        if (p[j] == 0) j++;
        if (j + 1 >= n || p[j] != 1) continue;
        int t = p[j + 1] & 0x1f;
        if (t == 5) idr = 1;
        if (t == 7) *temSps = 1;
        i = j;
    }
    return idr;
}

static int ehAnnexB(const unsigned char *p, int n) {
    return n >= 4 && p[0] == 0 && p[1] == 0 && (p[2] == 1 || (p[2] == 0 && p[3] == 1));
}

/* Prefixos de 4 bytes (AVCC) -> start codes, no próprio buffer. */
static void avccParaAnnexB(unsigned char *p, int n) {
    int i = 0;
    while (i + 4 <= n) {
        uint32_t t = ((uint32_t)p[i] << 24) | ((uint32_t)p[i + 1] << 16) | ((uint32_t)p[i + 2] << 8) | p[i + 3];
        p[i] = 0; p[i + 1] = 0; p[i + 2] = 0; p[i + 3] = 1;
        if (t == 0 || t > (uint32_t)(n - i - 4)) break;
        i += 4 + (int)t;
    }
}

/* ------------------------------------------------------------------------------------------------ */
int cam_existe(void) {
    IMFAttributes *at = NULL;
    IMFActivate **dev = NULL;
    UINT32 n = 0;
    HRESULT co = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    if (FAILED(MFStartup(MF_VERSION, MFSTARTUP_LITE))) goto fim;
    if (SUCCEEDED(MFCreateAttributes(&at, 1)) &&
        SUCCEEDED(IMFAttributes_SetGUID(at, &MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE, &MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_GUID)) &&
        SUCCEEDED(MFEnumDeviceSources(at, &dev, &n))) {
        for (UINT32 i = 0; i < n; i++) IMFActivate_Release(dev[i]);
        CoTaskMemFree(dev);
    }
    if (at) IMFAttributes_Release(at);
    MFShutdown();
fim:
    if (SUCCEEDED(co)) CoUninitialize();
    return (int)n;
}

static HRESULT criarCodificador(BOOL hardware, IMFTransform **mft, BOOL *assincrono);

int cam_tem_gpu(void) {
    static volatile LONG cache = -1;
    LONG atual = InterlockedCompareExchange(&cache, -1, -1);
    if (atual >= 0) return (int)atual;
    IMFTransform *mft = NULL;
    BOOL assincrono = FALSE;
    int tem = 0;
    HRESULT co = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    if (SUCCEEDED(MFStartup(MF_VERSION, MFSTARTUP_LITE))) {
        if (SUCCEEDED(criarCodificador(TRUE, &mft, &assincrono)) && mft) {
            tem = 1;
            IMFTransform_Release(mft);
        }
        MFShutdown();
    }
    if (SUCCEEDED(co)) CoUninitialize();
    InterlockedExchange(&cache, (LONG)tem);
    return tem;
}

Cam *cam_criar(int fps, int kbps) {
    Cam *c = (Cam *)HeapAlloc(GetProcessHeap(), HEAP_ZERO_MEMORY, sizeof(Cam));
    if (!c) return NULL;
    c->fps = fps > 0 ? fps : 30;
    c->kbps = kbps > 0 ? kbps : 1200;
    return c;
}

void cam_parar(Cam *c) { if (c) InterlockedExchange(&c->parar, 1); }
void cam_pedir_idr(Cam *c) { if (c) InterlockedExchange(&c->pedirIdr, 1); }
int cam_largura(Cam *c) { return c ? c->largura : 0; }
int cam_altura(Cam *c) { return c ? c->altura : 0; }

void cam_destruir(Cam *c) {
    if (!c) return;
    if (c->seqHeader) CoTaskMemFree(c->seqHeader);
    if (c->saida) HeapFree(GetProcessHeap(), 0, c->saida);
    HeapFree(GetProcessHeap(), 0, c);
}

/* ------------------------------------------------------------------------------------------------ */
static HRESULT configurarLeitor(Cam *c, IMFSourceReader *leitor);

/* Câmeras na ordem do Windows (a integrada costuma vir primeiro); ocupada ou com defeito, tenta a próxima. */
static HRESULT abrirLeitor(Cam *c, IMFSourceReader **leitor) {
    IMFAttributes *at = NULL, *ra = NULL;
    IMFActivate **dev = NULL;
    UINT32 n = 0;
    *leitor = NULL;
    HRESULT hr = MFCreateAttributes(&at, 1);
    if (SUCCEEDED(hr)) hr = IMFAttributes_SetGUID(at, &MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE, &MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_GUID);
    if (SUCCEEDED(hr)) hr = MFEnumDeviceSources(at, &dev, &n);
    if (SUCCEEDED(hr) && n == 0) hr = MF_E_NOT_FOUND;
    if (SUCCEEDED(hr)) hr = MFCreateAttributes(&ra, 3);
    if (SUCCEEDED(hr)) {
        IMFAttributes_SetUINT32(ra, &MF_SOURCE_READER_ENABLE_ADVANCED_VIDEO_PROCESSING, TRUE);
        IMFAttributes_SetUINT32(ra, &MF_READWRITE_ENABLE_HARDWARE_TRANSFORMS, TRUE);
        IMFAttributes_SetUINT32(ra, &MF_LOW_LATENCY, TRUE);
        hr = E_FAIL;
        for (UINT32 i = 0; i < n && !*leitor && !c->parar; i++) {
            IMFMediaSource *fonte = NULL;
            hr = IMFActivate_ActivateObject(dev[i], &IID_IMFMediaSource, (void **)&fonte);
            if (SUCCEEDED(hr)) hr = MFCreateSourceReaderFromMediaSource(fonte, ra, leitor);
            if (SUCCEEDED(hr)) hr = configurarLeitor(c, *leitor);
            if (FAILED(hr)) {
                if (*leitor) { IMFSourceReader_Release(*leitor); *leitor = NULL; }
                if (fonte) IMFMediaSource_Shutdown(fonte);
            }
            if (fonte) IMFMediaSource_Release(fonte);
        }
    }
    for (UINT32 i = 0; i < n; i++) IMFActivate_Release(dev[i]);
    if (dev) CoTaskMemFree(dev);
    if (ra) IMFAttributes_Release(ra);
    if (at) IMFAttributes_Release(at);
    return hr;
}

/* Tamanho nativo limitado a 720p (mantendo a proporção) e saída NV12 do Source Reader. */
static HRESULT configurarLeitor(Cam *c, IMFSourceReader *leitor) {
    IMFMediaType *nativo = NULL, *tipo = NULL;
    UINT32 w = 640, h = 480;
    DWORD fluxo = (DWORD)MF_SOURCE_READER_FIRST_VIDEO_STREAM;
    if (SUCCEEDED(IMFSourceReader_GetNativeMediaType(leitor, fluxo, (DWORD)-1, &nativo)) ||
        SUCCEEDED(IMFSourceReader_GetCurrentMediaType(leitor, fluxo, &nativo))) {
        parGet((IMFAttributes *)nativo, &MF_MT_FRAME_SIZE, &w, &h);
        IMFMediaType_Release(nativo);
    }
    if (h > 720) { w = (UINT32)((uint64_t)w * 720 / h); h = 720; }
    c->largura = (int)(w & ~15u);
    c->altura = (int)(h & ~1u);
    if (c->largura <= 0 || c->altura <= 0) { c->largura = 640; c->altura = 480; }

    HRESULT hr = MFCreateMediaType(&tipo);
    if (SUCCEEDED(hr)) hr = IMFMediaType_SetGUID(tipo, &MF_MT_MAJOR_TYPE, &MFMediaType_Video);
    if (SUCCEEDED(hr)) hr = IMFMediaType_SetGUID(tipo, &MF_MT_SUBTYPE, &MFVideoFormat_NV12);
    if (SUCCEEDED(hr)) hr = parSet((IMFAttributes *)tipo, &MF_MT_FRAME_SIZE, (UINT32)c->largura, (UINT32)c->altura);
    if (SUCCEEDED(hr)) hr = parSet((IMFAttributes *)tipo, &MF_MT_FRAME_RATE, (UINT32)c->fps, 1);
    if (SUCCEEDED(hr)) hr = IMFSourceReader_SetCurrentMediaType(leitor, fluxo, NULL, tipo);
    if (tipo) IMFMediaType_Release(tipo);
    if (SUCCEEDED(hr)) {
        IMFSourceReader_SetStreamSelection(leitor, (DWORD)MF_SOURCE_READER_ALL_STREAMS, FALSE);
        IMFSourceReader_SetStreamSelection(leitor, fluxo, TRUE);
    }
    return hr;
}

static void codecUint(ICodecAPI *api, const GUID *g, ULONG v) {
    VARIANT var;
    VariantInit(&var);
    var.vt = VT_UI4;
    var.ulVal = v;
    ICodecAPI_SetValue(api, g, &var);
}

static void codecBool(ICodecAPI *api, const GUID *g) {
    VARIANT var;
    VariantInit(&var);
    var.vt = VT_BOOL;
    var.boolVal = VARIANT_TRUE;
    ICodecAPI_SetValue(api, g, &var);
}

static HRESULT criarCodificador(BOOL hardware, IMFTransform **mft, BOOL *assincrono) {
    MFT_REGISTER_TYPE_INFO ent = { MFMediaType_Video, MFVideoFormat_NV12 };
    MFT_REGISTER_TYPE_INFO sai = { MFMediaType_Video, MFVideoFormat_H264 };
    IMFActivate **ativ = NULL;
    UINT32 n = 0;
    *assincrono = FALSE;
    *mft = NULL;
    if (!hardware) return CoCreateInstance(&LZ_CLSID_MSH264Enc, NULL, CLSCTX_INPROC_SERVER, &IID_IMFTransform, (void **)mft);
    if (SUCCEEDED(MFTEnumEx(MFT_CATEGORY_VIDEO_ENCODER, MFT_ENUM_FLAG_HARDWARE | MFT_ENUM_FLAG_SORTANDFILTER,
                            &ent, &sai, &ativ, &n))) {
        for (UINT32 i = 0; i < n; i++) {
            if (!*mft && SUCCEEDED(IMFActivate_ActivateObject(ativ[i], &IID_IMFTransform, (void **)mft))) {
                IMFAttributes *at = NULL;
                if (SUCCEEDED(IMFTransform_GetAttributes(*mft, &at))) {
                    UINT32 asy = 0;
                    if (SUCCEEDED(IMFAttributes_GetUINT32(at, &MF_TRANSFORM_ASYNC, &asy)) && asy) {
                        IMFAttributes_SetUINT32(at, &MF_TRANSFORM_ASYNC_UNLOCK, TRUE);
                        *assincrono = TRUE;
                    }
                    IMFAttributes_Release(at);
                }
            }
            IMFActivate_Release(ativ[i]);
        }
        CoTaskMemFree(ativ);
    }
    return *mft ? S_OK : MF_E_NOT_FOUND;
}

static HRESULT configurarCodificador(Cam *c, IMFTransform *mft) {
    IMFMediaType *sai = NULL, *ent = NULL, *atual = NULL;
    ICodecAPI *api = NULL;
    if (SUCCEEDED(IMFTransform_QueryInterface(mft, &IID_ICodecAPI, (void **)&api))) {
        codecBool(api, &LZ_BaixaLatencia);
        codecUint(api, &LZ_ModoTaxa, eAVEncCommonRateControlMode_CBR);
        codecUint(api, &LZ_TaxaMedia, (ULONG)c->kbps * 1000u);
        codecUint(api, &LZ_Gop, (ULONG)c->fps * 2u);
        ICodecAPI_Release(api);
    }
    HRESULT hr = MFCreateMediaType(&sai);
    if (SUCCEEDED(hr)) hr = IMFMediaType_SetGUID(sai, &MF_MT_MAJOR_TYPE, &MFMediaType_Video);
    if (SUCCEEDED(hr)) hr = IMFMediaType_SetGUID(sai, &MF_MT_SUBTYPE, &MFVideoFormat_H264);
    if (SUCCEEDED(hr)) hr = IMFMediaType_SetUINT32(sai, &MF_MT_AVG_BITRATE, (UINT32)c->kbps * 1000u);
    if (SUCCEEDED(hr)) hr = IMFMediaType_SetUINT32(sai, &MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
    if (SUCCEEDED(hr)) hr = IMFMediaType_SetUINT32(sai, &MF_MT_MPEG2_PROFILE, eAVEncH264VProfile_Base);
    if (SUCCEEDED(hr)) hr = parSet((IMFAttributes *)sai, &MF_MT_FRAME_SIZE, (UINT32)c->largura, (UINT32)c->altura);
    if (SUCCEEDED(hr)) hr = parSet((IMFAttributes *)sai, &MF_MT_FRAME_RATE, (UINT32)c->fps, 1);
    if (SUCCEEDED(hr)) hr = parSet((IMFAttributes *)sai, &MF_MT_PIXEL_ASPECT_RATIO, 1, 1);
    if (SUCCEEDED(hr)) hr = IMFTransform_SetOutputType(mft, 0, sai, 0);

    if (SUCCEEDED(hr)) hr = MFCreateMediaType(&ent);
    if (SUCCEEDED(hr)) hr = IMFMediaType_SetGUID(ent, &MF_MT_MAJOR_TYPE, &MFMediaType_Video);
    if (SUCCEEDED(hr)) hr = IMFMediaType_SetGUID(ent, &MF_MT_SUBTYPE, &MFVideoFormat_NV12);
    if (SUCCEEDED(hr)) hr = IMFMediaType_SetUINT32(ent, &MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
    if (SUCCEEDED(hr)) hr = parSet((IMFAttributes *)ent, &MF_MT_FRAME_SIZE, (UINT32)c->largura, (UINT32)c->altura);
    if (SUCCEEDED(hr)) hr = parSet((IMFAttributes *)ent, &MF_MT_FRAME_RATE, (UINT32)c->fps, 1);
    if (SUCCEEDED(hr)) hr = parSet((IMFAttributes *)ent, &MF_MT_PIXEL_ASPECT_RATIO, 1, 1);
    if (SUCCEEDED(hr)) hr = IMFTransform_SetInputType(mft, 0, ent, 0);

    if (SUCCEEDED(hr) && SUCCEEDED(IMFTransform_GetOutputCurrentType(mft, 0, &atual))) {
        IMFMediaType_GetAllocatedBlob(atual, &MF_MT_MPEG_SEQUENCE_HEADER, &c->seqHeader, &c->seqHeaderLen);
        IMFMediaType_Release(atual);
    }
    if (sai) IMFMediaType_Release(sai);
    if (ent) IMFMediaType_Release(ent);
    if (SUCCEEDED(hr)) {
        IMFTransform_ProcessMessage(mft, MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0);
        IMFTransform_ProcessMessage(mft, MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0);
    }
    return hr;
}

static void forcarIdr(Cam *c, IMFTransform *mft) {
    ICodecAPI *api = NULL;
    if (!InterlockedExchange(&c->pedirIdr, 0)) return;
    if (SUCCEEDED(IMFTransform_QueryInterface(mft, &IID_ICodecAPI, (void **)&api))) {
        codecUint(api, &LZ_ForcarChave, 1);
        ICodecAPI_Release(api);
    }
}

/* Entrega uma amostra codificada: Annex-B garantido e SPS/PPS antes de cada IDR. */
static void entregar(Cam *c, IMFSample *amostra, cam_quadro_fn cb, void *usuario) {
    IMFMediaBuffer *buf = NULL;
    BYTE *p = NULL;
    DWORD n = 0;
    if (FAILED(IMFSample_ConvertToContiguousBuffer(amostra, &buf))) return;
    if (SUCCEEDED(IMFMediaBuffer_Lock(buf, &p, NULL, &n)) && n > 0) {
        UINT32 pre = 0;
        if (!ehAnnexB(p, (int)n)) avccParaAnnexB(p, (int)n);
        int temSps = 0;
        int idr = nalTipos(p, (int)n, &temSps);
        if (idr && !temSps && c->seqHeader && ehAnnexB(c->seqHeader, (int)c->seqHeaderLen)) pre = c->seqHeaderLen;
        if (pre == 0) {
            cb(usuario, p, (int)n, idr);
        } else if (pre + n <= SAIDA_BUF_MAX) {
            if (!c->saida) c->saida = (unsigned char *)HeapAlloc(GetProcessHeap(), 0, SAIDA_BUF_MAX);
            if (c->saida) {
                memcpy(c->saida, c->seqHeader, pre);
                memcpy(c->saida + pre, p, n);
                cb(usuario, c->saida, (int)(pre + n), idr);
            }
        }
        IMFMediaBuffer_Unlock(buf);
    }
    IMFMediaBuffer_Release(buf);
}

/* Uma saída do codificador. S_OK = entregou; MF_E_TRANSFORM_NEED_MORE_INPUT = nada pronto. */
static HRESULT puxarSaida(Cam *c, IMFTransform *mft, cam_quadro_fn cb, void *usuario) {
    MFT_OUTPUT_STREAM_INFO info;
    MFT_OUTPUT_DATA_BUFFER od;
    IMFSample *propria = NULL;
    IMFMediaBuffer *mb = NULL;
    DWORD st = 0;
    memset(&info, 0, sizeof info);
    memset(&od, 0, sizeof od);
    HRESULT hr = IMFTransform_GetOutputStreamInfo(mft, 0, &info);
    if (FAILED(hr)) return hr;
    if (!(info.dwFlags & (MFT_OUTPUT_STREAM_PROVIDES_SAMPLES | MFT_OUTPUT_STREAM_CAN_PROVIDE_SAMPLES))) {
        DWORD tam = info.cbSize ? info.cbSize : (DWORD)(c->largura * c->altura * 3 / 2);
        if (FAILED(MFCreateSample(&propria)) || FAILED(MFCreateMemoryBuffer(tam, &mb))) {
            if (propria) IMFSample_Release(propria);
            return E_OUTOFMEMORY;
        }
        IMFSample_AddBuffer(propria, mb);
        IMFMediaBuffer_Release(mb);
        od.pSample = propria;
    }
    hr = IMFTransform_ProcessOutput(mft, 0, 1, &od, &st);
    if (hr == MF_E_TRANSFORM_STREAM_CHANGE) {
        IMFMediaType *t = NULL;
        if (SUCCEEDED(IMFTransform_GetOutputAvailableType(mft, 0, 0, &t))) {
            IMFTransform_SetOutputType(mft, 0, t, 0);
            IMFMediaType_Release(t);
        }
    } else if (SUCCEEDED(hr) && od.pSample) {
        entregar(c, od.pSample, cb, usuario);
    }
    if (od.pEvents) IMFCollection_Release(od.pEvents);
    if (od.pSample) IMFSample_Release(od.pSample);
    return hr;
}

static double agoraMs(void) {
    static LARGE_INTEGER freq;
    LARGE_INTEGER t;
    if (!freq.QuadPart) QueryPerformanceFrequency(&freq);
    QueryPerformanceCounter(&t);
    return (double)t.QuadPart * 1000.0 / (double)freq.QuadPart;
}

/* Próximo quadro da câmera. Atrasado (o último quadro levou mais que o intervalo entre quadros), descarta os
 * que já estavam parados na fila (leitura instantânea) e entrega o mais recente. */
static HRESULT lerQuadro(Cam *c, IMFSourceReader *leitor, BOOL atrasado, IMFSample **amostra) {
    DWORD fl = 0;
    LONGLONG ts = 0;
    int descartes = 0;
    *amostra = NULL;
    while (!c->parar) {
        double ini = agoraMs();
        HRESULT hr = IMFSourceReader_ReadSample(leitor, (DWORD)MF_SOURCE_READER_FIRST_VIDEO_STREAM, 0, NULL, &fl, &ts, amostra);
        if (FAILED(hr)) return hr;
        if (fl & (MF_SOURCE_READERF_ENDOFSTREAM | MF_SOURCE_READERF_ERROR)) return MF_E_END_OF_STREAM;
        if (!*amostra) continue;
        if (atrasado && descartes < 4 && agoraMs() - ini < 3.0) {
            IMFSample_Release(*amostra);
            *amostra = NULL;
            descartes++;
            continue;
        }
        return S_OK;
    }
    return MF_E_END_OF_STREAM;
}

static HRESULT alimentar(Cam *c, IMFSourceReader *leitor, IMFTransform *mft, LONGLONG *pts, double *ultimo) {
    IMFSample *a = NULL;
    double intervalo = 1000.0 / c->fps;
    BOOL atrasado = *ultimo > 0 && agoraMs() - *ultimo > intervalo * 1.5;
    HRESULT hr = lerQuadro(c, leitor, atrasado, &a);
    *ultimo = agoraMs();
    if (FAILED(hr) || !a) return FAILED(hr) ? hr : MF_E_END_OF_STREAM;
    LONGLONG dur = 10000000LL / c->fps;
    IMFSample_SetSampleTime(a, *pts);
    IMFSample_SetSampleDuration(a, dur);
    *pts += dur;
    forcarIdr(c, mft);
    hr = IMFTransform_ProcessInput(mft, 0, a, 0);
    IMFSample_Release(a);
    return hr;
}

int cam_rodar(Cam *c, cam_quadro_fn cb, void *usuario) {
    IMFSourceReader *leitor = NULL;
    IMFTransform *mft = NULL;
    IMFMediaEventGenerator *gerador = NULL;
    BOOL assincrono = FALSE;
    LONGLONG pts = 0;
    double ultimo = 0;
    int ret = CAM_OK;
    HRESULT co = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    if (FAILED(MFStartup(MF_VERSION, MFSTARTUP_LITE))) { ret = CAM_FALHA; goto sair; }

    HRESULT hr = abrirLeitor(c, &leitor);
    if (hr == MF_E_NOT_FOUND) { ret = CAM_SEM_CAMERA; goto fim; }
    if (FAILED(hr) || !leitor) { ret = CAM_OCUPADA; goto fim; }
    for (int hw = 1; hw >= 0 && !mft; hw--) {
        if (FAILED(criarCodificador(hw, &mft, &assincrono))) continue;
        if (!hw) {
            /* LiteZapp (QL7): fallback para codificação por software sem GPU dedicada -> 15 fps e 600 kbps. */
            if (c->fps > 15) c->fps = 15;
            if (c->kbps > 600) c->kbps = 600;
        }
        if (FAILED(configurarCodificador(c, mft))) {
            IMFTransform_Release(mft);
            mft = NULL;
            if (c->seqHeader) { CoTaskMemFree(c->seqHeader); c->seqHeader = NULL; c->seqHeaderLen = 0; }
        }
    }
    if (!mft) { ret = CAM_SEM_CODIFICADOR; goto fim; }
    InterlockedExchange(&c->pedirIdr, 1);

    if (assincrono) {
        if (FAILED(IMFTransform_QueryInterface(mft, &IID_IMFMediaEventGenerator, (void **)&gerador))) {
            ret = CAM_SEM_CODIFICADOR;
            goto fim;
        }
        while (!c->parar) {
            IMFMediaEvent *ev = NULL;
            MediaEventType tipo = 0;
            if (FAILED(IMFMediaEventGenerator_GetEvent(gerador, 0, &ev))) { ret = CAM_FALHA; break; }
            IMFMediaEvent_GetType(ev, &tipo);
            IMFMediaEvent_Release(ev);
            if (tipo == METransformNeedInput) {
                hr = alimentar(c, leitor, mft, &pts, &ultimo);
                if (FAILED(hr) && !c->parar) { ret = CAM_FALHA; break; }
            } else if (tipo == METransformHaveOutput) {
                puxarSaida(c, mft, cb, usuario);
            }
        }
    } else {
        while (!c->parar) {
            hr = alimentar(c, leitor, mft, &pts, &ultimo);
            if (FAILED(hr) && hr != MF_E_NOTACCEPTING) {
                if (!c->parar) ret = CAM_FALHA;
                break;
            }
            while (!c->parar && puxarSaida(c, mft, cb, usuario) == S_OK) {}
        }
    }
    IMFTransform_ProcessMessage(mft, MFT_MESSAGE_NOTIFY_END_OF_STREAM, 0);
    IMFTransform_ProcessMessage(mft, MFT_MESSAGE_COMMAND_FLUSH, 0);

fim:
    if (gerador) IMFMediaEventGenerator_Release(gerador);
    if (mft) IMFTransform_Release(mft);
    if (leitor) IMFSourceReader_Release(leitor);
    MFShutdown();
sair:
    if (SUCCEEDED(co)) CoUninitialize();
    return ret;
}

/* ================================================================================================ */
/* Tubo de bytes para o mpv                                                                          */
/* ================================================================================================ */
typedef struct Tubo {
    CRITICAL_SECTION cs;
    CONDITION_VARIABLE cv;
    unsigned char *buf;
    size_t cap, ini, tam;
    int fechado;
    int aguardaIdr;
} Tubo;

typedef int64_t (*mpv_read_fn)(void *, char *, uint64_t);
typedef int64_t (*mpv_seek_fn)(void *, int64_t);
typedef int64_t (*mpv_size_fn)(void *);
typedef void (*mpv_close_fn)(void *);
typedef void (*mpv_cancel_fn)(void *);
typedef struct {
    void *cookie;
    mpv_read_fn read_fn;
    mpv_seek_fn seek_fn;
    mpv_size_fn size_fn;
    mpv_close_fn close_fn;
    mpv_cancel_fn cancel_fn;
} LzMpvStreamCbInfo;

Tubo *tubo_criar(int cap) {
    Tubo *t = (Tubo *)HeapAlloc(GetProcessHeap(), HEAP_ZERO_MEMORY, sizeof(Tubo));
    if (!t) return NULL;
    t->buf = (unsigned char *)HeapAlloc(GetProcessHeap(), 0, (size_t)cap);
    if (!t->buf) { HeapFree(GetProcessHeap(), 0, t); return NULL; }
    t->cap = (size_t)cap;
    t->aguardaIdr = 1;
    InitializeCriticalSection(&t->cs);
    InitializeConditionVariable(&t->cv);
    return t;
}

/* Devolve 1 se o quadro foi descartado e o tubo espera um quadro-chave; 0 se entrou (ou o tubo está fechado). */
int tubo_escrever(Tubo *t, const unsigned char *d, int n, int idr) {
    int falta = 0;
    if (!t || !d || n <= 0) return 0;
    if (idr < 0) { int sps; idr = nalTipos(d, n, &sps) || sps; }
    EnterCriticalSection(&t->cs);
    if (!t->fechado) {
        if (idr) { t->ini = 0; t->tam = 0; t->aguardaIdr = 0; }
        if (!t->aguardaIdr) {
            if (t->ini + t->tam + (size_t)n > t->cap && t->ini > 0) {
                memmove(t->buf, t->buf + t->ini, t->tam);
                t->ini = 0;
            }
            if (t->tam + (size_t)n <= t->cap) {
                memcpy(t->buf + t->ini + t->tam, d, (size_t)n);
                t->tam += (size_t)n;
                WakeConditionVariable(&t->cv);
            } else {
                t->aguardaIdr = 1;
            }
        }
        falta = t->aguardaIdr;
    }
    LeaveCriticalSection(&t->cs);
    return falta;
}

void tubo_fechar(Tubo *t) {
    if (!t) return;
    EnterCriticalSection(&t->cs);
    t->fechado = 1;
    WakeAllConditionVariable(&t->cv);
    LeaveCriticalSection(&t->cs);
}

void tubo_reabrir(Tubo *t) {
    if (!t) return;
    EnterCriticalSection(&t->cs);
    t->fechado = 0;
    t->ini = t->tam = 0;
    t->aguardaIdr = 1;
    LeaveCriticalSection(&t->cs);
}

static int64_t tuboLer(void *cookie, char *dst, uint64_t n) {
    Tubo *t = (Tubo *)cookie;
    int64_t r = 0;
    EnterCriticalSection(&t->cs);
    while (!t->fechado && t->tam == 0) SleepConditionVariableCS(&t->cv, &t->cs, INFINITE);
    if (t->tam > 0) {
        size_t k = t->tam < n ? t->tam : (size_t)n;
        memcpy(dst, t->buf + t->ini, k);
        t->ini += k;
        t->tam -= k;
        if (t->tam == 0) t->ini = 0;
        r = (int64_t)k;
    }
    LeaveCriticalSection(&t->cs);
    return r;
}

static void tuboNada(void *cookie) { (void)cookie; }

static void tuboCancelar(void *cookie) { tubo_fechar((Tubo *)cookie); }

/* open_fn do mpv_stream_cb_add_ro: o user_data é o Tubo. */
int tubo_abrir_mpv(void *usuario, char *uri, void *info) {
    (void)uri;
    LzMpvStreamCbInfo *i = (LzMpvStreamCbInfo *)info;
    i->cookie = usuario;
    i->read_fn = tuboLer;
    i->seek_fn = NULL;
    i->size_fn = NULL;
    i->close_fn = tuboNada;
    i->cancel_fn = tuboCancelar;
    return 0;
}
