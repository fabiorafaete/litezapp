// Package malgo provides CGO-backed microphone and speaker devices that implement
// the meowcaller AudioSource and AudioSink interfaces. It is a separate Go module so
// the pure-Go meowcaller core stays cgo-free; consumers opt in by importing it.
//
// Devices speak the codec's native format directly — 16 kHz mono — so no resampling
// is needed. The underlying miniaudio backend (CoreAudio / WASAPI / ALSA /
// PulseAudio) is chosen by the OS.
//
// LiteZapp: the device callbacks are plain C (lz_audio.c) over a lock-free SPSC ring
// (lz_anel.h); the real-time audio thread never enters the Go runtime. One miniaudio
// context (real-time thread priority, 10 ms period, low-latency profile) is shared by
// the microphone and the speaker of a call (Dispositivos). The speaker keeps playout
// latency between 120 and 240 ms: above the ceiling it cuts the excess at the quietest
// spot with a 5 ms crossfade, which also absorbs clock drift in long calls.
package malgo

/*
#cgo CFLAGS: -std=gnu11 -O2 -Wno-unused-result -Wno-unused-function -Wno-unused-variable
#cgo !noasm,!arm,!arm64 CFLAGS: -msse2
#cgo noasm CFLAGS: -DMA_NO_SSE2 -DMA_NO_AVX2 -DMA_NO_AVX512 -DMA_NO_NEON
#cgo linux,!android LDFLAGS: -ldl -lpthread -lm
#cgo linux,arm LDFLAGS: -latomic
#cgo freebsd LDFLAGS: -ldl -lpthread -lm
#cgo android LDFLAGS: -lm
#include "lz_audio.h"
*/
import "C"

import (
	"fmt"
	"io"
	"sync"
	"sync/atomic"
	"unsafe"

	meowcaller "github.com/purpshell/meowcaller"
)

// micMaxBacklog bounds mic latency: frames captured while the call was still ringing (or
// during a scheduling hiccup) are skipped so the peer always hears the most recent audio.
const micMaxBacklog = 2

// LiteZapp: speaker latency window (samples at 16 kHz).
const (
	saidaAlvo  = 2 * meowcaller.FrameSamples // 120 ms: where a cut brings the queue back to
	saidaTeto  = 4 * meowcaller.FrameSamples // 240 ms: above this the queue is cut
	saidaRampa = 80                          // 5 ms crossfade at the cut (no click)
)

// esperaEntradaMs is the mic wait slice: ReadFrame re-checks Close at least this often.
const esperaEntradaMs = 20

// dispositivos is the shared miniaudio context of one call, released when both the mic
// and the speaker using it are closed.
type dispositivos struct {
	mu   sync.Mutex
	c    *C.LzAudio
	refs int
}

func abrir(captura, reproducao bool) (*dispositivos, error) {
	var erro C.int
	c := C.lz_audio_abrir(C.uint32_t(meowcaller.SampleRate), cBool(captura), cBool(reproducao), &erro)
	if c == nil {
		return nil, fmt.Errorf("miniaudio: falha ao abrir o dispositivo de áudio (ma_result %d)", int(erro))
	}
	refs := 0
	if captura {
		refs++
	}
	if reproducao {
		refs++
	}
	return &dispositivos{c: c, refs: refs}, nil
}

func cBool(b bool) C.int {
	if b {
		return 1
	}
	return 0
}

func (d *dispositivos) fecharCaptura() {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.c != nil {
		C.lz_audio_fechar_captura(d.c)
	}
	d.soltarLocked()
}

func (d *dispositivos) fecharReproducao() {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.c != nil {
		C.lz_audio_fechar_reproducao(d.c)
	}
	d.soltarLocked()
}

func (d *dispositivos) soltarLocked() {
	d.refs--
	if d.refs <= 0 && d.c != nil {
		C.lz_audio_liberar(d.c)
		d.c = nil
	}
}

// Dispositivos (LiteZapp) opens the microphone and the speaker of a call on ONE miniaudio
// context. Close each one when the call ends; the context goes with the last of them.
func Dispositivos() (meowcaller.AudioSource, meowcaller.AudioSink, error) {
	d, err := abrir(true, true)
	if err != nil {
		return nil, nil, err
	}
	return novoMic(d), novoSpeaker(d), nil
}

// Mic captures the OS default microphone as 16 kHz mono frames of
// meowcaller.FrameSamples and returns it as an AudioSource. The device callback
// delivers arbitrary chunk sizes, so frames are re-windowed into exact 60 ms frames;
// if the consumer falls behind, the oldest audio is dropped to keep the call real-time
// rather than accumulating latency.
func Mic() (meowcaller.AudioSource, error) {
	d, err := abrir(true, false)
	if err != nil {
		return nil, err
	}
	return novoMic(d), nil
}

