package meowcaller

// LiteZapp: tests of litezapp_playout.go.

import (
	"testing"
)

func TestAudioPlayoutConcealsIsolatedSingleFrameLoss(t *testing.T) { // LiteZapp (G2)
	playout := newAudioPlayoutBuffer()
	sink := &playoutTestSink{}
	f0 := constantPCM(FrameSamples, 0.2)
	f1 := constantPCM(FrameSamples, 0.4)
	f2 := constantPCM(FrameSamples, 0.6)
	f4 := constantPCM(FrameSamples, 0.8)
	f5 := constantPCM(FrameSamples, 0.5)

	if _, err := playout.Push(0, f0, sink); err != nil {
		t.Fatal(err)
	}
	if started, err := playout.Push(FrameSamples, f1, sink); err != nil || !started {
		t.Fatalf("start push = (%v, %v), want (true, nil)", started, err)
	}
	if _, err := playout.Push(2*FrameSamples, f2, sink); err != nil {
		t.Fatal(err)
	}
	if len(sink.frames) != 2 {
		t.Fatalf("writes before loss = %d, want 2", len(sink.frames))
	}
	// Frame at 3*FrameSamples is lost; 4*FrameSamples arrives -> delta = 2*FrameSamples.
	if _, err := playout.Push(4*FrameSamples, f4, sink); err != nil {
		t.Fatal(err)
	}
	if len(sink.frames) != 4 {
		t.Fatalf("writes after 1-frame loss = %d, want 4 (f2 + attenuated PLC)", len(sink.frames))
	}
	filled := sink.frames[3] // it continues the voice and fades
	if sink.frames[2][0] != 0.6 || len(filled) != FrameSamples || filled[0] != 0.6 || filled[FrameSamples-1] >= 0.4 {
		t.Fatalf("after loss: voice %f, filling %d samples from %f to %f", sink.frames[2][0], len(filled), filled[0], filled[len(filled)-1])
	}
	// Steady continuation: next frame arrives on time -> active voice f4 is written unmodified.
	if _, err := playout.Push(5*FrameSamples, f5, sink); err != nil {
		t.Fatal(err)
	}
	if len(sink.frames) != 5 || sink.frames[4][concealFade] != 0.8 { // the first 5 ms join the filling
		t.Fatalf("steady recovery writes = %d, last=%f; want 5 and 0.8", len(sink.frames), sink.frames[4][concealFade])
	}
}

func TestAudioPlayoutAdaptiveTargetStepsUpOnJitterAndDecaysWhenStable(t *testing.T) { // LiteZapp
	playout := newAudioPlayoutBuffer()
	sink := &playoutTestSink{}
	voice := constantPCM(FrameSamples, 0.25)
	quiet := constantPCM(FrameSamples, 0.002)

	if playout.TargetFrames() != 1 || playout.TargetMs() != 60 {
		t.Fatalf("initial target = (%d frames, %d ms), want (1, 60)", playout.TargetFrames(), playout.TargetMs())
	}

	// Clean network: starts after 1 buffered frame (60 ms) on Push #2.
	_, _ = playout.Push(0, voice, sink)
	if started, err := playout.Push(FrameSamples, quiet, sink); err != nil || !started {
		t.Fatalf("clean startup = (%v, %v), want (true, nil)", started, err)
	}
	if playout.cushionFrames != 1 {
		t.Fatalf("initial cushion = %d, want 1", playout.cushionFrames)
	}

	// Two reorder/instability signals bump target 1 -> 2 (120 ms) -> 3 (180 ms), capped at 3.
	playout.ObserveInstability()
	if playout.TargetFrames() != 2 || playout.TargetMs() != 120 {
		t.Fatalf("target after 1st instability = (%d, %d ms), want (2, 120)", playout.TargetFrames(), playout.TargetMs())
	}
	playout.ObserveInstability()
	playout.ObserveInstability()
	if playout.TargetFrames() != 3 || playout.TargetMs() != 180 {
		t.Fatalf("target after multiple instabilities = (%d, %d ms), want (3, 180)", playout.TargetFrames(), playout.TargetMs())
	}

	// Quiet frames smoothly expand the live cushion up to 3 frames (180 ms).
	ts := uint32(2 * FrameSamples)
	for range 2 {
		if _, err := playout.Push(ts, quiet, sink); err != nil {
			t.Fatal(err)
		}
		ts += FrameSamples
	}
	if playout.cushionFrames != 3 {
		t.Fatalf("expanded cushion = %d, want 3", playout.cushionFrames)
	}

	// Sustained clean arrival (2 * audioPlayoutStableDecayFrames) decays target 3 -> 2 -> 1 (60 ms)
	// and sheds the 2 extra cushion frames during quiet pauses.
	for range 2 * audioPlayoutStableDecayFrames {
		if _, err := playout.Push(ts, quiet, sink); err != nil {
			t.Fatal(err)
		}
		ts += FrameSamples
	}
	if _, err := playout.Push(ts, voice, sink); err != nil {
		t.Fatal(err)
	}
	if playout.TargetFrames() != 1 || playout.TargetMs() != 60 {
		t.Fatalf("decayed target = (%d, %d ms), want (1, 60)", playout.TargetFrames(), playout.TargetMs())
	}
	if playout.cushionFrames != 1 {
		t.Fatalf("decayed cushion = %d, want 1", playout.cushionFrames)
	}
}
