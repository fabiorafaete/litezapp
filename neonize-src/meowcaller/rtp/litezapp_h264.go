package rtp

// LiteZapp: the assembler reports a loss once; the media loop needs to know for how long it lasts.

// KeyframeNeeded reports whether the stream is still withheld until an intact IDR arrives.
func (r *H264ReorderingAssembler) KeyframeNeeded() bool {
	return r.assembler.keyframeNeeded
}