type micSource struct {
	d    *dispositivos
	c    *C.LzAudio // valid until Close returns (the context outlives every ReadFrame)
	pcm  []int16
	done chan struct{} // LiteZapp: closed by Close; ReadFrame returns io.EOF right away

	esvaziar atomic.Bool // LiteZapp: see DiscardCaptured

	mu     sync.RWMutex // ReadFrame holds R while it touches C; Close takes W before releasing it
	closed bool
	once   sync.Once
}

func novoMic(d *dispositivos) *micSource {
	return &micSource{d: d, c: d.c, pcm: make([]int16, meowcaller.FrameSamples), done: make(chan struct{})}
}

// ReadFrame blocks for the next captured frame and returns it as 16 kHz mono float32.
// LiteZapp: it returns io.EOF as soon as the source is closed; before, a send loop
// waiting on the mic stayed blocked forever after the call ended.
func (m *micSource) ReadFrame() ([]float32, error) {
	for {
		select {
		case <-m.done:
			return nil, io.EOF
		default:
		}
		m.mu.RLock()
		if m.closed {
			m.mu.RUnlock()
			return nil, io.EOF
		}
		disp := uint32(C.lz_audio_entrada_disponivel(m.c))
		if m.esvaziar.Swap(false) {
			C.lz_audio_descartar_entrada(m.c, C.uint32_t(disp))
			disp = 0
		}
		if limite := uint32(micMaxBacklog * meowcaller.FrameSamples); disp > limite {
			C.lz_audio_descartar_entrada(m.c, C.uint32_t(disp-limite))
			disp = limite
		}
		if disp >= meowcaller.FrameSamples {
			C.lz_audio_ler_entrada(m.c, (*C.int16_t)(unsafe.Pointer(&m.pcm[0])), C.uint32_t(meowcaller.FrameSamples))
			m.mu.RUnlock()
			return pcmToFloat(m.pcm), nil
		}
		C.lz_audio_esperar_entrada(m.c, esperaEntradaMs)
		m.mu.RUnlock()
	}
}

// DiscardCaptured (LiteZapp) makes the next ReadFrame drop everything captured so far, so audio from
// while the microphone was muted is never sent. Only ReadFrame consumes the ring, so it only leaves a
// mark here: no lock, and the audio callback is not involved.
func (m *micSource) DiscardCaptured() { m.esvaziar.Store(true) }

// Close stops capture and releases the device (and the shared context, if last).
func (m *micSource) Close() error {
	m.once.Do(func() {
		close(m.done)
		C.lz_audio_acordar_entrada(m.c)
		m.mu.Lock() // waits for a ReadFrame still inside C (at most one wait slice)
		m.closed = true
		m.mu.Unlock()
		m.d.fecharCaptura()
	})
	return nil
}

// Speaker plays received 16 kHz mono frames to the OS default speaker and returns it
// as an AudioSink. Underruns are zero-filled (silence) rather than glitching; the
// queue is kept between saidaAlvo and saidaTeto (LiteZapp).
func Speaker() (meowcaller.AudioSink, error) {
	d, err := abrir(false, true)
	if err != nil {
		return nil, err
	}
	return novoSpeaker(d), nil
}

type speakerSink struct {
	d *dispositivos
	c *C.LzAudio

	mu     sync.RWMutex // LiteZapp: WriteFrame holds R; Close takes W, so no write reaches a closed device
	closed bool
	once   sync.Once

	prodMu sync.Mutex // the ring has one producer: concurrent WriteFrame calls take turns
	pcm    []int16
	trab   []int16
	retido []int16 // last saidaRampa samples, held back so a later cut can crossfade into them
	cortes uint64
}

func novoSpeaker(d *dispositivos) *speakerSink {
	return &speakerSink{
		d: d, c: d.c,
		pcm:    make([]int16, 0, meowcaller.FrameSamples),
		trab:   make([]int16, 0, meowcaller.FrameSamples+saidaRampa),
		retido: make([]int16, 0, saidaRampa),
	}
}

// WriteFrame queues one 16 kHz mono frame for playback. It never blocks; LiteZapp: after
// Close it returns io.ErrClosedPipe instead of panicking on a closed channel.
func (s *speakerSink) WriteFrame(frame []float32) error {
	s.mu.RLock()
	defer s.mu.RUnlock()
	if s.closed {
		return io.ErrClosedPipe
	}
	s.prodMu.Lock()
	defer s.prodMu.Unlock()
	s.pcm = floatToPCMInto(s.pcm[:0], frame)
	w := s.ajustar(s.pcm)
	if len(w) > 0 {
		C.lz_audio_escrever_saida(s.c, (*C.int16_t)(unsafe.Pointer(&w[0])), C.uint32_t(len(w)))
	}
	return nil
}

