package meowcaller

// LiteZapp: fills short holes in a received voice, as WebRTC's NetEQ does ("expand" and "merge").
// Local to the receiver: nothing changes in what is sent or asked of the other side.

import "math"

const (
	concealHistory  = FrameSamples                  // 60 ms of past voice: enough to find the pitch
	concealWindow   = SampleRate / 50               // 20 ms compared while looking for the pitch
	concealMinLag   = SampleRate / 400              // 400 Hz, the highest voice pitch looked for
	concealMaxLag   = SampleRate / 50               // 50 Hz, the lowest
	concealFull     = SampleRate / 50               // 20 ms at full level, then fading out
	concealMax      = 2 * FrameSamples              // 120 ms: past this, silence is better than a drone
	concealFade     = SampleRate / 200              // 5 ms to join invented and real voice
	concealVoiced   = 0.5                           // similarity from which the sound has a pitch
	concealSilence2 = 1e-6 * float64(concealWindow) // energy under which there is nothing to repeat
)

// voiceConcealer continues one voice for up to 120 ms when its audio is missing.
type voiceConcealer struct {
	past  []float32 // last concealHistory samples of the voice
	cycle []float32 // what is repeated; nil until a hole starts
	step  float32   // jump between the past and the cycle, spread over concealFade
	made  int       // samples invented since the last real one
}

// Real takes the next real audio and returns it ready to play: after a hole, it fades in from the
// invented voice. The slice received is not changed.
func (c *voiceConcealer) Real(pcm []float32) []float32 {
	if c.made > 0 {
		n := min(concealFade, len(pcm))
		joined := append([]float32(nil), pcm...)
		for i := range n {
			w := float32(i+1) / float32(n+1)
			joined[i] = c.sample(c.made+i)*(1-w) + pcm[i]*w
		}
		pcm = joined
	}
	c.made, c.cycle = 0, nil
	if len(pcm) >= concealHistory {
		c.past = append(c.past[:0], pcm[len(pcm)-concealHistory:]...)
		return pcm
	}
	if extra := len(c.past) + len(pcm) - concealHistory; extra > 0 {
		c.past = c.past[:copy(c.past, c.past[extra:])]
	}
	c.past = append(c.past, pcm...)
	return pcm
}

// Make invents the next n samples, fewer when the 120 ms are over, none without a past.
func (c *voiceConcealer) Make(n int) []float32 {
	n = min(n, concealMax-c.made)
	if n <= 0 || len(c.past) < concealMaxLag+concealWindow {
		return nil
	}
	if c.cycle == nil {
		c.start()
	}
	out := make([]float32, n)
	for i := range out {
		out[i] = c.sample(c.made + i)
	}
	c.made += n
	return out
}

// Fill is Make for a hole of known size: what was already invented for it counts.
func (c *voiceConcealer) Fill(missing int) []float32 {
	return c.Make(min(missing, concealMax) - c.made)
}

func (c *voiceConcealer) sample(i int) float32 {
	if i >= concealMax || len(c.cycle) == 0 {
		return 0
	}
	v := c.cycle[i%len(c.cycle)]
	if i < concealFade {
		v += c.step * (1 - float32(i+1)/concealFade)
	}
	if i > concealFull {
		v *= float32(concealMax-i) / (concealMax - concealFull)
	}
	return v
}

// start picks the piece of the past to repeat: one pitch period, or 20 ms when there is no pitch.
func (c *voiceConcealer) start() {
	end := len(c.past)
	recent := c.past[end-concealWindow:]
	lag, best := concealMaxLag, 0.0
	for try := concealMinLag; try <= concealMaxLag; try++ {
		earlier := c.past[end-concealWindow-try : end-try]
		var product, a, b float64
		for i, v := range recent {
			w := earlier[i]
			product += float64(v) * float64(w)
			a += float64(v) * float64(v)
			b += float64(w) * float64(w)
		}
		if a < concealSilence2 || b < concealSilence2 {
			continue
		}
		// The small margin keeps the shortest period instead of one of its multiples.
		if like := product / math.Sqrt(a*b); like > best+0.02 {
			best, lag = like, try
		}
	}
	if best < concealVoiced {
		lag = concealMaxLag
	}
	c.cycle = append([]float32(nil), c.past[end-lag:]...)
	c.step = c.past[end-1] - c.past[end-lag-1]
	// The end of the cycle turns into what came before its start, so repeating it has no click.
	n := min(concealFade, lag/4, end-lag)
	for i := range n {
		w := float32(i+1) / float32(n)
		c.cycle[lag-n+i] = c.cycle[lag-n+i]*(1-w) + c.past[end-lag-n+i]*w
	}
}
