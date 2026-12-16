/* LiteZapp: anel SPSC (um produtor, um consumidor) de amostras s16, sem lock.
 *
 * Usado entre a thread de áudio da miniaudio (C puro, tempo real) e as goroutines do Go:
 *   - entrada (microfone): produtor = callback de captura; consumidor = ReadFrame (Go).
 *   - saída (alto-falante): produtor = WriteFrame (Go); consumidor = callback de reprodução.
 * Só o produtor move `cabeca` e só o consumidor move `cauda`, com acquire/release. A capacidade é potência de 2. */
#ifndef LZ_ANEL_H
#define LZ_ANEL_H

#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct LzAnel {
    int16_t *buf;
    uint32_t cap;      /* potência de 2 */
    uint32_t mascara;  /* cap - 1 */
    _Atomic uint32_t cabeca; /* total escrito (produtor) */
    _Atomic uint32_t cauda;  /* total lido (consumidor) */
} LzAnel;

static inline int lz_anel_iniciar(LzAnel *a, uint32_t capMin) {
    uint32_t cap = 1;
    while (cap < capMin) cap <<= 1;
    a->buf = (int16_t *)calloc(cap, sizeof(int16_t));
    if (!a->buf) return 0;
    a->cap = cap;
    a->mascara = cap - 1;
    atomic_init(&a->cabeca, 0);
    atomic_init(&a->cauda, 0);
    return 1;
}

static inline void lz_anel_liberar(LzAnel *a) {
    free(a->buf);
    a->buf = NULL;
}

/* Amostras esperando leitura (qualquer lado pode consultar). */
static inline uint32_t lz_anel_disponivel(LzAnel *a) {
    uint32_t h = atomic_load_explicit(&a->cabeca, memory_order_acquire);
    uint32_t t = atomic_load_explicit(&a->cauda, memory_order_acquire);
    return h - t;
}

/* Produtor: copia até n amostras; o que não couber é descartado. Devolve quantas entraram. */
static inline uint32_t lz_anel_escrever(LzAnel *a, const int16_t *src, uint32_t n) {
    uint32_t h = atomic_load_explicit(&a->cabeca, memory_order_relaxed);
    uint32_t t = atomic_load_explicit(&a->cauda, memory_order_acquire);
    uint32_t livre = a->cap - (h - t);
    uint32_t k = n < livre ? n : livre;
    uint32_t ini = h & a->mascara;
    uint32_t ate = a->cap - ini;
    if (k <= ate) {
        memcpy(a->buf + ini, src, (size_t)k * sizeof(int16_t));
    } else {
        memcpy(a->buf + ini, src, (size_t)ate * sizeof(int16_t));
        memcpy(a->buf, src + ate, (size_t)(k - ate) * sizeof(int16_t));
    }
    atomic_store_explicit(&a->cabeca, h + k, memory_order_release);
    return k;
}

/* Consumidor: copia até n amostras para dst. Devolve quantas foram lidas. */
static inline uint32_t lz_anel_ler(LzAnel *a, int16_t *dst, uint32_t n) {
    uint32_t t = atomic_load_explicit(&a->cauda, memory_order_relaxed);
    uint32_t h = atomic_load_explicit(&a->cabeca, memory_order_acquire);
    uint32_t disp = h - t;
    uint32_t k = n < disp ? n : disp;
    uint32_t ini = t & a->mascara;
    uint32_t ate = a->cap - ini;
    if (k <= ate) {
        memcpy(dst, a->buf + ini, (size_t)k * sizeof(int16_t));
    } else {
        memcpy(dst, a->buf + ini, (size_t)ate * sizeof(int16_t));
        memcpy(dst + ate, a->buf, (size_t)(k - ate) * sizeof(int16_t));
    }
    atomic_store_explicit(&a->cauda, t + k, memory_order_release);
    return k;
}

/* Consumidor: pula até n amostras (as mais antigas). */
static inline uint32_t lz_anel_descartar(LzAnel *a, uint32_t n) {
    uint32_t t = atomic_load_explicit(&a->cauda, memory_order_relaxed);
    uint32_t h = atomic_load_explicit(&a->cabeca, memory_order_acquire);
    uint32_t disp = h - t;
    uint32_t k = n < disp ? n : disp;
    atomic_store_explicit(&a->cauda, t + k, memory_order_release);
    return k;
}

#endif
