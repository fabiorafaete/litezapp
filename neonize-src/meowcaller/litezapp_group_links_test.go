package meowcaller

import (
	"bytes"
	"testing"
	"time"

	"github.com/purpshell/meowcaller/rtp"
	"github.com/purpshell/meowcaller/stun"
	"github.com/rs/zerolog"
	"go.mau.fi/whatsmeow/types"
)

func linkTestEndpoint(name, ip string) *relayEndpoint {
	return &relayEndpoint{relayName: name, addresses: []relayAddress{{ipv4: ip, port: 3478}}}
}

func linkTestRTP(marker byte) []byte {
	p := make([]byte, 20)
	p[0], p[1], p[19] = 0x90, rtp.RtpPayloadTypeOpus, marker
	return p
}

func linkTestAlloc(packet string) *groupRelayAllocateState {
	return newGroupRelayAllocateStateWithHBHFEC([]byte(packet), []byte("key"), [2]uint32{})
}

func recvWithin(t *testing.T, link *relayLink) []byte {
	t.Helper()
	got := make(chan []byte, 1)
	go func() {
		buf := make([]byte, 1500)
		if n, err := link.Recv(buf); err == nil {
			got <- buf[:n]
		} else {
			got <- nil
		}
	}()
	select {
	case b := <-got:
		return b
	case <-time.After(2 * time.Second):
		t.Fatal("no packet received")
		return nil
	}
}

func isOpen(c *fakeRelayChannel) bool {
	select {
	case <-c.closed:
		return false
	default:
		return true
	}
}

// Logs of 15/12, 00:34 and 12:32: the group elected a relay the 1:1 race had used and closed.
func TestGroupMoveReusesTheRaceConnection(t *testing.T) {
	direct, loser := newFakeRelayChannel(), newFakeRelayChannel()
	link := newRelayLink(direct, linkTestEndpoint("iad6c01", "57.145.3.57"))
	defer link.Close()
	if !link.keepStandby(loser, linkTestEndpoint("for2c02", "57.144.165.57"), linkTestAlloc("loser"), false) {
		t.Fatal("race loser not kept")
	}
	state := linkTestAlloc("direct")
	eng := &engine{c: &Client{log: zerolog.Nop()}, calls: map[string]*engineCall{}}
	target := linkTestEndpoint("for2c02", "57.144.165.57")
	// A dial to this address would fail the test: no relay is reachable here.
	if err := eng.moveGroupRelay(t.Context(), "C", link, target, state); err != nil {
		t.Fatal(err)
	}
	if ch, _ := link.current(); ch != relayChannel(loser) {
		t.Fatal("the move did not reuse the open connection")
	}
	if !isOpen(direct) || !isOpen(loser) {
		t.Fatal("a connection was closed during the move")
	}
	// Who is still sending on the previous relay is still heard, and hears us.
	direct.recv <- linkTestRTP(7)
	if b := recvWithin(t, link); len(b) != 20 || b[19] != 7 {
		t.Fatalf("media from the previous relay lost: %v", b)
	}
	if link.fromCurrent() {
		t.Fatal("standby media reported as the current relay's")
	}
	link.markHeard()
	if _, err := link.Send(linkTestRTP(1)); err != nil {
		t.Fatal(err)
	}
	if direct.sentCount() != 1 || loser.sentCount() != 1 {
		t.Fatalf("sent previous=%d current=%d, want 1 and 1", direct.sentCount(), loser.sentCount())
	}
	loser.recv <- linkTestRTP(8)
	if b := recvWithin(t, link); len(b) != 20 || b[19] != 8 || !link.fromCurrent() {
		t.Fatalf("media from the group relay lost: %v", b)
	}
}

