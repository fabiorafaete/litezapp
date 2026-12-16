package meowcaller

const (
	audioPlayoutPrefillSamples = 2 * FrameSamples
	audioPlayoutMaxGapSamples  = 2 * SampleRate
)

type audioPlayoutFrame struct {
	timestamp uint32
	pcm       []float32
}

// audioPlayoutBuffer converts packet-oriented decoder output into a continuous
// RTP-timestamped PCM stream with a lightweight adaptive jitter target (60–180 ms).
type audioPlayoutBuffer struct {
	pending        *audioPlayoutFrame
	prefill        [][]float32
	prefillSamples int
	started        bool
	targetFrames   int
	cushionFrames  int
	cleanFrames    int
	voice          voiceConcealer // LiteZapp
	pendingPlayed  bool           // LiteZapp: pending went out early; it is kept for its timestamp
}

func newAudioPlayoutBuffer() *audioPlayoutBuffer {
	return &audioPlayoutBuffer{targetFrames: audioPlayoutMinPrefillFrames}
}

func (p *audioPlayoutBuffer) Push(timestamp uint32, frame []float32, sink AudioSink) (startedNow bool, err error) {
	if p.targetFrames < audioPlayoutMinPrefillFrames {
		p.targetFrames = audioPlayoutMinPrefillFrames
	}
	if p.pending == nil {
		p.pending = &audioPlayoutFrame{timestamp: timestamp, pcm: frame}
		return false, nil
	}

	delta := timestamp - p.pending.timestamp
	if delta == 0 || delta > audioPlayoutMaxGapSamples {
		p.reset(timestamp, frame)
		return false, nil
	}

	if int(delta) >= 2*FrameSamples && int(delta) < 4*FrameSamples {
		p.ObserveInstability()
	} else if int(delta) == FrameSamples && p.targetFrames > audioPlayoutMinPrefillFrames {
		p.cleanFrames++
		if p.cleanFrames >= audioPlayoutStableDecayFrames {
			p.cleanFrames = 0
			p.targetFrames--
		}
	}

	ready := alignAudioFrame(p.pending.pcm, int(delta))
	played := p.pendingPlayed // LiteZapp: the clock may have played it already
	p.pendingPlayed = false
	p.pending = &audioPlayoutFrame{timestamp: timestamp, pcm: frame}
	if p.started && sink != nil {
		return false, p.advance(ready, int(delta), played, sink) // LiteZapp: litezapp_playout.go
	}
	if p.started {
		p.started = false
		p.prefill = nil
		p.prefillSamples = 0
		p.cushionFrames = 0
	}

	p.prefill = append(p.prefill, ready)
	p.prefillSamples += len(ready)
	for p.prefillSamples > audioPlayoutMaxGapSamples && len(p.prefill) > 1 {
		p.prefillSamples -= len(p.prefill[0])
		p.prefill = p.prefill[1:]
	}
	if sink == nil || p.prefillSamples < p.TargetSamples() {
		return false, nil
	}

	writtenSamples := 0
	for len(p.prefill) > 0 {
		buffered := p.prefill[0]
		if err = p.write(buffered, sink); err != nil {
			return false, err
		}
		writtenSamples += len(buffered)
		p.prefillSamples -= len(buffered)
		p.prefill = p.prefill[1:]
	}
	p.started = true
	p.cushionFrames = max(writtenSamples/FrameSamples, audioPlayoutMinPrefillFrames)
	p.prefill = nil
	return true, nil
}

func (p *audioPlayoutBuffer) Flush(sink AudioSink) error {
	if !p.started || p.pending == nil || p.pendingPlayed || sink == nil {
		return nil
	}
	err := p.write(p.pending.pcm, sink)
	p.pending = nil
	return err
}

func (p *audioPlayoutBuffer) Drain(sink AudioSink) error {
	// Source of truth: https://github.com/purpshell/meowcaller/blob/fabad4acce2147da4e40c1e8c6a1643053ae8c59/datasheets/group-audio-mixer.md#L20-L27
	frames := append([][]float32(nil), p.prefill...)
	if p.pending != nil && !p.pendingPlayed {
		frames = append(frames, p.pending.pcm)
	}
	p.pending = nil
	p.pendingPlayed = false
	p.prefill = nil
	p.prefillSamples = 0
	p.started = false
	p.cushionFrames = 0
	if sink == nil {
		return nil
	}
	for _, frame := range frames {
		if err := p.write(frame, sink); err != nil {
			return err
		}
	}
	return nil
}

func (p *audioPlayoutBuffer) reset(timestamp uint32, frame []float32) {
	p.pending = &audioPlayoutFrame{timestamp: timestamp, pcm: frame}
	p.pendingPlayed = false
	p.prefill = nil
	p.prefillSamples = 0
	p.started = false
	p.cushionFrames = 0
}

func alignAudioFrame(frame []float32, samples int) []float32 {
	// Real-time sinks advance while no packets arrive. Preserve a
	// decoder's natural multi-frame output, but do not replay an elapsed RTP gap
	// as queued silence when the next packet finally arrives.
	maxSamples := max(len(frame), FrameSamples)
	if samples > maxSamples {
		samples = maxSamples
	}
	if samples == len(frame) {
		return frame
	}
	aligned := make([]float32, samples)
	copy(aligned, frame)
	return aligned
}
