package meowcaller

// LiteZapp: adaptive prefill target of the 1:1 playout buffer (audio_playout.go).

const (
	// LiteZapp: alvo adaptativo leve de reprodução — inicia em 1 quadro (60 ms) em rede limpa,
	// sobe para 2 ou 3 quadros (120–180 ms) sob pacotes fora de ordem/perda e retorna a 1 quadro
	// após ~3 s de estabilidade (mantendo o teto de 240 ms com rampa de 5 ms no malgo).
	audioPlayoutMinPrefillFrames  = 1
	audioPlayoutMaxPrefillFrames  = 3
	audioPlayoutStableDecayFrames = 50
	audioPlayoutQuietRMSThreshold = 0.015
)

// TargetFrames returns the current adaptive prefill/cushion target in 60 ms frames (1..3).
func (p *audioPlayoutBuffer) TargetFrames() int {
	if p.targetFrames < audioPlayoutMinPrefillFrames {
		return audioPlayoutMinPrefillFrames
	}
	return p.targetFrames
}

// TargetSamples returns the current adaptive prefill target in PCM samples.
func (p *audioPlayoutBuffer) TargetSamples() int {
	return p.TargetFrames() * FrameSamples
}

// TargetMs returns the current adaptive prefill target in milliseconds (60, 120, or 180).
func (p *audioPlayoutBuffer) TargetMs() int {
	return p.TargetSamples() * 1000 / SampleRate
}

// ObserveInstability bumps the adaptive playout target up by one frame (up to 3 frames / 180 ms)
// whenever out-of-order packets or isolated packet losses are observed, and resets the decay timer.
// LiteZapp: expansão automática da pré-carga/folga ao detectar oscilação de rede.
func (p *audioPlayoutBuffer) ObserveInstability() {
	if p.targetFrames < audioPlayoutMinPrefillFrames {
		p.targetFrames = audioPlayoutMinPrefillFrames
	}
	if p.targetFrames < audioPlayoutMaxPrefillFrames {
		p.targetFrames++
	}
	p.cleanFrames = 0
}

func isQuietAudioFrame(pcm []float32) bool {
	if len(pcm) == 0 {
		return true
	}
	var sumSq float64
	for _, s := range pcm {
		v := float64(s)
		sumSq += v * v
	}
	return sumSq/float64(len(pcm)) <= audioPlayoutQuietRMSThreshold*audioPlayoutQuietRMSThreshold
}

// playoutMargin is how much audio the speaker must still have when more is provided: 30 ms covers the
// 10 ms clock and the 10 ms the device takes at a time.
const playoutMargin = 3 * SampleRate / 100

// QueuedAudioSink is an AudioSink that tells how many samples it has not played yet. Without it, holes
// are only filled when the next packet arrives.
type QueuedAudioSink interface {
	AudioSink
	QueuedSamples() int
}

// Starving tells that the speaker is about to run out of audio.
func (p *audioPlayoutBuffer) Starving(sink AudioSink) bool {
	queue, ok := sink.(QueuedAudioSink)
	return ok && p.started && queue.QueuedSamples() < playoutMargin
}

// write sends real audio to the speaker, joined to the invented voice before it, if any.
func (p *audioPlayoutBuffer) write(pcm []float32, sink AudioSink) error {
	return sink.WriteFrame(p.voice.Real(pcm))
}

// playPending plays the newest frame, which normally waits for the next packet to tell its length.
// The speaker is running out, so it goes now; false when there is none.
func (p *audioPlayoutBuffer) playPending(sink AudioSink) bool {
	if p.pending == nil || p.pendingPlayed {
		return false
	}
	p.pendingPlayed = true
	pcm := p.pending.pcm
	if p.write(pcm, sink) == nil && p.cushionFrames < p.targetFrames && isQuietAudioFrame(pcm) {
		p.cushionFrames++
		_ = p.write(pcm, sink)
	}
	return true
}

// conceal invents 20 ms of voice, until the limit of voiceConcealer.
func (p *audioPlayoutBuffer) conceal(sink AudioSink) {
	if made := p.voice.Make(SampleRate / 50); len(made) > 0 {
		_ = sink.WriteFrame(made)
	}
}

// advance plays the frame whose length is now known (unless it went out early) and fills the hole up to
// the next one. The cushion grows or shrinks by one frame only in quiet stretches, never inside speech.
func (p *audioPlayoutBuffer) advance(ready []float32, delta int, played bool, sink AudioSink) error {
	if !played {
		steady := delta == FrameSamples && p.cushionFrames != p.targetFrames && isQuietAudioFrame(ready)
		if steady && p.cushionFrames > p.targetFrames {
			p.cushionFrames--
			return nil
		}
		if err := p.write(ready, sink); err != nil {
			return err
		}
		if steady {
			p.cushionFrames++
			return p.write(ready, sink)
		}
	}
	// A packet with several frames already covers its interval. Longer holes were filled by the clock.
	if missing := delta - len(ready); missing > 0 && delta >= 2*FrameSamples && delta < 4*FrameSamples {
		if made := p.voice.Fill(missing); len(made) > 0 {
			return sink.WriteFrame(made)
		}
	}
	return nil
}
