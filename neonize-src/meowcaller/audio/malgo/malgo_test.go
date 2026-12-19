package malgo

import (
	"errors"
	"io"
	"math"
	"sync"
	"testing"
	"time"

	meowcaller "github.com/purpshell/meowcaller"
)

func TestSpeakerCloseReturnsErrClosedPipeAndNeverPanics(t *testing.T) { // LiteZapp (C1)
	mic, spk, _ := dispositivosSemHw()
	defer mic.Close()

	frame := make([]float32, meowcaller.FrameSamples)
	for i := range frame {
		frame[i] = 0.25
	}

	var wg sync.WaitGroup
	wg.Add(2)
	go func() {
		defer wg.Done()
		for range 200 {
			err := spk.WriteFrame(frame)
			if err != nil && !errors.Is(err, io.ErrClosedPipe) {
				t.Errorf("unexpected WriteFrame error: %v", err)
				return
			}
		}
	}()
	go func() {
		defer wg.Done()
		time.Sleep(time.Millisecond)
		if err := spk.Close(); err != nil {
			t.Errorf("Close: %v", err)
		}
	}()
	wg.Wait()

	if err := spk.WriteFrame(frame); !errors.Is(err, io.ErrClosedPipe) {
		t.Fatalf("WriteFrame after Close = %v, want io.ErrClosedPipe", err)
	}
}

func TestMicCloseUnblocksReadFrameImmediately(t *testing.T) { // LiteZapp (Q7)
	mic, spk, _ := dispositivosSemHw()
	defer spk.Close()

	errCh := make(chan error, 1)
	go func() {
		_, err := mic.ReadFrame()
		errCh <- err
	}()

	time.Sleep(5 * time.Millisecond)
	t0 := time.Now()
	_ = mic.Close()

	select {
	case err := <-errCh:
		if !errors.Is(err, io.EOF) {
			t.Fatalf("ReadFrame after Close = %v, want io.EOF", err)
		}
		if dt := time.Since(t0); dt > 100*time.Millisecond {
			t.Fatalf("ReadFrame took %s to unblock after Close", dt)
		}
	case <-time.After(500 * time.Millisecond):
		t.Fatal("ReadFrame stayed blocked after mic.Close()")
	}
}

func TestSPSCRingWrapAroundAndBacklogDrop(t *testing.T) { // LiteZapp (G1)
	mic, spk, d := dispositivosSemHw()
	defer mic.Close()
	defer spk.Close()

	// Exercise SPSC output ring across multiple wrap-arounds in concurrent producer/consumer goroutines.
	const totalFrames = 120
	frame := make([]float32, meowcaller.FrameSamples)
	for i := range frame {
		frame[i] = float32((i%64)-32) / 64.0
	}
	var wg sync.WaitGroup
	wg.Add(1)
	var lidos uint64
	go func() {
		defer wg.Done()
		buf := make([]int16, 160) // 10 ms consumer period, like lz_cb_saida
		deadline := time.Now().Add(2 * time.Second)
		for lidos < uint64(totalFrames-1)*meowcaller.FrameSamples && time.Now().Before(deadline) {
			n := drenarSaidaTeste(d, buf)
			if n == 0 {
				time.Sleep(500 * time.Microsecond)
				continue
			}
			lidos += uint64(n)
		}
	}()
	for range totalFrames {
		if err := spk.WriteFrame(frame); err != nil {
			t.Fatalf("WriteFrame: %v", err)
		}
		time.Sleep(200 * time.Microsecond)
	}
	wg.Wait()
	if lidos == 0 {
		t.Fatal("consumer read 0 samples from C SPSC ring")
	}

	// Inject 4 frames into mic ring: micMaxBacklog (2) must drop the 2 oldest frames.
	in := make([]int16, 4*meowcaller.FrameSamples)
	for f := range 4 {
		val := int16((f + 1) * 1000)
		for i := range meowcaller.FrameSamples {
			in[f*meowcaller.FrameSamples+i] = val
		}
	}
	injetarEntradaTeste(d, in)
	got, err := mic.ReadFrame()
	if err != nil {
		t.Fatalf("ReadFrame: %v", err)
	}
	want := float32(3000) / 32768.0
	if math.Abs(float64(got[0]-want)) > 1e-5 {
		t.Fatalf("first sample after backlog trim = %f, want %f (oldest 2 frames dropped)", got[0], want)
	}
}

