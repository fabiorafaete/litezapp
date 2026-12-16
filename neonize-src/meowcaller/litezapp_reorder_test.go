package meowcaller

import (
	"reflect"
	"testing"
	"time"

	"github.com/purpshell/meowcaller/rtp"
)

func testAudioMedia(ssrc uint32, seq uint16) unprotectedParticipantMedia {
	return unprotectedParticipantMedia{
		Header: rtp.RtpHeader{
			Ssrc:           ssrc,
			SequenceNumber: seq,
			Timestamp:      uint32(seq) * FrameSamples,
		},
	}
}

func extractOrderedSeqs(pkts []orderedAudioPacket) []uint16 {
	seqs := make([]uint16, len(pkts))
	for i, p := range pkts {
		seqs[i] = p.seq
	}
	return seqs
}

func TestAudioReorderBufferDeliversOutOfOrderPacketsInSequence(t *testing.T) { // LiteZapp
	buf := newAudioReorderBuffer()
	base := time.Unix(1000, 0)

	// Arrival order: 100, 102, 104, 103, 101 (3 out-of-order frames held: 102, 103, 104).
	rel, reord := buf.Push(base, testAudioMedia(1, 100))
	if reord || !reflect.DeepEqual(extractOrderedSeqs(rel), []uint16{100}) {
		t.Fatalf("push 100 = (%v, %v), want ([100], false)", extractOrderedSeqs(rel), reord)
	}

	for i, seq := range []uint16{102, 104, 103} {
		rel, reord = buf.Push(base.Add(time.Duration(i+1)*20*time.Millisecond), testAudioMedia(1, seq))
		if !reord || len(rel) != 0 {
			t.Fatalf("push %d = (%v, %v), want ([], true)", seq, extractOrderedSeqs(rel), reord)
		}
	}

	// Duplicate of held frame 103 must be flagged before SRTP.
	if !buf.TooOldOrDuplicate(1, 103) {
		t.Fatal("duplicate of held seq 103 not detected")
	}

	// Missing 101 arrives -> releases 101, 102, 103, 104 in exact order with zero gaps.
	rel, reord = buf.Push(base.Add(70*time.Millisecond), testAudioMedia(1, 101))
	if reord || !reflect.DeepEqual(extractOrderedSeqs(rel), []uint16{101, 102, 103, 104}) {
		t.Fatalf("push 101 = (%v, %v), want ([101 102 103 104], false)", extractOrderedSeqs(rel), reord)
	}
	for _, item := range rel {
		if item.gapBefore != 0 {
			t.Fatalf("seq %d had unexpected gapBefore=%d", item.seq, item.gapBefore)
		}
	}

	// Truly old/already-played packets and duplicates must now be rejected.
	for _, oldSeq := range []uint16{100, 101, 104} {
		if !buf.TooOldOrDuplicate(1, oldSeq) {
			t.Fatalf("already played seq %d not rejected as old/duplicate", oldSeq)
		}
	}
	if buf.TooOldOrDuplicate(2, 5) {
		t.Fatal("independent SSRC packet falsely reported as old")
	}
}

func TestAudioReorderBufferHandles16BitSequenceWrap(t *testing.T) { // LiteZapp
	buf := newAudioReorderBuffer()
	base := time.Unix(2000, 0)

	// Arrival across wrap-around: 65534, 0, 1, 65535.
	rel, _ := buf.Push(base, testAudioMedia(7, 65534))
	if !reflect.DeepEqual(extractOrderedSeqs(rel), []uint16{65534}) {
		t.Fatalf("push 65534 = %v, want [65534]", extractOrderedSeqs(rel))
	}
	if rel, reord := buf.Push(base.Add(15*time.Millisecond), testAudioMedia(7, 0)); !reord || len(rel) != 0 {
		t.Fatalf("push 0 = (%v, %v), want ([], true)", extractOrderedSeqs(rel), reord)
	}
	if rel, reord := buf.Push(base.Add(30*time.Millisecond), testAudioMedia(7, 1)); !reord || len(rel) != 0 {
		t.Fatalf("push 1 = (%v, %v), want ([], true)", extractOrderedSeqs(rel), reord)
	}
	rel, reord := buf.Push(base.Add(45*time.Millisecond), testAudioMedia(7, 65535))
	if reord || !reflect.DeepEqual(extractOrderedSeqs(rel), []uint16{65535, 0, 1}) {
		t.Fatalf("push 65535 = (%v, %v), want ([65535 0 1], false)", extractOrderedSeqs(rel), reord)
	}
	if !buf.TooOldOrDuplicate(7, 65535) || !buf.TooOldOrDuplicate(7, 0) {
		t.Fatal("wrapped packets behind expected=2 not reported as old")
	}
}

func TestAudioReorderBufferAdvancesPastGenuineLossAfterMaxFrames(t *testing.T) { // LiteZapp
	buf := newAudioReorderBuffer()
	base := time.Unix(3000, 0)

	_, _ = buf.Push(base, testAudioMedia(1, 50))
	// Packet 51 is genuinely lost; 52, 53, 54 fill the 3-frame window; 55 overflows and releases 52..55.
	for i, seq := range []uint16{52, 53, 54} {
		rel, _ := buf.Push(base.Add(time.Duration(i+1)*30*time.Millisecond), testAudioMedia(1, seq))
		if len(rel) != 0 {
			t.Fatalf("premature release on seq %d: %v", seq, extractOrderedSeqs(rel))
		}
	}
	rel, reord := buf.Push(base.Add(120*time.Millisecond), testAudioMedia(1, 55))
	if !reord || !reflect.DeepEqual(extractOrderedSeqs(rel), []uint16{52, 53, 54, 55}) {
		t.Fatalf("overflow push 55 = (%v, %v), want ([52 53 54 55], true)", extractOrderedSeqs(rel), reord)
	}
	if rel[0].gapBefore != 1 {
		t.Fatalf("seq 52 gapBefore = %d, want 1", rel[0].gapBefore)
	}
	// Late packet 51 arriving after playout already advanced to 56 must now be dropped.
	if !buf.TooOldOrDuplicate(1, 51) {
		t.Fatal("expired lost seq 51 not dropped after window advanced")
	}
}

func TestAudioReorderBufferFollowsStreamRestart(t *testing.T) { // LiteZapp
	buf := newAudioReorderBuffer()
	base := time.Unix(4000, 0)

	_, _ = buf.Push(base, testAudioMedia(1, 30000))
	if buf.TooOldOrDuplicate(1, 1000) {
		t.Fatal("restarted stream far behind last packet reported as old")
	}
	rel, _ := buf.Push(base.Add(60*time.Millisecond), testAudioMedia(1, 1000))
	if !reflect.DeepEqual(extractOrderedSeqs(rel), []uint16{1000}) {
		t.Fatalf("restart push 1000 = %v, want [1000]", extractOrderedSeqs(rel))
	}
	if buf.TooOldOrDuplicate(1, 1001) {
		t.Fatal("restarted stream next packet reported as old")
	}
}
