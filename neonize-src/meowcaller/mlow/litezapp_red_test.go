package mlow

// LiteZapp: tests of DecodeRedundant.

import (
	"encoding/hex"
	"testing"
)

// TestDecodeRedundantRecoversLostPrecedingFrame verifies that when SetRedundancy(1) is
// enabled and 1 preceding RTP packet was missed, DecodeRedundant recovers the redundant
// block in exact chronological order, matching a loss-free sequential decode.
func TestDecodeRedundantRecoversLostPrecedingFrame(t *testing.T) { // LiteZapp
	var hexFrames []string
	loadJSON(t, "inbound_capture_frames.json", &hexFrames)

	var active [][]byte
	for _, hf := range hexFrames {
		fb, err := hex.DecodeString(hf)
		if err != nil {
			t.Fatalf("bad hex frame: %v", err)
		}
		if len(fb) > 4 && len(fb) < 255 && fb[0] != 0x92 {
			active = append(active, fb)
			if len(active) == 3 {
				break
			}
		}
	}
	if len(active) < 3 {
		t.Fatalf("expected at least 3 active MLow frames in capture, got %d", len(active))
	}

	refDec := NewMlowDecoder()
	ref0 := refDec.Decode(active[0])
	ref1 := refDec.Decode(active[1])
	ref2 := refDec.Decode(active[2])

	redDec := NewMlowDecoder()
	redDec.SetRedundancy(1)
	// Packet 0 arrives with no redundant block: [0x00] + active[0].
	pkt0 := append([]byte{0x00}, active[0]...)
	rec0, main0 := redDec.DecodeRedundant(pkt0, 0)
	if len(rec0) != 0 || len(main0) != len(ref0) {
		t.Fatalf("pkt0 decode = (rec=%d, main=%d), want (0, %d)", len(rec0), len(main0), len(ref0))
	}
	// Packet 1 is lost on the network; Packet 2 arrives carrying active[1] as redundant + active[2] as main.
	pkt2 := []byte{0x81, byte(len(active[1])), 0x00}
	pkt2 = append(pkt2, active[1]...)
	pkt2 = append(pkt2, active[2]...)

	rec2, main2 := redDec.DecodeRedundant(pkt2, 1)
	if len(rec2) != 1 {
		t.Fatalf("recovered count = %d, want 1", len(rec2))
	}
	for i := range ref1 {
		if rec2[0][i] != ref1[i] {
			t.Fatalf("recovered sample[%d] = %f, want %f", i, rec2[0][i], ref1[i])
		}
	}
	for i := range ref2 {
		if main2[i] != ref2[i] {
			t.Fatalf("main sample[%d] = %f, want %f", i, main2[i], ref2[i])
		}
	}
}
