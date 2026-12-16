package meowcaller

// LiteZapp: puts audio packets back in order before decoding. It is used instead of
// lateAudioFilter (audio_late_filter.go, kept as upstream has it), which drops them.

import "time"

const (
	// LiteZapp: buffer curto de reordenação (até 3 quadros = 180 ms) por SSRC,
	// entregando pacotes fora de ordem na sequência exata ao decodificador MLow.
	audioReorderMaxFrames = 3
	audioReorderMaxWait   = 185 * time.Millisecond
)

type heldAudioPacket struct {
	seq      uint16
	received time.Time
	media    unprotectedParticipantMedia
}

type orderedAudioPacket struct {
	seq       uint16
	gapBefore int
	media     unprotectedParticipantMedia
}

type audioStreamReorder struct {
	receiver    *participantAudioReceiver // LiteZapp: whose stream this is; a participant that left and came back has a new one
	expected    uint16
	hasExpected bool
	held        [audioReorderMaxFrames + 1]heldAudioPacket
	heldLen     int
}

// audioReorderBuffer holds up to audioReorderMaxFrames out-of-order authenticated
// audio RTP packets per SSRC sorted by 16-bit SequenceNumber before MLow decoding,
// while immediately rejecting duplicates and packets already past the playout point.
// LiteZapp: substitui o descarte imediato de pacotes fora de ordem por reordenação leve.
type audioReorderBuffer struct {
	streams map[uint32]*audioStreamReorder
	out     []orderedAudioPacket
}

func newAudioReorderBuffer() *audioReorderBuffer {
	return &audioReorderBuffer{
		streams: make(map[uint32]*audioStreamReorder, 4),
		out:     make([]orderedAudioPacket, 0, audioReorderMaxFrames+2),
	}
}

// TooOldOrDuplicate performs a fast pre-SRTP check to drop packets that have already
// been played/skipped or are duplicates of packets currently waiting in the reorder queue.
func (b *audioReorderBuffer) TooOldOrDuplicate(ssrc uint32, seq uint16) bool {
	st := b.streams[ssrc]
	if st == nil || !st.hasExpected {
		return false
	}
	diff := int16(seq - st.expected)
	if diff < 0 && diff > -lateAudioWindow {
		return true
	}
	if diff > 0 && diff < lateAudioWindow {
		for i := 0; i < st.heldLen; i++ {
			if st.held[i].seq == seq {
				return true
			}
		}
	}
	return false
}

// Push inserts an authenticated audio packet into the SSRC's reorder window and
// returns any packets ready for sequential MLow decoding. reordered reports whether
// out-of-order arrival was observed on this packet.
func (b *audioReorderBuffer) Push(now time.Time, media unprotectedParticipantMedia) (released []orderedAudioPacket, reordered bool) {
	b.out = b.out[:0]
	ssrc := media.Header.Ssrc
	seq := media.Header.SequenceNumber

	st := b.streams[ssrc]
	if st == nil {
		st = &audioStreamReorder{receiver: media.receiver}
		b.streams[ssrc] = st
	}
	if !st.hasExpected {
		st.hasExpected = true
		st.expected = seq + 1
		b.out = append(b.out, orderedAudioPacket{seq: seq, media: media})
		return b.out, false
	}

	diff := int16(seq - st.expected)
	// Stream restart on the same SSRC (jump > ~15 s backward or forward).
	if diff <= -lateAudioWindow || diff >= lateAudioWindow {
		st.flushHeld(&b.out)
		st.expected = seq + 1
		b.out = append(b.out, orderedAudioPacket{seq: seq, media: media})
		return b.out, false
	}
	if diff < 0 {
		return nil, false
	}
	if diff == 0 {
		b.out = append(b.out, orderedAudioPacket{seq: seq, media: media})
		st.expected = seq + 1
		st.drainContiguous(&b.out)
		st.drainExpired(now, &b.out)
		return b.out, false
	}

	// Out-of-order future packet (0 < diff < lateAudioWindow): insert sorted by SequenceNumber.
	for i := 0; i < st.heldLen; i++ {
		if st.held[i].seq == seq {
			return nil, false
		}
	}
	pos := st.heldLen
	for i := 0; i < st.heldLen; i++ {
		if diff < int16(st.held[i].seq-st.expected) {
			pos = i
			break
		}
	}
	copy(st.held[pos+1:st.heldLen+1], st.held[pos:st.heldLen])
	st.held[pos] = heldAudioPacket{seq: seq, received: now, media: media}
	st.heldLen++

	st.drainOverflowOrExpired(now, &b.out)
	return b.out, true
}

