package mlow

import (
	"bytes"
	"math"
	"testing"
)

func TestSplitMultiframe(t *testing.T) {
	seq := func(n int) []byte {
		b := make([]byte, n)
		for i := range b {
			b[i] = byte(i)
		}
		return b
	}
	for _, tc := range []struct {
		name   string
		packet []byte
		want   []int // nil = refused
	}{
		{"two frames", append([]byte{0x92, 2, 10}, seq(25)...), []int{10, 15}},
		{"two-byte length", append([]byte{0x92, 2, 252, 1}, seq(300)...), []int{256, 44}},
		{"padding", append([]byte{0x92, 0x41, 4}, seq(20)...), []int{16}},
		{"long padding", append([]byte{0x92, 0x41, 255, 1}, seq(300)...), []int{45}},
		{"another indicator", append([]byte{0x9a, 2, 3}, seq(8)...), []int{3, 5}},
		{"no frames", append([]byte{0x92, 0}, seq(20)...), nil},
		{"too many", append([]byte{0x92, 19}, seq(40)...), nil},
		{"length past the end", append([]byte{0x92, 2, 200}, seq(10)...), nil},
		{"padding past the end", append([]byte{0x92, 0x41, 200}, seq(10)...), nil},
		{"empty last frame", append([]byte{0x92, 2, 10}, seq(10)...), nil},
		{"truncated", []byte{0x92, 2}, nil},
	} {
		frames, err := splitMultiframe(tc.packet)
		if (err == nil) != (tc.want != nil) || len(frames) != len(tc.want) {
			t.Fatalf("%s: %d frames, %v", tc.name, len(frames), err)
		}
		for i, n := range tc.want {
			if len(frames[i]) != n {
				t.Fatalf("%s: frame %d has %d bytes, want %d", tc.name, i, len(frames[i]), n)
			}
		}
	}
	for first := range 256 { // no input may panic
		for count := range 256 {
			for n := range 12 {
				_, _ = splitMultiframe(append([]byte{byte(first), byte(count)}, bytes.Repeat([]byte{byte(count)}, n)...))
			}
		}
	}
}

// Frames inside a padded envelope must sound exactly as when sent one by one.
func TestMultiframeDecodesLikeSeparateFrames(t *testing.T) {
	enc, bare, packed := NewMlowEncoder(), NewMlowDecoder(), NewMlowDecoder()
	var frames [][]byte
	var want []float32
	var energy float64
	for n := range 3 {
		pcm := make([]float32, opusFrameSamps)
		for i := range pcm {
			pcm[i] = float32(.3 * math.Sin(2*math.Pi*220*float64(i+n*opusFrameSamps)/16000))
		}
		frame, err := enc.Encode(pcm)
		if err != nil {
			t.Fatal(err)
		}
		frames = append(frames, frame)
		want = append(want, bare.Decode(frame)...)
	}
	packet := []byte{0x92, 0x43, 5, byte(len(frames[0])), byte(len(frames[1]))}
	for _, frame := range frames {
		packet = append(packet, frame...)
	}
	got := packed.Decode(append(packet, 0, 0, 0, 0, 0))
	if len(got) != len(want) {
		t.Fatalf("%d samples, want %d", len(got), len(want))
	}
	for i := range got {
		if got[i] != want[i] {
			t.Fatalf("sample %d differs", i)
		}
		energy += float64(got[i]) * float64(got[i])
	}
	if energy < 1 {
		t.Fatal("decoded to silence")
	}
}