func TestDirectCallSendsMediaOnlyToItsRelay(t *testing.T) {
	cur, idle := newFakeRelayChannel(), newFakeRelayChannel()
	link := newRelayLink(cur, linkTestEndpoint("a", "10.0.0.1"))
	link.keepStandby(idle, linkTestEndpoint("b", "10.0.0.2"), linkTestAlloc("idle"), false)
	_, _ = link.Send(linkTestRTP(1))
	if cur.sentCount() != 1 || idle.sentCount() != 0 {
		t.Fatalf("sent current=%d idle=%d, want 1 and 0", cur.sentCount(), idle.sentCount())
	}
	ping := [20]byte{0x08, 0x01}
	link.keepStandbysAlive(ping[:], nil)
	if idle.sentCount() != 2 || cur.sentCount() != 1 {
		t.Fatal("standby keepalive must be one allocate and one ping, on the standby only")
	}
	_ = link.Close()
	if isOpen(cur) || isOpen(idle) {
		t.Fatal("hanging up must close every relay connection")
	}
}

func TestStandbyFailureDoesNotDisturbTheCall(t *testing.T) {
	cur := newFakeRelayChannel()
	link := newRelayLink(cur, linkTestEndpoint("a", "10.0.0.1"))
	defer link.Close()
	first := newFakeRelayChannel()
	link.keepStandby(first, linkTestEndpoint("b", "10.0.0.2"), linkTestAlloc("x"), false)
	_ = first.Close()
	cur.recv <- linkTestRTP(3)
	if b := recvWithin(t, link); len(b) != 20 || b[19] != 3 {
		t.Fatal("a dead standby broke the current relay")
	}
	for i := 0; i < maxStandbyRelays+2; i++ {
		link.keepStandby(newFakeRelayChannel(), linkTestEndpoint("n", "10.0.1."+string(rune('1'+i))), linkTestAlloc("x"), false)
	}
	if n := len(link.standbyList()); n != maxStandbyRelays {
		t.Fatalf("%d standbys, want %d", n, maxStandbyRelays)
	}
}

func linkTestRoster(tx uint32, pids map[string]uint32) groupCallUpdate {
	u := groupCallUpdate{CallID: "R", TransactionID: tx}
	for user, pid := range pids {
		jid := types.JID{User: user, Server: types.HiddenUserServer}
		u.Participants = append(u.Participants, groupCallParticipant{JID: jid, State: "connected",
			Devices: []groupCallDevice{{JID: jid, PID: pid, HasPID: true}}})
	}
	return u
}

// A leaves and comes back on the official app while B keeps talking: only A's stream restarts.
func TestReturningParticipantRestartsOnlyTheirStream(t *testing.T) {
	reg, err := newParticipantReceiveRegistry("R", make([]byte, 32), "111@lid", "222@lid", nil)
	if err != nil {
		t.Fatal(err)
	}
	roster := func(tx uint32, pids map[string]uint32) {
		t.Helper()
		if err := reg.ApplyGroupUpdate(linkTestRoster(tx, pids)); err != nil {
			t.Fatal(err)
		}
	}
	byPID := func(pid uint32) *participantAudioReceiver { return reg.byPID[pid] }
	roster(1, map[string]uint32{"111": 1, "222": 0, "333": 2, "444": 3})
	a, b, d := byPID(0), byPID(2), byPID(3)
	if a.decoder == b.decoder || a.ssrc == b.ssrc || d == nil {
		t.Fatal("participants must not share a decoder or SSRC")
	}
	reorder := newAudioReorderBuffer()
	push := func(r *participantAudioReceiver, seq uint16) {
		reorder.Push(time.Now(), unprotectedParticipantMedia{receiver: r,
			Header: rtp.RtpHeader{Ssrc: r.ssrc, SequenceNumber: seq}})
	}
	push(a, 100)
	push(b, 100)

	// Both changes land between two received packets.
	roster(2, map[string]uint32{"111": 1, "333": 2, "444": 3})
	roster(3, map[string]uint32{"111": 1, "222": 4, "333": 2, "444": 3})
	reorder.RetainReceivers(reg.ActiveAudioReceivers())
	back := byPID(4)
	if back == nil || back == a || back.ssrc != a.ssrc {
		t.Fatal("the returning participant must get a new receiver on the same SSRC")
	}
	if byPID(2) != b || byPID(3) != d {
		t.Fatal("the other participants were rebuilt")
	}
	if reorder.TooOldOrDuplicate(a.ssrc, 1) {
		t.Fatal("the returning participant's first packets would be dropped as late")
	}
	if !reorder.TooOldOrDuplicate(b.ssrc, 99) {
		t.Fatal("the other participant's sequence state was lost")
	}

	// Same, when the server reports leave and return as one roster with a new PID.
	roster(4, map[string]uint32{"111": 1, "222": 5, "333": 2, "444": 3})
	if byPID(5) == back || byPID(2) != b {
		t.Fatal("a new PID must restart that participant's stream, and only theirs")
	}
}

