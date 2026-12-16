package meowcaller

import (
	"context"
	"crypto/rand"
	"encoding/binary"
	"io"
	"net"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/purpshell/meowcaller/mlow"
	"github.com/purpshell/meowcaller/rtp"
	"github.com/purpshell/meowcaller/stun"
	"github.com/rs/zerolog"
	"go.mau.fi/whatsmeow/types"
)

type mockRelayConn struct {
	mu     sync.Mutex
	closed atomic.Bool
	recvCh chan []byte
	sent   [][]byte
}

func newMockRelayConn() *mockRelayConn {
	return &mockRelayConn{recvCh: make(chan []byte, 16)}
}

func (m *mockRelayConn) Send(data []byte) (int, error) {
	if m.closed.Load() {
		return 0, io.ErrClosedPipe
	}
	m.mu.Lock()
	m.sent = append(m.sent, append([]byte(nil), data...))
	m.mu.Unlock()
	return len(data), nil
}

func (m *mockRelayConn) Recv(buf []byte) (int, error) {
	pkt, ok := <-m.recvCh
	if !ok {
		return 0, io.EOF
	}
	return copy(buf, pkt), nil
}

func (m *mockRelayConn) Close() error {
	if m.closed.CompareAndSwap(false, true) {
		close(m.recvCh)
	}
	return nil
}

func makeStunAllocSuccess() []byte {
	pkt := make([]byte, 20)
	binary.BigEndian.PutUint16(pkt[0:2], stun.MsgAllocateSuccess)
	binary.BigEndian.PutUint32(pkt[4:8], 0x2112A442)
	return pkt
}

func TestCollectDirectRaceCandidatesAdds3480ForFNA(t *testing.T) {
	rd := &relayData{
		relayKeyASCII: []byte("0123456789abcdef0123456789abcdef"),
		relayTokens:   [][]byte{[]byte("tok0"), []byte("tok1")},
		endpoints: []relayEndpoint{
			{relayName: "for2c01", tokenID: 0, addresses: []relayAddress{{ipv4: "57.144.129.57", port: 3478}}},
			{relayName: "fbel9c03", tokenID: 1, isFNA: true, addresses: []relayAddress{{ipv4: "200.208.121.227", port: 3478}}},
			{relayName: "dup", tokenID: 0, addresses: []relayAddress{{ipv4: "57.144.129.57", port: 3478}}},
		},
	}
	cands := collectDirectRaceCandidates(rd)
	if len(cands) != 3 {
		t.Fatalf("expected 3 deduplicated candidates (including :3480 FNA probe), got %d", len(cands))
	}
	if cands[2].addresses[0].port != 3480 {
		t.Fatalf("expected FNA :3480 probe, got port %d", cands[2].addresses[0].port)
	}
}