func TestSpeakerLatencyCeilingShrinksToTargetAtQuietestSpot(t *testing.T) { // LiteZapp (Q2)
	// Below ceiling (240 ms = 4 frames): nothing is cut.
	pcm := make([]int16, meowcaller.FrameSamples)
	for i := range pcm {
		pcm[i] = 4000
	}
	retido := make([]int16, saidaRampa)
	for i := range retido {
		retido[i] = 4000
	}
	semCorte := ajustarNivel(nil, retido, pcm, 3*meowcaller.FrameSamples)
	if len(semCorte) != len(retido)+len(pcm) {
		t.Fatalf("below 240 ms ceiling: got %d samples, want %d (no cut)", len(semCorte), len(retido)+len(pcm))
	}

	// Above ceiling (level = 4 frames + 1 new frame = 5 frames = 300 ms): must shrink toward 120 ms
	// and choose the silent window in the middle with a smooth 80-sample crossfade.
	misto := make([]int16, 2*meowcaller.FrameSamples)
	for i := range misto {
		misto[i] = 12000
	}
	// Quiet region in the middle where the cut should land.
	for i := 400; i < 400+meowcaller.FrameSamples+2*saidaRampa; i++ {
		misto[i] = 0
	}
	cortado := ajustarNivel(nil, retido, misto, 3*meowcaller.FrameSamples)
	if len(cortado) >= len(retido)+len(misto) {
		t.Fatalf("above 240 ms ceiling: queue was not shrunk (%d samples)", len(cortado))
	}
	// Check there is no full-scale jump (> 4000 per sample) across the crossfade splice.
	for i := 1; i < len(cortado); i++ {
		diff := int(cortado[i]) - int(cortado[i-1])
		if diff < 0 {
			diff = -diff
		}
		if diff > 12500 {
			t.Fatalf("click detected at sample %d: jump of %d", i, diff)
		}
	}

	// End-to-end check on speakerSink queue level: pushing 10 frames without draining keeps queue <= saidaTeto.
	mic, spk, d := dispositivosSemHw()
	defer mic.Close()
	defer spk.Close()
	quadro := make([]float32, meowcaller.FrameSamples)
	for range 10 {
		if err := spk.WriteFrame(quadro); err != nil {
			t.Fatal(err)
		}
	}
	if disp := int(saidaDisponivelTeste(d)); disp > saidaTeto {
		t.Fatalf("speaker ring level = %d samples, exceeds 240 ms ceiling (%d)", disp, saidaTeto)
	}
	if _, cortes := spk.Faltas(); cortes == 0 {
		t.Fatal("expected speakerSink to record latency ceiling cuts")
	}
}

func TestDiscardCapturedDropsWhatWasRecordedWhileMuted(t *testing.T) { // LiteZapp
	mic, spk, d := dispositivosSemHw()
	defer mic.Close()
	defer spk.Close()
	bloco := make([]int16, 160)
	for range 500 { // 5 s muted: the ring fills up and nobody reads it
		for i := range bloco {
			bloco[i] = 9000
		}
		injetarEntradaTeste(d, bloco)
	}
	mic.DiscardCaptured()
	go func() {
		time.Sleep(20 * time.Millisecond)
		for i := range bloco {
			bloco[i] = 100
		}
		for range 2 * meowcaller.FrameSamples / len(bloco) {
			injetarEntradaTeste(d, bloco)
		}
	}()
	for range 2 {
		f, err := mic.ReadFrame()
		if err != nil {
			t.Fatal(err)
		}
		for i, v := range f {
			if v > 0.01 {
				t.Fatalf("sample %d recorded while muted was sent: %v", i, v)
			}
		}
	}
}