// ajustar joins the held-back tail with the new frame and, when the queue would pass
// saidaTeto, cuts it back to saidaAlvo at the quietest spot. It returns what to write
// now; the last saidaRampa samples stay held back.
func (s *speakerSink) ajustar(pcm []int16) []int16 {
	nivel := int(C.lz_audio_saida_disponivel(s.c))
	w := ajustarNivel(s.trab[:0], s.retido, pcm, nivel)
	if len(w) < len(s.retido)+len(pcm) {
		s.cortes++
	}
	n := len(w) - saidaRampa
	if n < 0 {
		n = 0
	}
	s.retido = append(s.retido[:0], w[n:]...)
	s.trab = w
	return w[:n]
}

// ajustarNivel builds held+pcm into dst and cuts it when the queue level plus what will be
// written passes saidaTeto. Pure Go, so it is unit-tested without a device.
func ajustarNivel(dst, retido, pcm []int16, nivel int) []int16 {
	w := append(dst, retido...)
	w = append(w, pcm...)
	if nivel+len(w)-saidaRampa > saidaTeto {
		w = encolher(w, nivel+len(w)-saidaRampa-saidaAlvo)
	}
	return w
}

// encolher removes r samples from w where the signal is quietest, joining the two sides
// with a saidaRampa-sample crossfade. At most len(w)-saidaRampa samples are removed.
func encolher(w []int16, r int) []int16 {
	if r <= 0 || len(w) < 2*saidaRampa {
		return w
	}
	if r > len(w)-saidaRampa {
		r = len(w) - saidaRampa
	}
	janela := r + saidaRampa // region that disappears: crossfade head + cut
	melhor, menor := 0, int64(-1)
	for p := 0; p+janela <= len(w); p += saidaRampa {
		var e int64
		for _, v := range w[p : p+janela] {
			e += int64(v) * int64(v)
		}
		if menor < 0 || e < menor {
			menor, melhor = e, p
		}
	}
	p := melhor
	for i := 0; i < saidaRampa; i++ {
		t := float32(i) / saidaRampa
		a := float32(w[p+i])
		b := float32(w[p+r+i])
		w[p+i] = int16(a*(1-t) + b*t)
	}
	copy(w[p+saidaRampa:], w[p+r+saidaRampa:])
	return w[:len(w)-r]
}

// Close stops playback and releases the device (and the shared context, if last).
func (s *speakerSink) Close() error {
	s.once.Do(func() {
		s.mu.Lock() // waits for a WriteFrame in progress
		s.closed = true
		s.mu.Unlock()
		s.d.fecharReproducao()
	})
	return nil
}

// QueuedSamples (LiteZapp) is how much audio the device has not taken yet (meowcaller.QueuedAudioSink).
func (s *speakerSink) QueuedSamples() int {
	s.mu.RLock()
	defer s.mu.RUnlock()
	if s.closed {
		return 0
	}
	return int(C.lz_audio_saida_disponivel(s.c))
}

// Faltas (LiteZapp) reports how many times the device asked for audio the queue did not
// have (filled with silence), and how many times the queue was cut back to saidaAlvo.
func (s *speakerSink) Faltas() (faltas uint32, cortes uint64) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	if s.closed {
		return 0, s.cortes
	}
	return uint32(C.lz_audio_faltas_saida(s.c)), s.cortes
}

// pcmToFloat converts s16 mono samples to the codec's [-1, 1) float range.
func pcmToFloat(pcm []int16) []float32 {
	out := make([]float32, len(pcm))
	for i, s := range pcm {
		out[i] = float32(s) / 32768
	}
	return out
}

// floatToPCMInto converts the codec's float output back to clamped s16 mono, appending to dst.
func floatToPCMInto(dst []int16, f []float32) []int16 {
	for _, s := range f {
		v := s * 32768
		switch {
		case v > 32767:
			v = 32767
		case v < -32768:
			v = -32768
		}
		dst = append(dst, int16(v))
	}
	return dst
}

// dispositivosSemHw (LiteZapp, tests) creates a micSource + speakerSink pair backed by the C
// lock-free SPSC rings and Win32 wake event without requiring physical audio hardware.
func dispositivosSemHw() (*micSource, *speakerSink, *dispositivos) {
	c := C.lz_audio_abrir_sem_hw()
	if c == nil {
		panic("lz_audio_abrir_sem_hw: out of memory")
	}
	d := &dispositivos{c: c, refs: 2}
	return novoMic(d), novoSpeaker(d), d
}

func injetarEntradaTeste(d *dispositivos, pcm []int16) uint32 {
	if len(pcm) == 0 {
		return 0
	}
	return uint32(C.lz_audio_injetar_entrada(d.c, (*C.int16_t)(unsafe.Pointer(&pcm[0])), C.uint32_t(len(pcm))))
}

func drenarSaidaTeste(d *dispositivos, dst []int16) uint32 {
	if len(dst) == 0 {
		return 0
	}
	return uint32(C.lz_audio_drenar_saida(d.c, (*C.int16_t)(unsafe.Pointer(&dst[0])), C.uint32_t(len(dst))))
}

func saidaDisponivelTeste(d *dispositivos) uint32 {
	return uint32(C.lz_audio_saida_disponivel(d.c))
}
