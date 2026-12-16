package meowcaller

// LiteZapp: tests of litezapp_conceal.go and litezapp_audio_in.go.

import (
	"encoding/binary"
	"math"
	"math/rand"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/rs/zerolog"
)

// simSink models the speaker: a queue read every 10 ms, cut back to 120 ms above 240 ms.
type simSink struct {
	q      []float32
	played []float32
	began  bool
	hole   int // samples of silence for lack of audio
	holes  int
	inHole bool
	cut    int
	delay  int
	reads  int
}

func (s *simSink) WriteFrame(f []float32) error {
	s.q = append(s.q, f...)
	if len(s.q) > 4*FrameSamples {
		n := len(s.q) - 2*FrameSamples
		s.cut += n
		s.q = s.q[n:]
	}
	return nil
}
func (s *simSink) Close() error       { return nil }
func (s *simSink) QueuedSamples() int { return len(s.q) }
func (s *simSink) read() {
	const n = SampleRate / 100
	if !s.began && len(s.q) == 0 {
		return
	}
	s.began = true
	s.reads++
	s.delay += len(s.q)
	k := min(n, len(s.q))
	s.played = append(s.played, s.q[:k]...)
	s.q = s.q[k:]
	if k < n {
		s.hole += n - k
		if !s.inHole {
			s.holes++
		}
	}
	s.inHole = k < n
	s.played = append(s.played, make([]float32, n-k)...)
}

// simArrivals gives, for each 10 ms step, the packets that arrive: one every 60 ms, with loss and jitter.
func simArrivals(seed int64, packets int, loss float64, jitterMs float64) map[int][]int {
	rng := rand.New(rand.NewSource(seed))
	at := map[int][]int{}
	last := 0.0
	for i := range packets {
		d := rng.Float64()
		t := float64(i*60) + math.Min(-math.Log(1-d)*jitterMs, 6*jitterMs)
		if t < last {
			t = last // routers keep the order
		}
		if rng.Float64() < loss && i > 0 {
			continue
		}
		last = t
		at[int(t/10)] = append(at[int(t/10)], i)
	}
	return at
}

func simVoice(i, samples int) []float32 {
	pcm := make([]float32, samples)
	for k := range pcm {
		pcm[k] = 0.3 * float32(math.Sin(2*math.Pi*140*float64(i*FrameSamples+k)/SampleRate))
	}
	return pcm
}

// simDecoder makes the voice of the packet whose number is in the payload.
type simDecoder struct{}

func (simDecoder) Decode(p []byte) []float32 {
	return simVoice(int(binary.BigEndian.Uint32(p)), FrameSamples)
}

func newSimInbound(sink AudioSink, ssrc uint32) (*inboundAudio, *participantAudioReceiver) {
	receiver := &participantAudioReceiver{decoder: simDecoder{}}
	return &inboundAudio{
		e: &engine{c: &Client{}}, call: &Call{sink: sink}, log: zerolog.Nop(),
		receivers: &participantReceiveRegistry{bySSRC: map[uint32]*participantAudioReceiver{ssrc: receiver}},
		reorder:   newAudioReorderBuffer(), playout: newAudioPlayoutBuffer(), playoutMu: &sync.Mutex{},
		mixer: newParticipantAudioMixer(), mixing: &atomic.Bool{},
	}, receiver
}

func simMedia(i int, ssrc uint32, receiver *participantAudioReceiver) unprotectedParticipantMedia {
	media := testAudioMedia(ssrc, uint16(i))
	media.Header.Timestamp = uint32(i * FrameSamples)
	media.Payload = binary.BigEndian.AppendUint32(nil, uint32(i))
	media.ParticipantID, media.receiver = "a", receiver
	return media
}

// simCall plays one voice through the real path of a call and returns what the speaker did.
func simCall(group bool, loss, jitterMs float64) *simSink {
	const packets, ssrc = 5000, 7
	at := simArrivals(1, packets, loss, jitterMs)
	sink := &simSink{}
	in, receiver := newSimInbound(sink, ssrc)
	in.mixing.Store(group)
	var framer participantAudioSinkFramer
	for step := range packets * 6 {
		now := time.Unix(1700000000, 0).Add(time.Duration(step) * 10 * time.Millisecond)
		for _, i := range at[step] {
			in.Push(now, simMedia(i, ssrc, receiver))
		}
		in.Tick()
		if group {
			if chunk, ok := in.mixer.MixChunk(); ok {
				if frame, ok := framer.Push(chunk); ok {
					_ = sink.WriteFrame(frame)
				}
			}
		}
		sink.read()
	}
	return sink
}

