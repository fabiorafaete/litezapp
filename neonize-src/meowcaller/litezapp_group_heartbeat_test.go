package meowcaller

import (
	"context"
	"math"
	"sync"
	"testing"
	"time"

	waBinary "go.mau.fi/whatsmeow/binary"
	"go.mau.fi/whatsmeow/types"

	"github.com/purpshell/meowcaller/mlow"
	"github.com/purpshell/meowcaller/rtp"
	"github.com/purpshell/meowcaller/signaling"
)

func heartbeatEngine(group, started bool) (*engine, *Call, func() []waBinary.Node) {
	c := &Client{}
	c.eng = newEngine(c)
	e := c.eng
	e.groupHeartbeatInterval = 3 * time.Millisecond
	call := &Call{eng: e, id: "CID", peer: peerJID(), phase: CallPhaseActive}
	e.calls["CID"] = &engineCall{call: call, group: group, started: started, creator: creatorJID(), from: types.NewJID("CID", "call")}
	var mu sync.Mutex
	var sent []waBinary.Node
	e.sendCallNode = func(_ context.Context, node waBinary.Node) error {
		mu.Lock()
		defer mu.Unlock()
		sent = append(sent, node)
		return nil
	}
	return e, call, func() []waBinary.Node {
		mu.Lock()
		defer mu.Unlock()
		return append([]waBinary.Node(nil), sent...)
	}
}

func waitForNodes(t *testing.T, sent func() []waBinary.Node, n int) []waBinary.Node {
	t.Helper()
	deadline := time.Now().Add(2 * time.Second)
	for len(sent()) < n {
		if time.Now().After(deadline) {
			t.Fatalf("only %d stanzas sent, want %d", len(sent()), n)
		}
		time.Sleep(time.Millisecond)
	}
	return sent()
}

func TestGroupHeartbeatRunsUntilTheCallEnds(t *testing.T) {
	e, _, sent := heartbeatEngine(true, true)
	e.startGroupHeartbeat("CID")
	e.startGroupHeartbeat("CID") // again on every roster: still one
	node := waitForNodes(t, sent, 3)[0]
	if to, ok := node.Attrs["to"].(types.JID); !ok || to != types.NewJID("CID", "call") {
		t.Fatalf("to = %#v, want the call as a JID", node.Attrs["to"])
	}
	beat := node.GetChildren()[0]
	if beat.Tag != "heartbeat" || beat.Attrs["call-id"] != "CID" || beat.Attrs["call-creator"] != creatorJID() {
		t.Fatalf("heartbeat = %v", beat)
	}
	if _, waiting := beat.Attrs["type"]; waiting {
		t.Fatal("the group heartbeat must not be the waiting-room one")
	}
	e.finishCall("CID", "hangup")
	time.Sleep(10 * time.Millisecond)
	after := len(sent())
	time.Sleep(30 * time.Millisecond)
	if got := len(sent()); got != after {
		t.Fatalf("%d heartbeats sent after the call ended", got-after)
	}
}

func TestGroupHeartbeatOnlyInGroupCallsWithMedia(t *testing.T) {
	for _, tc := range []struct{ group, started bool }{{false, true}, {true, false}} {
		e, _, sent := heartbeatEngine(tc.group, tc.started)
		e.startGroupHeartbeat("CID")
		time.Sleep(20 * time.Millisecond)
		if n := len(sent()); n != 0 {
			t.Fatalf("group=%v started=%v sent %d stanzas", tc.group, tc.started, n)
		}
	}
}

func TestDirectCallTurnedGroupStartsHeartbeat(t *testing.T) {
	e, _, sent := heartbeatEngine(false, true)
	if !e.applyGroupUpdate(groupCallUpdate{CallID: "CID", CallCreator: creatorJID(), TransactionID: 5}) {
		t.Fatal("group update not applied")
	}
	if tag := waitForNodes(t, sent, 1)[0].GetChildren()[0].Tag; tag != "heartbeat" {
		t.Fatalf("sent %q, want heartbeat", tag)
	}
	e.finishCall("CID", "hangup")
}

