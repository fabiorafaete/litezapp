package main

// LiteZapp: compartilhar o som do PC na ligação.
//
// O microfone e o codificador (MLow, 16 kHz mono, quadros de 60 ms) ficam todos aqui na DLL. Por isso a mistura
// também fica aqui: o LiteZapp captura o som do PC (WASAPI loopback por processo, já em 16 kHz mono float32) e
// empurra os blocos com LzSomPcEnviar; o mixSom junta esse som a cada quadro do microfone, antes do codificador.
//
// Regra do mudo: com o compartilhamento ligado, o mudo zera só o microfone dentro do mixSom (Call.SetSendWhileMuted),
// e o som do PC continua indo. Sem compartilhamento, o mudo segue como antes (Player pausado e silêncio no envio).

/*
   #include <stdint.h>
*/
import "C"

import (
	"math"
	"sync"
	"sync/atomic"
	"unsafe"

	meowcaller "github.com/purpshell/meowcaller"
)

const (
	somPcCap      = meowcaller.SampleRate / 2       // fila: até 500 ms
	somPcPrefill  = meowcaller.FrameSamples + 320   // 80 ms acumulados antes de começar a tocar
	somPcMaxAtras = meowcaller.FrameSamples*3 + 320 // acima disto (relógios diferentes) descarta o mais antigo
	somPcGanho    = 0.8                             // som do PC um pouco abaixo da voz
	somPcJoelho   = 0.75                            // limiter suave: acima disto comprime até 1.0
	somPcFolga    = 1 - somPcJoelho
)

// mixSom é a fonte de áudio da ligação: o microfone com o som do PC somado por cima (quando ligado).
type mixSom struct {
	mic     meowcaller.AudioSource
	micMudo atomic.Bool

	mu      sync.Mutex
	pcAtivo bool
	pronto  bool // já acumulou somPcPrefill (volta a false num esvaziamento)
	fila    [somPcCap]float32
	ini, n  int

	once sync.Once
}

func newMixSom(mic meowcaller.AudioSource) *mixSom { return &mixSom{mic: mic} }

// ReadFrame lê o próximo quadro do microfone (o relógio da ligação) e soma o som do PC.
func (m *mixSom) ReadFrame() ([]float32, error) {
	mudoAntes := m.micMudo.Load() // um quadro que começou a ser captado no mudo não sai inteiro se ele acabar no meio
	f, err := m.mic.ReadFrame()
	if err != nil || f == nil {
		return f, err
	}
	if mudoAntes || m.micMudo.Load() {
		clear(f)
	}
	if m.misturar(f) {
		limitar(f)
	}
	return f, nil
}

func (m *mixSom) Close() error {
	m.once.Do(func() { m.ligarPc(false) })
	return m.mic.Close()
}

// descartarCaptado faz a próxima leitura ignorar o que o microfone captou até agora (durante o mudo).
func (m *mixSom) descartarCaptado() {
	if mic, ok := m.mic.(interface{ DiscardCaptured() }); ok {
		mic.DiscardCaptured()
	}
}

func (m *mixSom) compartilhando() bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.pcAtivo
}

func (m *mixSom) ligarPc(on bool) {
	m.mu.Lock()
	m.pcAtivo = on
	m.pronto = false
	m.ini, m.n = 0, 0
	m.mu.Unlock()
}

// empurrar guarda um bloco do som do PC. Sem alocação: roda na thread de áudio do LiteZapp a cada ~20 ms.
func (m *mixSom) empurrar(a []float32) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	if !m.pcAtivo {
		return false
	}
	if len(a) > somPcCap {
		a = a[len(a)-somPcCap:]
	}
	if sobra := m.n + len(a) - somPcCap; sobra > 0 {
		m.descartar(sobra)
	}
	fim := (m.ini + m.n) % somPcCap
	k := copy(m.fila[fim:], a)
	copy(m.fila[:], a[k:])
	m.n += len(a)
	if m.n > somPcMaxAtras { // o PC anda mais rápido que o microfone: volta a 80 ms de atraso
		m.descartar(m.n - somPcPrefill)
	}
	return true
}

func (m *mixSom) descartar(q int) {
	m.ini = (m.ini + q) % somPcCap
	m.n -= q
}

