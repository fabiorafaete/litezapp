package rtp

import (
	"testing"
	"time"
)

func TestKeyframeNeededLastsUntilAnIntactIDR(t *testing.T) {
	now := time.Unix(1000, 0)
	var r H264ReorderingAssembler
	seq := uint16(1)
	push := func(payload ...byte) int {
		now = now.Add(33 * time.Millisecond)
		frames, _ := r.Push(now, seq, true, payload)
		seq++
		return len(frames)
	}
	if push(0x65, 1) != 1 || r.KeyframeNeeded() {
		t.Fatal("a healthy stream asks for a keyframe")
	}
	seq++ // lost packet
	for range 10 {
		push(0x41, 1)
	}
	if !r.KeyframeNeeded() {
		t.Fatal("the loss did not leave the stream waiting for a keyframe")
	}
	seq++ // a second loss while waiting
	for range 10 {
		if push(0x41, 1) != 0 || !r.KeyframeNeeded() {
			t.Fatal("stopped waiting without an IDR")
		}
	}
	if push(0x65, 2) != 1 || r.KeyframeNeeded() {
		t.Fatal("an intact IDR did not end the wait")
	}
}
