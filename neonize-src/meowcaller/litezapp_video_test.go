package meowcaller

import (
	"testing"
	"time"

	"github.com/purpshell/meowcaller/rtp"
)

func TestLostKeyframeRequestIsRepeatedUntilAnIDRArrives(t *testing.T) {
	const ssrc = 7
	now := time.Unix(1000, 0)
	state := &videoReceiveState{}
	lastPLI := make(map[uint32]time.Time)
	var call *Call // a media loop without an app
	seq, plis := uint16(1), 0
	packet := func(payload ...byte) {
		now = now.Add(33 * time.Millisecond)
		frames, lost := state.assembler.Push(now, seq, true, payload)
		seq++
		if state.needsRemoteKeyframe(call, ssrc, lost, frames) && shouldSendVideoPLI(lastPLI, ssrc, now) {
			plis++
		}
	}
	packet(0x65, 1)
	for range 10 {
		packet(0x41, 1)
	}
	if plis != 0 {
		t.Fatalf("a healthy stream sent %d PLIs", plis)
	}
	seq++ // lost packet; every PLI is lost too
	for range 100 {
		packet(0x41, 1)
	}
	// 3.3 s: one PLI per interval, never more.
	if plis < 8 || plis > 11 {
		t.Fatalf("PLIs while waiting = %d, want about one every %s", plis, videoPLIInterval)
	}
	before := plis
	packet(0x65, 2)
	for range 30 {
		packet(0x41, 1)
	}
	if plis != before {
		t.Fatalf("kept asking after recovery: %d more", plis-before)
	}
}

func TestAppKeyframeRequestIsServedByTheStreamItNames(t *testing.T) {
	call, state := &Call{}, &videoReceiveState{}
	call.RequestRemoteKeyframe(0)
	call.RequestRemoteKeyframe(7)
	if state.needsRemoteKeyframe(call, 8, false, nil) || state.needsRemoteKeyframe(call, 0, false, nil) {
		t.Fatal("another stream was asked for a keyframe")
	}
	if !state.needsRemoteKeyframe(call, 7, false, [][]byte{{0, 0, 0, 1, 0x41}}) {
		t.Fatal("the request was not seen")
	}
	if state.needsRemoteKeyframe(call, 7, false, [][]byte{{0, 0, 0, 1, 0x65, 1}}) ||
		state.needsRemoteKeyframe(call, 7, false, nil) {
		t.Fatal("the IDR did not settle the request")
	}
}

type queuedVideoChannel struct{ buffered uint64 }

func (c *queuedVideoChannel) Send(p []byte) (int, error) { return len(p), nil }
func (c *queuedVideoChannel) BufferedAmount() uint64     { return c.buffered }

func TestVideoTimestampKeepsTheTimeOfDroppedFrames(t *testing.T) {
	pipe, err := NewMediaPipeline(iota32(), "111111111111111:0@lid", "222222222222222:0@lid", 0x55667788, FrameSamples)
	if err != nil {
		t.Fatal(err)
	}
	channel := &queuedVideoChannel{}
	sender := &videoSender{
		pipe: pipe, stream: rtp.NewVideoRtpStream(0x55667788, defaultVideoRtpStepSamples),
		ch: channel, active: true, keyframeRequired: true,
	}
	const step = 66 * time.Millisecond // 15 fps
	idr, delta := []byte{0, 0, 0, 1, 0x65, 1}, []byte{0, 0, 0, 1, 0x41, 1}
	sender.send(idr, step)
	first := pipe.SenderStats().RtpTimestamp
	sender.send(delta, step)
	if got := pipe.SenderStats().RtpTimestamp - first; got != 5940 {
		t.Fatalf("15 fps step = %d ticks, want 5940", got)
	}
	channel.buffered = videoCongestionBufferedBytes + 1
	for range 3 {
		sender.send(delta, step)
	}
	channel.buffered = 0
	sender.send(idr, step)
	sender.send(delta, step)
	if got := pipe.SenderStats().RtpTimestamp - first; got != 6*5940 {
		t.Fatalf("after 3 dropped frames the RTP time advanced %d ticks, want %d", got, 6*5940)
	}
}

func TestVideoReceptionReportLeavesWithoutSendingVideo(t *testing.T) {
	const peer = 0x1234
	var reception rtp.RtcpReceptionStatsSet
	var stats rtp.RtcpSenderStats
	if videoReportDue(stats, reception.Reports(1)) {
		t.Fatal("report due without any video")
	}
	for _, seq := range []uint16{1, 2, 4} { // one lost
		reception.Observe(peer, seq, uint32(seq)*3000, 1000, 90000)
	}
	reports := reception.Reports(2000)
	if !videoReportDue(stats, reports) {
		t.Fatal("received video was not reported with the local camera off")
	}
	sender, err := newMediaSrtcpSender(iota32(), "111111111111111:0@lid", 0x55667788, true)
	if err != nil {
		t.Fatal(err)
	}
	receiver, err := newMediaSrtcpReceiver(iota32(), "111111111111111:0@lid")
	if err != nil {
		t.Fatal(err)
	}
	for _, group := range []bool{false, true} {
		var sent []byte
		n, err := sendMediaSrtcpReceptionReports(sender, stats, 2000, reports, group, func(p []byte) error {
			sent = p
			return nil
		})
		if err != nil || n != 1 {
			t.Fatalf("group %t: sent %d, err %v", group, n, err)
		}
		plain, _, ok := receiver.unprotect(0x55667788, sent)
		if !ok || len(plain) < 52 || plain[0]&0x0f != 1 { // 0x10 is the WhatsApp extension flag
			t.Fatalf("group %t: no reception block in the report", group)
		}
		if got := uint32(plain[28])<<24 | uint32(plain[29])<<16 | uint32(plain[30])<<8 | uint32(plain[31]); got != peer {
			t.Fatalf("group %t: report about %#x, want %#x", group, got, peer)
		}
		if lost := plain[35]; lost != 1 {
			t.Fatalf("group %t: cumulative loss = %d, want 1", group, lost)
		}
	}
}