func TestDirectRelayRaceFastestWinsAndSecondaryRTPPromotes(t *testing.T) {
	eng := &engine{c: &Client{log: zerolog.Nop()}, calls: make(map[string]*engineCall)}
	rd := &relayData{
		relayKeyASCII: []byte("0123456789abcdef0123456789abcdef"),
		relayTokens:   [][]byte{[]byte("tok0"), []byte("tok1"), []byte("tok2")},
		endpoints: []relayEndpoint{
			{relayName: "lhr6c01", tokenID: 0, addresses: []relayAddress{{ipv4: "57.144.239.57", port: 3478}}},
			{relayName: "fra9c01", tokenID: 1, addresses: []relayAddress{{ipv4: "57.144.35.57", port: 3478}}},
			{relayName: "for2c01", tokenID: 2, addresses: []relayAddress{{ipv4: "57.144.129.57", port: 3478}}},
		},
	}
	conns := map[string]*mockRelayConn{
		"57.144.239.57:3478": newMockRelayConn(),
		"57.144.35.57:3478":  newMockRelayConn(),
		"57.144.129.57:3478": newMockRelayConn(),
	}
	dialFn := func(ctx context.Context, addr *net.UDPAddr) (relayConn, error) {
		c := conns[addr.String()]
		if addr.IP.String() == "57.144.35.57" {
			c.recvCh <- makeStunAllocSuccess()
		} else {
			time.Sleep(30 * time.Millisecond)
			c.recvCh <- makeStunAllocSuccess()
		}
		return c, nil
	}
	var ssrcs [9]uint32
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()

	sess, winner, err := eng.startDirectRelayRace(ctx, "RACE1", rd, ssrcs, dialFn)
	if err != nil {
		t.Fatalf("startDirectRelayRace failed: %v", err)
	}
	defer sess.closeAll()
	if winner.ep.relayName != "fra9c01" {
		t.Fatalf("expected fastest relay fra9c01 to win initial race, got %s", winner.ep.relayName)
	}

	promoted := make(chan string, 1)
	sess.attachSecondaryHandlers(
		func(pkt []byte) bool { return string(pkt) == "AUTH-RTP-FROM-FOR2" },
		func(w *relayRaceCandidate) error {
			promoted <- w.ep.relayName
			return nil
		},
	)

	// Simula chegada do 1º RTP autenticado no candidato secundário for2c01.
	conns["57.144.129.57:3478"].recvCh <- []byte("AUTH-RTP-FROM-FOR2")

	select {
	case name := <-promoted:
		if name != "for2c01" {
			t.Fatalf("expected for2c01 promotion, got %s", name)
		}
	case <-time.After(time.Second):
		t.Fatal("timed out waiting for secondary relay promotion on peer RTP")
	}
	select {
	case pkt := <-sess.firstRTPCh:
		if string(pkt) != "AUTH-RTP-FROM-FOR2" {
			t.Fatalf("unexpected handed-off packet: %q", string(pkt))
		}
	case <-time.After(time.Second):
		t.Fatal("timed out waiting for handed-off first RTP packet")
	}
	// Perdedores devem ser fechados imediatamente após a promoção.
	deadline := time.Now().Add(500 * time.Millisecond)
	for time.Now().Before(deadline) {
		if conns["57.144.239.57:3478"].closed.Load() && conns["57.144.35.57:3478"].closed.Load() {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatal("expected losing relay candidates to be closed after promotion")
}

func TestPreRegisterPeerDeviceAllowsImmediateAudioDecode(t *testing.T) {
	callKey := make([]byte, 32)
	_, _ = rand.Read(callKey)
	selfLID := "100000000000002:21@lid"
	basePeer := "10000000000001@lid"
	preacceptPeer := "10000000000001:19@lid"

	reg, err := newParticipantReceiveRegistry(
		"CALL_PREACCEPT",
		callKey,
		selfLID,
		basePeer,
		func() participantAudioDecoder { return mlow.NewMlowDecoder() },
	)
	if err != nil {
		t.Fatalf("newParticipantReceiveRegistry: %v", err)
	}
	defer reg.clear()

	if err := reg.PreRegisterPeerDevice(preacceptPeer); err != nil {
		t.Fatalf("PreRegisterPeerDevice: %v", err)
	}

	peerJID, _ := types.ParseJID(preacceptPeer)
	peerPID := rtp.FormatE2ESrtpParticipantID(peerJID.String())
	peerSSRC, err := rtp.DeriveWasmParticipantSsrc("CALL_PREACCEPT", peerPID, 0, zerolog.Nop())
	if err != nil {
		t.Fatalf("DeriveWasmParticipantSsrc: %v", err)
	}
	sendPipe, err := NewMediaPipeline(callKey, preacceptPeer, selfLID, peerSSRC, FrameSamples)
	if err != nil {
		t.Fatalf("NewMediaPipeline: %v", err)
	}

	pkt, err := sendPipe.ProtectAudio([]byte{0x90, 0x01, 0x02, 0x03})
	if err != nil {
		t.Fatalf("ProtectAudio: %v", err)
	}
	if _, ok := reg.UnprotectAudioPacket(pkt); !ok {
		t.Fatal("expected RTP from preaccepted device to authenticate immediately before RekeyFallback")
	}
}
