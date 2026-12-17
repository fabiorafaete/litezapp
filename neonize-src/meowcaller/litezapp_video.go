package meowcaller

// LiteZapp: video recovery and timing hooks of the media loop (engine_media.go).
//
//   - A keyframe is asked for while the received stream is waiting for an IDR, not only when the loss
//     happens, and also when the app dropped frames after they left the loop (RequestRemoteKeyframe).
//     shouldSendVideoPLI keeps limiting how often a PLI leaves.
//   - The outgoing RTP time keeps the duration of the frames that were not sent.

import (
	"sync"
	"time"

	"github.com/purpshell/meowcaller/rtp"
)

// maxSkippedVideo bounds how much time of unsent frames one RTP timestamp step may carry.
const maxSkippedVideo = time.Second

// keyframeRequests are the SSRCs whose frames the app dropped and that have not been asked for yet.
type keyframeRequests struct {
	mu    sync.Mutex
	ssrcs map[uint32]struct{}
}

// RequestRemoteKeyframe asks the sender of ssrc for a fresh IDR: the next video packet of that stream
// triggers the PLI, within the PLI rate limit. Whoever is still waiting calls it again for each frame
// it drops. Safe from any goroutine.
func (c *Call) RequestRemoteKeyframe(ssrc uint32) {
	if c == nil || ssrc == 0 {
		return
	}
	c.keyframes.mu.Lock()
	defer c.keyframes.mu.Unlock()
	if c.keyframes.ssrcs == nil {
		c.keyframes.ssrcs = make(map[uint32]struct{})
	}
	c.keyframes.ssrcs[ssrc] = struct{}{}
}

func (c *Call) remoteKeyframeRequested(ssrc uint32) bool {
	if c == nil {
		return false
	}
	c.keyframes.mu.Lock()
	defer c.keyframes.mu.Unlock()
	_, ok := c.keyframes.ssrcs[ssrc]
	return ok
}

func (c *Call) clearRemoteKeyframeRequest(ssrc uint32) {
	if c == nil {
		return
	}
	c.keyframes.mu.Lock()
	defer c.keyframes.mu.Unlock()
	delete(c.keyframes.ssrcs, ssrc)
}

// needsRemoteKeyframe decides, after a video packet, whether its stream needs an IDR now. frames are
// the access units that packet completed; an IDR among them answers what the app had asked for.
func (s *videoReceiveState) needsRemoteKeyframe(call *Call, ssrc uint32, lost bool, frames [][]byte) bool {
	for _, frame := range frames {
		if rtp.AUHasIDR(frame) {
			call.clearRemoteKeyframeRequest(ssrc)
			break
		}
	}
	return lost || s.assembler.KeyframeNeeded() || call.remoteKeyframeRequested(ssrc)
}

// videoReportDue reports whether the periodic video SRTCP report should leave: while sending video, as
// upstream, and also while only receiving it, so the peer learns about loss with our camera off.
func videoReportDue(stats rtp.RtcpSenderStats, reports []*rtp.RtcpReceptionReport) bool {
	return stats.PacketsSent > 0 || len(reports) > 0
}

// withSkippedLocked adds to duration the time of the frames dropped since the last one sent. The total
// stays pending until sentLocked. A zero duration (fixed step) is left alone.
func (vs *videoSender) withSkippedLocked(duration time.Duration) time.Duration {
	if duration <= 0 || !vs.active || vs.sendGated {
		vs.skipped = 0
		return duration
	}
	vs.skipped = min(vs.skipped+duration, maxSkippedVideo)
	return vs.skipped
}

func (vs *videoSender) sentLocked() {
	vs.skipped = 0
}
