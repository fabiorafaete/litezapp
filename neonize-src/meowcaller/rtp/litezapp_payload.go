package rtp

// LiteZapp: more RTP payload types.

const (
	// LiteZapp: MLow on its other two payload types, seen in group calls: mlow-red-1
	// (frames inside SplitRed blocks) and mlow-1 (plain frames, as on 120).
	RtpPayloadTypeMlowRed uint8 = 121
	RtpPayloadTypeMlow    uint8 = 122
)
