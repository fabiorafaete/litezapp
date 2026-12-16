package meowcaller

// LiteZapp: tests of litezapp_mixer.go.

import (
	"slices"
	"testing"
)

func TestMixerOrderFollowsStreams(t *testing.T) { // LiteZapp
	m := newParticipantAudioMixer()
	pcm := make([]float32, participantAudioMixerPrefillSamples)
	for _, id := range []string{"c", "a", "b", "a"} {
		m.Add(id, pcm)
	}
	if !slices.Equal(m.order, []string{"a", "b", "c"}) {
		t.Fatalf("order = %v", m.order)
	}
	m.Retain([]string{"c", "a"})
	if !slices.Equal(m.order, []string{"a", "c"}) {
		t.Fatalf("order after retain = %v", m.order)
	}
}

func TestMixerOverflowKeepsNewestSamples(t *testing.T) { // LiteZapp
	m := newParticipantAudioMixer()
	for range participantAudioMixerMaxSamples / FrameSamples {
		m.Add("a", make([]float32, FrameSamples))
	}
	m.Add("a", []float32{0.5, 0.25})
	q := m.streams["a"].pending
	if len(q) != participantAudioMixerMaxSamples || q[len(q)-1] != 0.25 || q[len(q)-2] != 0.5 {
		t.Fatalf("len=%d tail=%v", len(q), q[len(q)-2:])
	}
}

// LiteZapp: a phone with its camera on sends packets of several frames; none of it may be dropped.
func TestMixerKeepsLongPackets(t *testing.T) {
	m := newParticipantAudioMixer()
	packet := make([]float32, 6*FrameSamples)
	for i := range packet {
		packet[i] = 0.1
	}
	m.Add("a", packet)
	m.Add("a", packet)
	played := 0
	for {
		chunk, ok := m.MixChunk()
		if !ok {
			break
		}
		played += len(chunk)
	}
	if want := 2*len(packet) + concealMax; played != want { // the voice then fades out over concealMax
		t.Fatalf("played %d samples, want %d", played, want)
	}
}

// The cut joins the two sides smoothly: no step larger than the crossfade's own slope.
func TestDropOldestHasNoStep(t *testing.T) {
	pending := make([]float32, 3*FrameSamples)
	for i := range pending {
		pending[i] = 0.5
		if i >= FrameSamples {
			pending[i] = -0.5
		}
	}
	q := participantAudioMixQueue{pending: pending, started: true}
	q.dropOldest(FrameSamples)
	got := q.pending
	if len(got) != 2*FrameSamples || got[0] < 0.4 || got[dropFadeSamples] != -0.5 {
		t.Fatalf("len=%d first=%v after the fade=%v", len(got), got[0], got[dropFadeSamples])
	}
	for i := 1; i < len(got); i++ {
		if step := got[i-1] - got[i]; step < 0 || step > 0.02 {
			t.Fatalf("step of %v at sample %d", step, i)
		}
	}
	if q.dropOldest(len(q.pending)); len(q.pending) != 0 {
		t.Fatalf("dropping everything left %d samples", len(q.pending))
	}
}