// Logs of 13/12 17:29 and 15/12 13:10: the relay list of a rejoin starts with another relay than
// the one the group is on.
func TestRejoinGoesBackToTheRelayTheGroupWasOn(t *testing.T) {
	list := &groupCallRelay{TransactionID: 6, Tokens: [][]byte{[]byte("a"), []byte("b"), []byte("c")},
		Endpoints: []groupCallRelayEndpoint{
			{RelayName: "gru3c01", IPv4: "57.144.89.57", Port: 3478},
			{RelayName: "for2c02", IPv4: "57.144.165.57", Port: 3478, TokenID: 1},
			{RelayName: "bsb1c01", IPv4: "57.144.137.57", Port: 3478, TokenID: 2},
		}}
	eng, _ := joinableEngine(t)
	eng.mu.Lock()
	eng.calls["CALL"].heardRelay = linkTestEndpoint("bsb1c01", "57.144.137.57")
	eng.mu.Unlock()
	eng.finishCall("CALL", "hangup")
	eng.joinable.mu.Lock()
	kept := eng.joinable.entries["CALL"].relay
	eng.joinable.mu.Unlock()
	if got := listedGroupEndpoint(list, kept); got == nil || got.relayName != "bsb1c01" || got.tokenID != 2 {
		t.Fatalf("rejoin relay = %+v, want bsb1c01 with the new token", got)
	}
	if got := listedGroupEndpoint(list, linkTestEndpoint("gone", "10.9.9.9")); got != nil {
		t.Fatal("a relay no longer listed must not be used")
	}
	if got := listedGroupEndpoint(list, nil); got != nil {
		t.Fatal("a first join has no previous relay")
	}
}

// Log of 15/12 13:27: A only on for2c01, B only on bsb1c01.
func TestGroupIsHeardAndSpokenToOnEveryRelay(t *testing.T) {
	a, b, other := newFakeRelayChannel(), newFakeRelayChannel(), newFakeRelayChannel()
	link := newRelayLink(a, linkTestEndpoint("for2c01", "57.144.129.57"))
	defer link.Close()
	link.keepStandby(b, linkTestEndpoint("bsb1c01", "57.144.137.57"), linkTestAlloc("b"), false)
	link.keepStandby(other, linkTestEndpoint("gru1c03", "57.145.31.57"), linkTestAlloc("c"), false)
	update := groupCallUpdate{Relay: &groupCallRelay{TransactionID: 1, Key: []byte("k"), Tokens: [][]byte{[]byte("t")},
		Endpoints: []groupCallRelayEndpoint{
			{RelayName: "bsb1c01", IPv4: "57.144.137.57", Port: 3478},
			{RelayName: "for2c01", IPv4: "57.144.129.57", Port: 3478},
			{RelayName: "gru1c03", IPv4: "57.145.31.57", Port: 3478},
		}}}
	if !link.activateStandby(linkTestEndpoint("bsb1c01", "57.144.137.57"), linkTestAlloc("a"), false) {
		t.Fatal("no standby to move to")
	}
	var j groupRelayJoiner
	if !j.due(time.Now(), link, update.Relay) {
		t.Fatal("relays of the group are missing")
	}
	eng := &engine{c: &Client{log: zerolog.Nop()}, calls: map[string]*engineCall{}}
	eng.joinGroupRelays(t.Context(), "C", link, update, [2]uint32{})
	j.busy.Store(false)
	if j.due(time.Now().Add(time.Minute), link, update.Relay) {
		t.Fatal("already on every relay")
	}
	// Nobody heard yet: our audio already goes everywhere, video only to the group's main relay.
	_, _ = link.Send(linkTestRTP(1))
	video := linkTestRTP(1)
	video[1] = rtp.RtpPayloadTypeH264
	_, _ = link.Send(video)
	if a.sentCount() != 1 || other.sentCount() != 1 || b.sentCount() != 2 {
		t.Fatalf("sent a=%d other=%d b=%d, want 1, 1 and 2", a.sentCount(), other.sentCount(), b.sentCount())
	}
	for i, ch := range []*fakeRelayChannel{a, b} {
		ch.recv <- linkTestRTP(byte(10 + i))
		if got := recvWithin(t, link); got[19] != byte(10+i) {
			t.Fatalf("person %d not heard", i)
		}
		link.markHeard()
	}
}

