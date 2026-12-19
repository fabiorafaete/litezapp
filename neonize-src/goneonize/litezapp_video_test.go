package main

import (
	"slices"
	"testing"
	"time"
)

func TestRelogioVideo(t *testing.T) {
	var r relogioVideo
	t0 := time.Now()
	for _, c := range []struct {
		em, quer time.Duration
	}{
		{0, 0}, // primeiro quadro: passo padrão
		{66 * time.Millisecond, 66 * time.Millisecond}, // 15 quadros por segundo
		{66 * time.Millisecond, videoPassoMin},         // dois juntos
		{10 * time.Second, 0},                          // câmera desligada e ligada: sem salto
		{10*time.Second + 33*time.Millisecond, 33 * time.Millisecond},
	} {
		if d := r.passo(t0.Add(c.em)); d != c.quer {
			t.Fatalf("em %s: passo %s, esperado %s", c.em, d, c.quer)
		}
	}
}

func TestVideoRelayPedeIDRACadaQuadroDescartado(t *testing.T) {
	pedidos := 0
	vr := &videoRelay{frames: make(chan []byte, videoRelayDepth), pedirIDR: func() { pedidos++ }}
	idr, delta := []byte{0, 0, 0, 1, 0x65, 1}, []byte{0, 0, 0, 1, 0x41, 1}
	_ = vr.WriteVideo(idr)
	for range videoRelayDepth - 1 {
		_ = vr.WriteVideo(delta)
	}
	if pedidos != 0 {
		t.Fatal("pediu IDR sem descartar nada")
	}
	_ = vr.WriteVideo(delta) // fila cheia
	_ = vr.WriteVideo(delta) // à espera
	if pedidos != 2 {
		t.Fatalf("pedidos = %d, esperado um por quadro descartado", pedidos)
	}
	_ = vr.WriteVideo(idr)
	_ = vr.WriteVideo(delta)
	if pedidos != 2 || len(vr.frames) != 2 {
		t.Fatalf("depois do IDR: pedidos %d, fila %d", pedidos, len(vr.frames))
	}
	vr.resetForNextIDR() // troca de participante
	_ = vr.WriteVideo(delta)
	if pedidos != 3 {
		t.Fatal("a troca de participante não pediu IDR")
	}
}

func TestSsrcsDoVideoPorQualquerIdentidade(t *testing.T) {
	mc := &managedCall{videoSsrcId: map[uint32]string{1: "10@lid", 2: "55@s.whatsapp.net", 3: "20@lid", 4: ""}}
	got := mc.ssrcsDoVideo("10@lid", "55@s.whatsapp.net")
	slices.Sort(got)
	if !slices.Equal(got, []uint32{1, 2}) {
		t.Fatalf("fluxos = %v", got)
	}
	if n := len(mc.ssrcsDoVideo("", "")); n != 0 {
		t.Fatalf("automático escolheu %d fluxos", n)
	}
}
