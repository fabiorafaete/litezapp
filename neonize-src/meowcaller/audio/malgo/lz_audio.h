/* LiteZapp: microfone e alto-falante da ligação em C puro (miniaudio + anel SPSC sem lock).
 * A thread de áudio da miniaudio nunca entra no runtime do Go: os callbacks só copiam de/para o anel.
 * O Go lê e escreve nos anéis a partir de goroutines comuns (malgo.go). */
#ifndef LZ_AUDIO_H
#define LZ_AUDIO_H

#include <stdint.h>

typedef struct LzAudio LzAudio;

/* Abre um único contexto miniaudio (prioridade de tempo real) e os dispositivos pedidos
 * (captura e/ou reprodução), mono s16 na taxa dada, período de 10 ms e perfil de baixa latência.
 * Devolve NULL em falha, com o código da miniaudio (ma_result) em *erro. */
LzAudio *lz_audio_abrir(uint32_t taxa, int captura, int reproducao, int *erro);

/* Para e solta um dispositivo (o callback dele não roda mais depois que volta). */
void lz_audio_fechar_captura(LzAudio *a);
void lz_audio_fechar_reproducao(LzAudio *a);

/* Solta o contexto, os anéis e a estrutura. Só depois de fechar os dois dispositivos. */
void lz_audio_liberar(LzAudio *a);

/* Entrada (microfone): consumidor = Go. */
uint32_t lz_audio_entrada_disponivel(LzAudio *a);
uint32_t lz_audio_ler_entrada(LzAudio *a, int16_t *dst, uint32_t n);
uint32_t lz_audio_descartar_entrada(LzAudio *a, uint32_t n);
/* Espera a captura entregar mais amostras, por até `ms` milissegundos. */
void lz_audio_esperar_entrada(LzAudio *a, uint32_t ms);
/* Acorda quem está em lz_audio_esperar_entrada (usado no Close). */
void lz_audio_acordar_entrada(LzAudio *a);

/* Saída (alto-falante): produtor = Go. Nunca bloqueia: o que não couber é descartado. */
uint32_t lz_audio_saida_disponivel(LzAudio *a);
uint32_t lz_audio_escrever_saida(LzAudio *a, const int16_t *src, uint32_t n);
/* Quantas vezes o alto-falante pediu som e a fila não tinha o bastante (preenchido com silêncio). */
uint32_t lz_audio_faltas_saida(LzAudio *a);

/* Apoio a testes unitários sem dispositivo físico (mesmos anéis SPSC em C e evento Win32). */
LzAudio *lz_audio_abrir_sem_hw(void);
uint32_t lz_audio_injetar_entrada(LzAudio *a, const int16_t *src, uint32_t n);
uint32_t lz_audio_drenar_saida(LzAudio *a, int16_t *dst, uint32_t n);

#endif
