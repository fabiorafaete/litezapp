package meowcaller

// LiteZapp: path of the received voice, from the reorder queue to the speaker (1:1) or to the
// participant mixer (group). It was inside the receive loop of engine_media.go; it is apart because
// the 10 ms clock also uses it: a packet held for an earlier one must not wait past the moment the
// speaker runs out of audio.

import (
	"sync"
	"sync/atomic"
	"time"

	"github.com/rs/zerolog"
)

type inboundAudio struct {
	mu        sync.Mutex // guards reorder, the decoding order and count; taken before playoutMu
	e         *engine
	call      *Call
	callID    string
	log       zerolog.Logger
	receivers *participantReceiveRegistry
	reorder   *audioReorderBuffer
	playout   *audioPlayoutBuffer
	playoutMu *sync.Mutex
	mixer     *participantAudioMixer
	mixing    *atomic.Bool
	count     uint64
}

// TooOldOrDuplicate is the check made before decrypting.
func (a *inboundAudio) TooOldOrDuplicate(ssrc uint32, seq uint16) bool {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.reorder.TooOldOrDuplicate(ssrc, seq)
}

// RetainReceivers forgets the streams of who left.
func (a *inboundAudio) RetainReceivers() {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.reorder.RetainReceivers(a.receivers.ActiveAudioReceivers())
}

// Push takes one authenticated packet and plays everything that is ready.
func (a *inboundAudio) Push(now time.Time, media unprotectedParticipantMedia) {
	a.mu.Lock()
	first := false
	packets, reordered := a.reorder.Push(now, media)
	if reordered && !a.mixing.Load() {
		a.playoutMu.Lock()
		a.playout.ObserveInstability()
		a.playoutMu.Unlock()
	}
	first = a.deliver(packets)
	a.mu.Unlock()
	if !first {
		return
	}
	a.log.Info().Msg("first RTP decoded from relay, inbound audio flowing")
	a.e.c.diag.Emit("meta", map[string]any{"event": "first_rtp_in", "call_id": a.callID})
	if a.call != nil {
		a.call.setPhase(CallPhaseActive)
		if fn := a.call.onReadyFn(); fn != nil {
			fn()
		}
	}
}

// deliver decodes the packets in order and sends them to playout. It tells if the first voice of the
// call was among them.
func (a *inboundAudio) deliver(packets []orderedAudioPacket) (first bool) {
	for _, item := range packets {
		audio, ok := a.receivers.DecodeOrderedAudio(item.media, item.gapBefore)
		if !ok {
			continue
		}
		ih := item.media.Header
		a.e.c.diag.Emit("rtp", map[string]any{
			"event": "in", "ssrc": audio.SSRC, "seq": ih.SequenceNumber,
			"ts": audio.Timestamp, "pt": ih.PayloadType, "marker": ih.Marker,
			"participant_id": audio.ParticipantID, "pid": audio.PID, "has_pid": audio.HasPID,
		})
		a.e.c.diag.Emit("media_in", map[string]any{
			"seq": ih.SequenceNumber, "samples": len(audio.PCM),
			"pcm_rms": rmsFloat32(audio.PCM), "participant_id": audio.ParticipantID,
		})
		a.play(audio, item.gapBefore)
		if a.count++; a.count == 1 {
			first = true
		}
	}
	return first
}

func (a *inboundAudio) play(audio decodedParticipantAudio, gapBefore int) {
	recovered := len(audio.Recovered)
	recoveredAt := func(i int) uint32 { return audio.Timestamp - uint32((recovered-i)*FrameSamples) }
	if !a.mixing.Load() {
		a.playoutMu.Lock()
		defer a.playoutMu.Unlock()
	}
	if a.mixing.Load() { // again: the call may have become a group while the lock was awaited
		for i, rec := range audio.Recovered {
			a.mixer.AddAt(audio.ParticipantID, recoveredAt(i), gapBefore, rec)
		}
		a.mixer.AddAt(audio.ParticipantID, audio.Timestamp, gapBefore, audio.PCM)
		return
	}
	_, sink := callPlayerSink(a.call)
	push := func(timestamp uint32, pcm []float32) {
		started, err := a.playout.Push(timestamp, pcm, sink)
		if err != nil {
			a.log.Warn().Err(err).Msg("failed to write timestamp-aligned WhatsApp audio")
		}
		if started {
			a.log.Info().Int("prefill_ms", a.playout.TargetMs()).Msg("started timestamp-aligned inbound audio playout")
		}
	}
	for i, rec := range audio.Recovered {
		push(recoveredAt(i), rec)
	}
	push(audio.Timestamp, audio.PCM)
}

// Tick runs every 10 ms. Whoever is about to run out of audio gets, in this order: what has already
// arrived, then what was held for a missing packet (given up on), then invented voice.
func (a *inboundAudio) Tick() {
	if a.mixing.Load() {
		for _, id := range a.mixer.Starving() {
			a.release(id)
		}
		return // MixChunk invents the voice of who is still without audio
	}
	_, sink := callPlayerSink(a.call)
	a.playoutMu.Lock()
	starving := a.playout.Starving(sink) && !a.playout.playPending(sink)
	a.playoutMu.Unlock()
	if !starving {
		return
	}
	a.release("")
	a.playoutMu.Lock()
	defer a.playoutMu.Unlock()
	if !a.mixing.Load() && a.playout.Starving(sink) && !a.playout.playPending(sink) {
		a.playout.conceal(sink)
	}
}

// release plays what is held for one participant ("" is everyone). It does not wait for the receive
// loop: if that is delivering audio, there is nothing to release.
func (a *inboundAudio) release(participantID string) {
	if !a.mu.TryLock() {
		return
	}
	defer a.mu.Unlock()
	a.deliver(a.reorder.Release(participantID))
}

// Close plays the rest when the media loop ends.
func (a *inboundAudio) Close() {
	a.mu.Lock()
	defer a.mu.Unlock()
	remaining := a.reorder.FlushAll()
	if a.mixing.Load() {
		return
	}
	a.playoutMu.Lock()
	defer a.playoutMu.Unlock()
	_, sink := callPlayerSink(a.call)
	for _, item := range remaining {
		if audio, ok := a.receivers.DecodeOrderedAudio(item.media, item.gapBefore); ok {
			_, _ = a.playout.Push(audio.Timestamp, audio.PCM, sink)
		}
	}
	_ = a.playout.Flush(sink)
}