// misturar soma um quadro do som do PC em f. Devolve true se somou algo.
func (m *mixSom) misturar(f []float32) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	if !m.pcAtivo {
		return false
	}
	if !m.pronto {
		if m.n < somPcPrefill {
			return false
		}
		m.pronto = true
	}
	k := min(len(f), m.n)
	for i := 0; i < k; i++ {
		f[i] += m.fila[(m.ini+i)%somPcCap] * somPcGanho
	}
	m.descartar(k)
	if k < len(f) { // esvaziou (o aplicativo parou de tocar): espera acumular de novo
		m.pronto = false
	}
	return k > 0
}

// limitar comprime suavemente o que passa de somPcJoelho, sem nunca passar de 1 (sem estalo de saturação).
func limitar(f []float32) {
	for i, v := range f {
		a := float32(math.Abs(float64(v)))
		if a <= somPcJoelho {
			continue
		}
		c := somPcJoelho + somPcFolga*float32(math.Tanh(float64((a-somPcJoelho)/somPcFolga)))
		f[i] = float32(math.Copysign(float64(c), float64(v)))
	}
}

// ---- Exports ----

var (
	somPcMu      sync.Mutex
	somPcProximo int32
	somPcAlcas   = make(map[int32]*managedCall)
)

// alternarSomPc liga/desliga o som do PC na ligação, mantendo a regra do mudo.
func (mc *managedCall) alternarSomPc(on bool) bool {
	mc.mu.Lock()
	defer mc.mu.Unlock()
	if mc.closed || mc.mix == nil {
		return false
	}
	mc.mix.ligarPc(on)
	mc.call.SetSendWhileMuted(on)
	if mc.player != nil && mc.mix.micMudo.Load() {
		if on {
			mc.player.Resume() // o mixSom zera o microfone; o som do PC passa
		} else {
			mc.player.Pause() // volta ao mudo de sempre
		}
	}
	return true
}

func soltarAlcasSomPc(mc *managedCall) {
	somPcMu.Lock()
	for h, x := range somPcAlcas {
		if x == mc {
			delete(somPcAlcas, h)
		}
	}
	somPcMu.Unlock()
}

// LzSomPcIniciar liga a mistura do som do PC na ligação. Devolve a alça (> 0) para LzSomPcEnviar, ou 0 se não
// houver ligação com áudio aberto.
//
//export LzSomPcIniciar
func LzSomPcIniciar(id *C.char, callID *C.char) (ret C.int) {
	defer func() {
		if r := recover(); r != nil {
			registrarPanicoChamada("LzSomPcIniciar", r)
			ret = 0
		}
	}()
	mc := findManagedCall(C.GoString(id), C.GoString(callID))
	if mc == nil || !mc.alternarSomPc(true) {
		return 0
	}
	soltarAlcasSomPc(mc)
	somPcMu.Lock()
	somPcProximo++
	if somPcProximo <= 0 {
		somPcProximo = 1
	}
	h := somPcProximo
	somPcAlcas[h] = mc
	somPcMu.Unlock()
	return C.int(h)
}

// LzSomPcEnviar soma n amostras (float32, 16 kHz mono) à fila do som do PC. Roda na thread de áudio: não aloca.
// 0 = recebido; 1 = compartilhamento encerrado (alça parada ou ligação terminou): o LiteZapp para a captura.
//
//export LzSomPcEnviar
func LzSomPcEnviar(alca C.int, dados *C.float, n C.int) (ret C.int) {
	defer func() {
		if r := recover(); r != nil {
			registrarPanicoChamada("LzSomPcEnviar", r)
			ret = 1
		}
	}()
	somPcMu.Lock()
	mc := somPcAlcas[int32(alca)]
	somPcMu.Unlock()
	if mc == nil {
		return 1
	}
	if dados == nil || n <= 0 {
		return 0
	}
	mc.mu.Lock()
	mix := mc.mix
	mc.mu.Unlock()
	if mix == nil || !mix.empurrar(unsafe.Slice((*float32)(unsafe.Pointer(dados)), int(n))) {
		return 1
	}
	return 0
}

// LzSomPcParar desliga a mistura (o microfone continua como estava, inclusive no mudo).
//
//export LzSomPcParar
func LzSomPcParar(alca C.int) {
	defer conterPanico("LzSomPcParar", nil) // LiteZapp (C2)
	somPcMu.Lock()
	mc := somPcAlcas[int32(alca)]
	delete(somPcAlcas, int32(alca))
	somPcMu.Unlock()
	if mc != nil {
		mc.alternarSomPc(false)
	}
}
