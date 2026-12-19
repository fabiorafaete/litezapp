package main

import (
	"testing"

	meowcaller "github.com/purpshell/meowcaller"
)

type micFalso struct{ v float32 }

func (m *micFalso) ReadFrame() ([]float32, error) {
	f := make([]float32, meowcaller.FrameSamples)
	for i := range f {
		f[i] = m.v
	}
	return f, nil
}
func (m *micFalso) Close() error { return nil }

func bloco(n int, v float32) []float32 {
	b := make([]float32, n)
	for i := range b {
		b[i] = v
	}
	return b
}

func TestSomPcSemCompartilharEhSoOMicrofone(t *testing.T) {
	m := newMixSom(&micFalso{v: 0.3})
	if m.empurrar(bloco(2000, 0.5)) {
		t.Fatal("aceitou som do PC sem compartilhamento ligado")
	}
	f, _ := m.ReadFrame()
	if f[0] != 0.3 {
		t.Fatalf("microfone alterado: %v", f[0])
	}
}

func TestSomPcMudoZeraSoOMicrofone(t *testing.T) {
	m := newMixSom(&micFalso{v: 0.3})
	m.ligarPc(true)
	m.micMudo.Store(true)
	m.empurrar(bloco(somPcPrefill, 0.5))
	f, _ := m.ReadFrame()
	if want := float32(0.5 * somPcGanho); f[0] != want {
		t.Fatalf("mudo: esperado só o som do PC (%v), veio %v", want, f[0])
	}
	m.ligarPc(false)
	f, _ = m.ReadFrame()
	if f[0] != 0 {
		t.Fatalf("mudo sem compartilhar deveria ser silêncio, veio %v", f[0])
	}
}

func TestSomPcEsperaPrefillEReabastece(t *testing.T) {
	m := newMixSom(&micFalso{})
	m.ligarPc(true)
	m.empurrar(bloco(somPcPrefill-1, 0.5))
	if f, _ := m.ReadFrame(); f[0] != 0 {
		t.Fatal("tocou antes de acumular o prefill")
	}
	m.empurrar(bloco(1, 0.5))
	if f, _ := m.ReadFrame(); f[0] == 0 {
		t.Fatal("não tocou com o prefill completo")
	}
	// sobraram 320 amostras: o quadro sai parcial e volta a esperar
	f, _ := m.ReadFrame()
	if f[0] == 0 || f[len(f)-1] != 0 || m.pronto {
		t.Fatal("esvaziamento não tratado")
	}
}

func TestSomPcLimitaAtraso(t *testing.T) {
	m := newMixSom(&micFalso{})
	m.ligarPc(true)
	for i := 0; i < 50; i++ {
		m.empurrar(bloco(320, 0.1))
	}
	if m.n > somPcMaxAtras {
		t.Fatalf("fila cresceu demais: %d", m.n)
	}
	m.empurrar(bloco(somPcCap*2, 0.1))
	if m.n > somPcMaxAtras {
		t.Fatalf("bloco gigante estourou a fila: %d", m.n)
	}
}

func TestSomPcLimiterNuncaSatura(t *testing.T) {
	f := []float32{0.2, 0.9, -1.8, 3, -0.75}
	limitar(f)
	if f[0] != 0.2 || f[4] != -0.75 {
		t.Fatal("limiter mexeu abaixo do joelho")
	}
	for _, v := range f {
		if v > 1 || v < -1 {
			t.Fatalf("saturou: %v", v)
		}
	}
	if !(f[1] > 0.75 && f[2] < -0.75 && f[3] > f[1]) {
		t.Fatalf("limiter não preservou sinal/ordem: %v", f)
	}
}

// micQueDesmuta simula o desmudo no meio da captação de um quadro.
type micQueDesmuta struct {
	micFalso
	mix        *mixSom
	descartado bool
}

func (m *micQueDesmuta) ReadFrame() ([]float32, error) {
	m.mix.micMudo.Store(false)
	return m.micFalso.ReadFrame()
}
func (m *micQueDesmuta) DiscardCaptured() { m.descartado = true }

func TestQuadroCaptadoNoMudoNaoSaiAoDesmutar(t *testing.T) {
	mic := &micQueDesmuta{micFalso: micFalso{v: 0.3}}
	m := newMixSom(mic)
	mic.mix = m
	m.micMudo.Store(true)
	if f, _ := m.ReadFrame(); f[0] != 0 {
		t.Fatalf("o quadro começado no mudo saiu: %v", f[0])
	}
	if f, _ := m.ReadFrame(); f[0] != 0.3 {
		t.Fatalf("depois do mudo o microfone deveria sair: %v", f[0])
	}
	m.descartarCaptado()
	if !mic.descartado {
		t.Fatal("o pedido não chegou ao microfone")
	}
}
