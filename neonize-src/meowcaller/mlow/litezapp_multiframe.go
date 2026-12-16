package mlow

import "errors"

// LiteZapp: MLow's multiframe envelope, several complete frames in one RTP payload. Phones send
// it when the camera is on. Port of whatsapp-rust, wacore/src/voip/mlow/multiframe.rs. The
// previous splitter knew neither two-byte lengths nor padding, cut the frames in the wrong place
// and played silence (log of 15/12 14:14).

const maxMultiframes = 18

var errMultiframe = errors.New("mlow: malformed multiframe envelope")

// isMultiframe tells an envelope from a single frame: no frame has both bits 7 and 1 set.
func isMultiframe(p []byte) bool {
	return len(p) >= 2 && p[0]&0xC0 != 0xC0 && p[0]&0x82 == 0x82
}

// splitMultiframe returns the frames in order. Layout: indicator, count (6 bits; 0x40 = padding),
// padding size, the length of each frame but the last (one or two bytes, as in Opus), the frames,
// the padding.
func splitMultiframe(p []byte) ([][]byte, error) {
	if len(p) < 2 {
		return nil, errMultiframe
	}
	count, rest := int(p[1]&0x3f), p[2:]
	if count == 0 || count > maxMultiframes {
		return nil, errMultiframe
	}
	padding := 0
	for more := p[1]&0x40 != 0; more; {
		if len(rest) == 0 {
			return nil, errMultiframe
		}
		n := int(rest[0])
		rest = rest[1:]
		if more = n == 255; more {
			n = 254
		}
		padding += n
	}
	lengths := make([]int, count)
	declared := 0
	for i := range count - 1 {
		if len(rest) == 0 {
			return nil, errMultiframe
		}
		n, used := int(rest[0]), 1
		if n >= 252 {
			if len(rest) < 2 {
				return nil, errMultiframe
			}
			n, used = n+int(rest[1])*4, 2
		}
		rest = rest[used:]
		lengths[i] = n
		declared += n
	}
	lengths[count-1] = len(rest) - padding - declared
	frames := make([][]byte, count)
	for i, n := range lengths {
		if n <= 0 || n > len(rest) {
			return nil, errMultiframe
		}
		frames[i], rest = rest[:n], rest[n:]
	}
	return frames, nil
}

// decodeWhole decodes one frame or all the frames of an envelope.
func (d *MlowDecoder) decodeWhole(payload []byte) []float32 {
	if !isMultiframe(payload) {
		return d.decodeFrame(payload)
	}
	frames, err := splitMultiframe(payload)
	if err != nil {
		d.log.Debug().Err(err).Int("payload_bytes", len(payload)).Msg("LiteZapp: multiframe packet not readable, emitting silence")
		return make([]float32, opusFrameSamps)
	}
	out := make([]float32, 0, len(frames)*opusFrameSamps)
	for _, frame := range frames {
		out = append(out, d.decodeFrame(frame)...)
	}
	return out
}

// DecodeRedundant decodes one RTP MLow payload and, when SplitRed redundancy is active
// (SetRedundancy > 0) and lostBefore > 0 preceding RTP packets were missed, also recovers
// up to lostBefore redundant frames in chronological order before the main frame.
// LiteZapp: recuperação leve de redundância SplitRed mantendo estado CELP contínuo.
func (d *MlowDecoder) DecodeRedundant(payload []byte, lostBefore int) (recovered [][]float32, main []float32) {
	// Source of truth: https://github.com/oxidezap/whatsapp-rust/blob/ed12f359a086b28e807ba236f0977af1000859fe/wacore/src/voip/mlow/decoder.rs#L54-L72
	if len(payload) == 0 {
		d.log.Trace().Msg("decode: empty payload, emitting silence")
		return nil, make([]float32, opusFrameSamps)
	}
	// SplitRed multi-frame container (0x92 <count>), seen in video calls with DTX on:
	// WhatsApp packs several sequential 60 ms MLow frames into one RTP payload as
	// length-delimited sub-frames (main last). Without this, meowcaller decoded the raw
	// container as a bare frame — range-decoding the count/length header bytes as audio →
	// near-silence/noise (the video-call symptom). Split it and decode every sub-frame in
	// order, concatenating, so playout matches the RTP timestamp span. This is a different
	// layout (extra count byte) from red.go's DepackSplitRed.
	// Source of truth: https://github.com/JotaDev66/WaCalls/blob/2d6a1f666426049a89ef9541414e771acdcf8a16/internal/voip/media/mlow/decoder.go#L66-L93
	if isMultiframe(payload) {
		return nil, d.decodeWhole(payload)
	}
	d.log.Trace().Int("payload_bytes", len(payload)).Int32("redundancy", d.redundancy).Msg("decode packet")
	if d.redundancy > 0 {
		return d.DecodeRed(payload, lostBefore)
	}
	return nil, d.decodeFrame(payload)
}

// DecodeRed (LiteZapp) decodes a payload known to be SplitRed, whatever level was negotiated:
// RTP payload type 121 (mlow-red-1) always is. Read as a bare frame it gives silence.
func (d *MlowDecoder) DecodeRed(payload []byte, lostBefore int) (recovered [][]float32, main []float32) {
	frames, err := DepackSplitRed(payload, d.log)
	if err != nil || len(frames) == 0 {
		d.log.Debug().Err(err).Int("payload_bytes", len(payload)).Msg("decode: RED depack failed, emitting silence")
		return nil, make([]float32, opusFrameSamps)
	}
	mainIdx := len(frames) - 1
	if lostBefore > 0 && mainIdx > 0 {
		recCount := min(lostBefore, mainIdx)
		recovered = make([][]float32, 0, recCount)
		for i := mainIdx - recCount; i < mainIdx; i++ {
			recovered = append(recovered, d.decodeFrame(frames[i].Data))
		}
	}
	mainBytes := frames[mainIdx].Data // the main (current) frame is last
	d.log.Trace().Int("red_frames", len(frames)).Int("recovered", len(recovered)).Int("main_bytes", len(mainBytes)).Msg("decode: RED depacked")
	return recovered, d.decodeWhole(mainBytes)
}