// One voice talking without pause for 5 minutes. Before, at 6% loss, both kinds of call had 46 holes a
// minute: the packets after the lost one waited 240 ms with the speaker empty.
func TestVoiceSurvivesLossAndJitter(t *testing.T) {
	for _, c := range []struct{ loss, jitterMs, holes, silent, cut float64 }{
		{0, 0, 1, 0.2, 0.1},
		{0, 15, 1, 0.2, 0.5},
		{0.02, 10, 1, 0.2, 0.5},
		{0.06, 10, 1, 0.2, 0.5},
		{0.10, 15, 2, 0.5, 0.5},
		{0.20, 20, 5, 1, 1},
	} {
		for _, group := range []bool{false, true} {
			s := simCall(group, c.loss, c.jitterMs)
			total := float64(s.reads * SampleRate / 100)
			holes, silent, cut := float64(s.holes)/5, 100*float64(s.hole)/total, 100*float64(s.cut)/total
			delay := float64(s.delay) / float64(s.reads) / 16
			t.Logf("loss %2.0f%% jitter %2.0f ms group %-5v: %5.1f holes/min, silent %4.1f%%, cut %4.1f%%, delay %3.0f ms",
				c.loss*100, c.jitterMs, group, holes, silent, cut, delay)
			if holes > c.holes || silent > c.silent || cut > c.cut || delay > 150 {
				t.Errorf("loss %v jitter %v group %v: too many holes, cuts or delay", c.loss, c.jitterMs, group)
			}
		}
	}
}

// The invented voice keeps the pitch, fades out and ends; the joins have no click.
func TestVoiceConcealerContinuesWithoutClick(t *testing.T) {
	var c voiceConcealer
	if c.Make(100) != nil {
		t.Fatal("invented voice without a past")
	}
	out := append([]float32(nil), c.Real(simVoice(0, FrameSamples))...)
	out = append(out, c.Make(FrameSamples)...)
	out = append(out, c.Real(simVoice(2, FrameSamples))...)
	limit := float32(0.3 * 2 * math.Pi * 140 / SampleRate * 3) // three times the steepest step of the voice
	for i := 1; i < len(out); i++ {
		if d := out[i] - out[i-1]; d > limit || d < -limit {
			t.Fatalf("step of %f at sample %d, limit %f", d, i, limit)
		}
	}
	if got := len(c.Make(10 * FrameSamples)); got != concealMax {
		t.Fatalf("invented %d samples, want %d", got, concealMax)
	}
	if c.Make(1) != nil || c.Fill(concealMax) != nil {
		t.Fatal("went past the limit")
	}
}

func TestVoiceConcealerKeepsSilenceSilent(t *testing.T) {
	var c voiceConcealer
	c.Real(make([]float32, FrameSamples))
	for _, v := range c.Make(FrameSamples) {
		if v != 0 {
			t.Fatal("silence became sound")
		}
	}
}

func TestReorderReleaseStopsAtNextHole(t *testing.T) {
	b, now := newAudioReorderBuffer(), time.Unix(1700000000, 0)
	for _, seq := range []uint16{10, 12, 14} { // 11 and 13 are missing
		b.Push(now, testAudioMedia(1, seq))
	}
	if got := b.Release("someone else"); len(got) != 0 {
		t.Fatalf("released %d packets of another participant", len(got))
	}
	for _, want := range []uint16{12, 14} {
		got := b.Release("")
		if len(got) != 1 || got[0].seq != want || got[0].gapBefore != 1 {
			t.Fatalf("released %v, want %d after a hole of 1", got, want)
		}
	}
	if !b.TooOldOrDuplicate(1, 13) {
		t.Fatal("a packet given up on was accepted later")
	}
}

// lockedSink is a speaker used by two goroutines that is always empty, the busiest case for the clock.
type lockedSink struct {
	mu      sync.Mutex
	samples int
}

func (s *lockedSink) WriteFrame(f []float32) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.samples += len(f)
	return nil
}
func (s *lockedSink) Close() error       { return nil }
func (s *lockedSink) QueuedSamples() int { return 0 }

// The receive loop and the clock run together, also while the call becomes a group (run with -race).
func TestInboundAudioLoopAndClockTogether(t *testing.T) {
	const packets, ssrc = 2000, 7
	sink := &lockedSink{}
	in, receiver := newSimInbound(sink, ssrc)
	stop, done := make(chan struct{}), make(chan struct{})
	go func() {
		defer close(done)
		for {
			select {
			case <-stop:
				return
			default:
				in.Tick()
				in.mixer.MixChunk()
			}
		}
	}()
	for i := range packets {
		if i == packets/2 {
			in.playoutMu.Lock()
			_ = in.playout.Drain(sink)
			in.mixing.Store(true)
			in.playoutMu.Unlock()
		}
		if i%9 != 4 {
			in.Push(time.Now(), simMedia(i, ssrc, receiver))
		}
	}
	close(stop)
	<-done
	in.Close()
	if sink.samples == 0 || in.count == 0 {
		t.Fatal("no voice was played")
	}
}
