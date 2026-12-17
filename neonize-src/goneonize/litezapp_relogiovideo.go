package main

// LiteZapp: tempo do RTP do vídeo enviado. A câmera pode rodar a 30 ou 15 quadros por segundo e variar; o passo
// fixo de 1/30 s fazia o tempo do RTP andar mais devagar que o relógio.

import (
	"sync"
	"time"
)

const (
	videoPassoMin = time.Millisecond // dois quadros seguidos nunca saem com o mesmo tempo
	videoPassoMax = time.Second      // pausa maior (câmera desligada, PC suspenso) não vira salto
)

type relogioVideo struct {
	mu     sync.Mutex
	ultimo time.Time
}

// passo devolve o tempo desde o quadro anterior. 0 = passo padrão do envio (primeiro quadro ou depois de uma pausa).
func (r *relogioVideo) passo(agora time.Time) time.Duration {
	r.mu.Lock()
	defer r.mu.Unlock()
	antes := r.ultimo
	r.ultimo = agora
	d := agora.Sub(antes)
	if antes.IsZero() || d > videoPassoMax || d < 0 {
		return 0
	}
	return max(d, videoPassoMin)
}