func TestInviteFormatFollowsWhatTheServerHolds(t *testing.T) {
	target := types.NewJID("333", types.HiddenUserServer)
	params := signaling.GroupInviteOfferParams{
		CallID: "CID", To: target, CallCreator: creatorJID(), TargetDevices: []types.JID{target},
		Participants: []signaling.GroupCallParticipant{{
			JID: peerJID(), State: "connected", Devices: []signaling.GroupCallDevice{{JID: peerJID(), Capability: []byte{1}}},
		}},
	}
	e, _, _ := heartbeatEngine(false, true)
	direct, err := e.participantInviteNode(context.Background(), "CID", params)
	if err != nil {
		t.Fatal(err)
	}
	if direct.Attrs["to"] != target {
		t.Fatalf("1:1 invite to %v, want the person", direct.Attrs["to"])
	}
	e.calls["CID"].group = true
	e.calls["CID"].groupUpdate = &groupCallUpdate{CallID: "CID", TransactionID: 5}
	ongoing, err := e.participantInviteNode(context.Background(), "CID", params)
	if err != nil {
		t.Fatal(err)
	}
	offer := ongoing.GetChildren()[0]
	invite, ok := offer.GetOptionalChildByTag("invite")
	if ongoing.Attrs["to"] != types.NewJID("CID", "call") || !ok || len(invite.GetChildren()) != 1 ||
		invite.GetChildren()[0].Attrs["jid"] != target {
		t.Fatalf("group invite = %v", ongoing)
	}
	if _, roster := offer.GetOptionalChildByTag("group_info"); roster {
		t.Fatal("the invite into an ongoing group must not carry the roster")
	}
}

// Payload types 120, 121 (inside SplitRed) and 122 carry the same MLow frames: they must all
// sound the same.
func TestMlowPayloadTypesDecodeAlike(t *testing.T) {
	encoder := mlow.NewMlowEncoder()
	registry := &participantReceiveRegistry{}
	receivers := map[uint8]*participantAudioReceiver{}
	for _, pt := range []uint8{120, 121, 122} {
		if classifyMediaPayload(rtp.RtpHeader{PayloadType: pt}) != mediaPayloadAudio {
			t.Fatalf("payload type %d is not audio", pt)
		}
		receivers[pt] = &participantAudioReceiver{decoder: mlow.NewMlowDecoder()}
	}
	var previous []byte
	var energy float64
	for n := range 8 {
		pcm := make([]float32, FrameSamples)
		for i := range pcm {
			pcm[i] = float32(.3 * math.Sin(2*math.Pi*220*float64(i+n*FrameSamples)/SampleRate))
		}
		frame, err := encoder.Encode(pcm)
		if err != nil {
			t.Fatal(err)
		}
		if previous == nil {
			previous = frame
		}
		red := append([]byte{0x81, byte(len(previous)), 0}, previous...)
		red = append(red, frame...)
		previous = frame
		decode := func(pt uint8, payload []byte) []float32 {
			return registry.decodeOrderedLocked(unprotectedParticipantMedia{
				Header: rtp.RtpHeader{PayloadType: pt}, Payload: payload, receiver: receivers[pt],
			}, 0).PCM
		}
		want := decode(120, frame)
		for pt, payload := range map[uint8][]byte{121: red, 122: frame} {
			got := decode(pt, payload)
			if len(got) != len(want) {
				t.Fatalf("type %d: %d samples, want %d", pt, len(got), len(want))
			}
			for i := range got {
				if got[i] != want[i] {
					t.Fatalf("type %d frame %d sample %d differs", pt, n, i)
				}
			}
		}
		for _, v := range want {
			energy += float64(v) * float64(v)
		}
	}
	if energy < 1 {
		t.Fatalf("decoded to silence: energy %g", energy)
	}
}

func TestKeepGroupCallAliveWithoutMedia(t *testing.T) {
	e, call, sent := heartbeatEngine(true, false) // alone in a call link: no relay, no media
	e.startGroupHeartbeat("CID")
	time.Sleep(20 * time.Millisecond)
	if n := len(sent()); n != 0 {
		t.Fatalf("the media path must still wait for media, sent %d", n)
	}
	call.KeepGroupCallAlive()
	call.KeepGroupCallAlive() // twice: still one heartbeat
	time.Sleep(20 * time.Millisecond)
	if n := len(sent()); n == 0 {
		t.Fatal("KeepGroupCallAlive must send heartbeats without media")
	}
	e.mu.Lock()
	e.calls["CID"].heartbeatCancel()
	e.mu.Unlock()

	direto, chamada, enviados := heartbeatEngine(false, false)
	chamada.KeepGroupCallAlive()
	time.Sleep(20 * time.Millisecond)
	if n := len(enviados()); n != 0 {
		t.Fatalf("1:1 calls send no group heartbeat, sent %d", n)
	}
	_ = direto
	var nada *Call
	nada.KeepGroupCallAlive()
}