// FlushAll drains any remaining buffered packets across all SSRCs in sequence order
// when the media loop shuts down.
func (b *audioReorderBuffer) FlushAll() []orderedAudioPacket {
	b.out = b.out[:0]
	for _, st := range b.streams {
		st.flushHeld(&b.out)
	}
	return b.out
}

// Release gives up on the packet a participant's held audio is waiting for ("" is everyone) and returns
// the held packets up to the next hole. It is for when the speaker has nothing else to play.
func (b *audioReorderBuffer) Release(participantID string) []orderedAudioPacket {
	b.out = b.out[:0]
	for _, st := range b.streams {
		if st.heldLen > 0 && (participantID == "" || st.held[0].media.ParticipantID == participantID) {
			st.skipGap(&b.out)
		}
	}
	return b.out
}

// Retain (LiteZapp) remove o estado de sequência de SSRCs que saíram do roster ativo,
// garantindo que um participante que sai e reingressa com o mesmo SSRC não tenha pacotes
// descartados por janela antiga.
func (b *audioReorderBuffer) Retain(activeSSRCs []uint32) {
	if len(b.streams) == 0 {
		return
	}
	keep := make(map[uint32]struct{}, len(activeSSRCs))
	for _, ssrc := range activeSSRCs {
		keep[ssrc] = struct{}{}
	}
	for ssrc := range b.streams {
		if _, ok := keep[ssrc]; !ok {
			delete(b.streams, ssrc)
		}
	}
}

// RetainReceivers (LiteZapp) é o Retain por participante: descarta só o estado de quem saiu, inclusive de
// quem saiu e voltou com o mesmo SSRC entre dois pacotes recebidos. Os demais não são tocados.
func (b *audioReorderBuffer) RetainReceivers(active map[uint32]*participantAudioReceiver) {
	for ssrc, st := range b.streams {
		if receiver, ok := active[ssrc]; !ok || receiver != st.receiver {
			delete(b.streams, ssrc)
		}
	}
}

func (st *audioStreamReorder) popFront() heldAudioPacket {
	front := st.held[0]
	copy(st.held[:st.heldLen-1], st.held[1:st.heldLen])
	st.held[st.heldLen-1] = heldAudioPacket{}
	st.heldLen--
	return front
}

func (st *audioStreamReorder) drainContiguous(out *[]orderedAudioPacket) {
	for st.heldLen > 0 && st.held[0].seq == st.expected {
		next := st.popFront()
		*out = append(*out, orderedAudioPacket{seq: next.seq, media: next.media})
		st.expected++
	}
}

// skipGap delivers the first held packet, with the size of the hole before it, and those that follow it.
func (st *audioStreamReorder) skipGap(out *[]orderedAudioPacket) {
	front := st.popFront()
	gap := max(int(int16(front.seq-st.expected)), 0)
	*out = append(*out, orderedAudioPacket{seq: front.seq, gapBefore: gap, media: front.media})
	st.expected = front.seq + 1
	st.drainContiguous(out)
}

func (st *audioStreamReorder) drainExpired(now time.Time, out *[]orderedAudioPacket) {
	if now.IsZero() {
		return
	}
	for st.heldLen > 0 && !st.held[0].received.IsZero() && now.Sub(st.held[0].received) >= audioReorderMaxWait {
		st.skipGap(out)
	}
}

func (st *audioStreamReorder) drainOverflowOrExpired(now time.Time, out *[]orderedAudioPacket) {
	for st.heldLen > 0 {
		expired := !now.IsZero() && !st.held[0].received.IsZero() && now.Sub(st.held[0].received) >= audioReorderMaxWait
		if st.heldLen <= audioReorderMaxFrames && !expired {
			break
		}
		st.skipGap(out)
	}
}

func (st *audioStreamReorder) flushHeld(out *[]orderedAudioPacket) {
	for st.heldLen > 0 {
		st.skipGap(out)
	}
}