func TestEvictionSparesTheRelayWhereSomeoneIsHeard(t *testing.T) {
	link := newRelayLink(newFakeRelayChannel(), linkTestEndpoint("a", "10.0.0.1"))
	defer link.Close()
	inUse := newFakeRelayChannel()
	link.keepStandby(inUse, linkTestEndpoint("b", "10.0.0.2"), linkTestAlloc("x"), false)
	link.standbyList()[0].lastRTP.Store(time.Now().UnixNano())
	for i := 0; i < maxStandbyRelays+2; i++ {
		link.keepStandby(newFakeRelayChannel(), linkTestEndpoint("n", "10.0.1."+string(rune('1'+i))), linkTestAlloc("x"), false)
	}
	if !isOpen(inUse) {
		t.Fatal("closed the relay where someone is heard")
	}
}

// Log of 15/12 14:38: the elected relay was not open, another one of the list was.
func TestGroupMoveStartsOnAnOpenRelay(t *testing.T) {
	elected, open := linkTestEndpoint("gru1c01", "57.144.67.57"), linkTestEndpoint("bsb1c01", "57.144.137.57")
	list := &groupCallRelay{Tokens: [][]byte{[]byte("a"), []byte("b")}, Endpoints: []groupCallRelayEndpoint{
		{RelayName: "gru1c01", IPv4: "57.144.67.57", Port: 3478, TokenID: 0},
		{RelayName: "bsb1c01", IPv4: "57.144.137.57", Port: 3478, TokenID: 1},
	}}
	link := newRelayLink(newFakeRelayChannel(), linkTestEndpoint("gru1c03", "57.145.31.57"))
	defer link.Close()
	if got := link.readyGroupTarget(list, elected); got != elected {
		t.Fatalf("nothing open: %v, want the elected relay", got)
	}
	link.keepStandby(newFakeRelayChannel(), open, linkTestAlloc("race"), false)
	got := link.readyGroupTarget(list, elected)
	if got == nil || got.relayName != "bsb1c01" || got.tokenID != 1 {
		t.Fatalf("got %v, want the open relay as the group lists it", got)
	}
	eng := &engine{c: &Client{log: zerolog.Nop()}, calls: map[string]*engineCall{}}
	if err := eng.moveGroupRelay(t.Context(), "C", link, got, linkTestAlloc("direct")); err != nil {
		t.Fatal(err)
	}
	if got := link.readyGroupTarget(list, elected); got != nil {
		t.Fatalf("moved again to %v before the elected relay was open", got)
	}
	link.keepStandby(newFakeRelayChannel(), elected, linkTestAlloc("joined"), true)
	if got := link.readyGroupTarget(list, elected); got != elected {
		t.Fatalf("elected relay open: %v, want it", got)
	}
	if got := link.readyGroupTarget(list, nil); got != nil {
		t.Fatalf("no move elected: %v", got)
	}
}

func TestRefusedAllocationLoggedOncePerRelay(t *testing.T) {
	var out bytes.Buffer
	link := newRelayLink(newFakeRelayChannel(), linkTestEndpoint("a", "10.0.0.1"))
	link.log = zerolog.New(&out).Level(zerolog.ErrorLevel)
	for range 3 {
		link.reportRefusal("a", stun.MsgAllocateSuccess)
		link.reportRefusal("a", stun.MsgAllocateError)
		link.reportRefusal("b", stun.MsgAllocateError)
	}
	if n := bytes.Count(out.Bytes(), []byte("refused")); n != 2 {
		t.Fatalf("logged %d times, want once per relay: %s", n, out.String())
	}
}
