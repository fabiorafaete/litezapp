/* Decodes audio files and makes AAC ones with Media Foundation, and changes the speed without changing the pitch. */
#include "miniaudio.h"
#include <windows.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <mferror.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

/* Media Foundation sob demanda (sem import estático): o exe abre em Windows N/KN sem Media Feature Pack;
   lá só a decodificação via MF falha (mf_decode_file_to_pcm devolve -2). DLLs ficam carregadas até o fim. */
#define AUD_MF_FUNCOES(X) \
    X(mfplat, MFStartup) X(mfplat, MFShutdown) X(mfplat, MFCreateMediaType) X(mfrw, MFCreateSourceReaderFromURL) \
    X(mfrw, MFCreateSinkWriterFromURL) X(mfplat, MFCreateSample) X(mfplat, MFCreateMemoryBuffer)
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
#define MFCreateSinkWriterFromURL aud_MFCreateSinkWriterFromURL
#define MFCreateSample aud_MFCreateSample
#define MFCreateMemoryBuffer aud_MFCreateMemoryBuffer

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

static IMFMediaType* audioType(const GUID* format, ma_uint32 channels, ma_uint32 rate) {
    IMFMediaType* type = NULL;
    if (FAILED(MFCreateMediaType(&type))) return NULL;
    type->lpVtbl->SetGUID(type, &MF_MT_MAJOR_TYPE, &MFMediaType_Audio);
    type->lpVtbl->SetGUID(type, &MF_MT_SUBTYPE, format);
    type->lpVtbl->SetUINT32(type, &MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
    type->lpVtbl->SetUINT32(type, &MF_MT_AUDIO_NUM_CHANNELS, channels);
    type->lpVtbl->SetUINT32(type, &MF_MT_AUDIO_SAMPLES_PER_SECOND, rate);
    return type;
}

static HRESULT writeBlock(IMFSinkWriter* writer, DWORD stream, const BYTE* data, DWORD size, LONGLONG at, LONGLONG length) {
    IMFMediaBuffer* buffer = NULL;
    IMFSample* sample = NULL;
    BYTE* room = NULL;
    HRESULT hr = MFCreateMemoryBuffer(size, &buffer);
    if (SUCCEEDED(hr)) hr = buffer->lpVtbl->Lock(buffer, &room, NULL, NULL);
    if (SUCCEEDED(hr)) {
        memcpy(room, data, size);
        buffer->lpVtbl->Unlock(buffer);
        hr = buffer->lpVtbl->SetCurrentLength(buffer, size);
    }
    if (SUCCEEDED(hr)) hr = MFCreateSample(&sample);
    if (SUCCEEDED(hr)) hr = sample->lpVtbl->AddBuffer(sample, buffer);
    if (SUCCEEDED(hr)) hr = sample->lpVtbl->SetSampleTime(sample, at);
    if (SUCCEEDED(hr)) hr = sample->lpVtbl->SetSampleDuration(sample, length);
    if (SUCCEEDED(hr)) hr = writer->lpVtbl->WriteSample(writer, stream, sample);
    if (sample) sample->lpVtbl->Release(sample);
    if (buffer) buffer->lpVtbl->Release(buffer);
    return hr;
}

/* PCM s16 -> .m4a with AAC at 192 kbps, the most that the encoder of Windows does. 0 = ok. */
int mf_encode_aac(const wchar_t* pathW, const void* pcm, ma_uint64 frames, ma_uint32 channels, ma_uint32 rate) {
    if (!pathW || !pcm || !frames || channels < 1 || channels > 2 || (rate != 44100 && rate != 48000)) return -1;
    HRESULT com = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    HRESULT hr = MFStartup(MF_VERSION, MFSTARTUP_NOSOCKET);
    if (FAILED(hr)) {
        if (SUCCEEDED(com)) CoUninitialize();
        return -2;
    }
    IMFSinkWriter* writer = NULL;
    IMFMediaType* out = audioType(&MFAudioFormat_AAC, channels, rate);
    IMFMediaType* in = audioType(&MFAudioFormat_PCM, channels, rate);
    DWORD stream = 0;
    const DWORD frameSize = channels * 2;
    hr = out && in ? MFCreateSinkWriterFromURL(pathW, NULL, NULL, &writer) : E_OUTOFMEMORY;
    if (SUCCEEDED(hr)) {
        out->lpVtbl->SetUINT32(out, &MF_MT_AUDIO_AVG_BYTES_PER_SECOND, 24000);
        in->lpVtbl->SetUINT32(in, &MF_MT_AUDIO_BLOCK_ALIGNMENT, frameSize);
        in->lpVtbl->SetUINT32(in, &MF_MT_AUDIO_AVG_BYTES_PER_SECOND, rate * frameSize);
        hr = writer->lpVtbl->AddStream(writer, out, &stream);
    }
    if (SUCCEEDED(hr)) hr = writer->lpVtbl->SetInputMediaType(writer, stream, in, NULL);
    if (SUCCEEDED(hr)) hr = writer->lpVtbl->BeginWriting(writer);
    for (ma_uint64 at = 0; SUCCEEDED(hr) && at < frames; at += rate) {
        ma_uint64 count = frames - at < rate ? frames - at : rate;
        hr = writeBlock(writer, stream, (const BYTE*)pcm + at * frameSize, (DWORD)(count * frameSize),
                        (LONGLONG)(at * 10000000ULL / rate), (LONGLONG)(count * 10000000ULL / rate));
    }
    if (SUCCEEDED(hr)) hr = writer->lpVtbl->Finalize(writer);
    if (writer) writer->lpVtbl->Release(writer);
    if (in) in->lpVtbl->Release(in);
    if (out) out->lpVtbl->Release(out);
    MFShutdown();
    if (SUCCEEDED(com)) CoUninitialize();
    return SUCCEEDED(hr) ? 0 : -3;
}

void mf_free_pcm(void* p) {
    if (p) free(p);
}
