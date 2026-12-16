package meowcaller

import (
	"math"
	"slices"
)

// LiteZapp: soft limiter for the participant mixer. One voice (|x| <= softLimitKnee) passes
// unchanged; a sum of several voices above the knee is compressed smoothly toward ±1 instead
// of being clipped flat, which distorted when several people talked at once.
const softLimitKnee = 0.9

func softLimit(x float32) float32 {
	a := math.Abs(float64(x))
	if a <= softLimitKnee {
		return x
	}
	room := 1 - softLimitKnee
	y := softLimitKnee + room*math.Tanh((a-softLimitKnee)/room)
	if x < 0 {
		return float32(-y)
	}
	return float32(y)
}

// insertSortedID inserts id into the sorted ids, keeping the mixer's summing order stable.
func insertSortedID(ids []string, id string) []string {
	i, found := slices.BinarySearch(ids, id)
	if found {
		return ids
	}
	return slices.Insert(ids, i, id)
}

const (
	participantAudioMixerMaxPacket = 8 * FrameSamples // LiteZapp: longest packet the limit grows for
)

// limit (LiteZapp) is how much audio a stream may keep. Phones put several 60 ms frames in one
// packet when the camera is on; with the fixed limit, part of each long packet was dropped.
func (q *participantAudioMixQueue) limit() int {
	return max(participantAudioMixerMaxSamples, 2*q.longest+FrameSamples)
}

// dropFadeSamples is the length of the crossfade over a cut: 5 ms.
const dropFadeSamples = SampleRate / 200

// dropOldest (LiteZapp) removes the n oldest samples, in place. While the stream plays, the audio
// due next fades into the audio that is kept; joined edge to edge, the cut was heard as a click.
func (q *participantAudioMixQueue) dropOldest(n int) {
	if q.started {
		fade := min(dropFadeSamples, n, len(q.pending)-n)
		for i := range fade {
			w := float32(i+1) / float32(fade+1)
			q.pending[n+i] = q.pending[i]*(1-w) + q.pending[n+i]*w
		}
	}
	q.pending = q.pending[:copy(q.pending, q.pending[n:])]
}

// AddAt is Add for a packet with a known place in time: after lost packets (gapBefore), the hole is
// filled first, so the queue does not shrink by one frame at each loss.
func (m *participantAudioMixer) AddAt(participantID string, timestamp uint32, gapBefore int, pcm []float32) {
	m.mu.Lock()
	if queue := m.streams[participantID]; queue != nil && queue.hasEnd && gapBefore > 0 {
		if missing := int(int32(timestamp - queue.endTS)); missing > 0 && missing < audioPlayoutMaxGapSamples {
			made := queue.voice.Fill(missing)
			if room := queue.limit() - len(queue.pending); len(made) <= room {
				queue.pending = append(queue.pending, made...)
			}
		}
	}
	m.mu.Unlock()
	if !m.Add(participantID, pcm) {
		return
	}
	m.mu.Lock()
	if queue := m.streams[participantID]; queue != nil {
		queue.endTS, queue.hasEnd = timestamp+uint32(len(pcm)), true
	}
	m.mu.Unlock()
}

// Starving returns who is playing and has no audio for the next 10 ms.
func (m *participantAudioMixer) Starving() (ids []string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, id := range m.order {
		if q := m.streams[id]; q.started && len(q.pending) < participantAudioMixChunkSamples {
			ids = append(ids, id)
		}
	}
	return ids
}

// conceal completes the next 10 ms with invented voice; false when its 120 ms are over.
func (q *participantAudioMixQueue) conceal() bool {
	made := q.voice.Make(participantAudioMixChunkSamples - len(q.pending))
	if len(made) == 0 {
		return false
	}
	q.pending = append(q.pending, made...)
	if short := participantAudioMixChunkSamples - len(q.pending); short > 0 {
		q.pending = append(q.pending, make([]float32, short)...)
	}
	return true
}
