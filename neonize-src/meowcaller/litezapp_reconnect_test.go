package meowcaller

import (
	"context"
	"testing"
	"time"

	"github.com/rs/zerolog"
	"go.mau.fi/whatsmeow/types"
)

func TestReconnectorKeepsLoopOnlyWhileRecoverable(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	link := newRelayLink(nil, nil)
	r := &relayReconnector{}

	if r.waitForReconnect(ctx, link) {
		t.Fatal("a link that never carried packets must end the loop as before")
	}
	r.observeRx()
	if !r.waitForReconnect(ctx, link) || !r.lost.Load() {
		t.Fatal("a failed link that carried packets must wait for the reconnect")
	}
	r.observeRx()
	if r.lost.Load() {
		t.Fatal("a packet back must clear the lost flag")
	}
	r.failed.Store(true)
	if r.waitForReconnect(ctx, link) {
		t.Fatal("after giving up the loop must end")
	}
	r.failed.Store(false)
	cancel()
	if r.waitForReconnect(ctx, link) {
		t.Fatal("an ended call must end the loop")
	}
}

func TestReconnectorSilence(t *testing.T) {
	r := &relayReconnector{}
	if r.silentFor(time.Now()) != 0 {
		t.Fatal("no packet yet is not silence")
	}
	r.lastRx.Store(time.Now().Add(-10 * time.Second).UnixNano())
	if r.silentFor(time.Now()) < relayLostAfter {
		t.Fatal("10 s without packets must count as a lost link")
	}
}

func TestFallbackEndpointsOrderAndDedup(t *testing.T) {
	ep := func(name string, ip string, fna bool, auth uint32) relayEndpoint {
		return relayEndpoint{relayName: name, isFNA: fna, authTokenID: auth,
			addresses: []relayAddress{{ipv4: ip, port: 3478}}}
	}
	rd := &relayData{endpoints: []relayEndpoint{
		ep("fna", "10.0.0.1", true, 0),
		ep("plain", "10.0.0.2", false, 0),
		ep("auth", "10.0.0.3", false, 7),
		ep("auth-dup", "10.0.0.3", false, 7),
		ep("fna2", "10.0.0.4", true, 0),
	}}
	got := fallbackEndpoints(rd, &rd.endpoints[0])
	var names []string
	for _, e := range got {
		names = append(names, e.relayName)
	}
	want := []string{"auth", "plain", "fna2"}
	if len(names) != len(want) {
		t.Fatalf("fallback = %v, want %v", names, want)
	}
	for i := range want {
		if names[i] != want[i] {
			t.Fatalf("fallback = %v, want %v", names, want)
		}
	}
	if fallbackEndpoints(nil, nil) != nil {
		t.Fatal("no relay data must give no fallback")
	}
}

func TestInboundDirectPrefersMetaRelayGroupSkipsFNA(t *testing.T) {
	rd := &relayData{relayTokens: [][]byte{[]byte("t")}, endpoints: []relayEndpoint{
		{relayName: "bsb", addresses: []relayAddress{{ipv4: "1.1.1.1", port: 3478}}},
		{relayName: "fna", isFNA: true, authTokenID: 1, addresses: []relayAddress{{ipv4: "2.2.2.2", port: 3480}}},
	}}
	if got := getMediaRelayEndpoint(rd, true); got.relayName != "bsb" {
		t.Fatalf("received 1:1 call relay = %s, want the offer's Meta relay", got.relayName)
	}
	rd.group = true
	if got := getMediaRelayEndpoint(rd, true); got.relayName != "bsb" {
		t.Fatalf("received group relay = %s, want the non-FNA relay every participant picks", got.relayName)
	}
	rd.group = false
	if got := getMediaRelayEndpoint(rd, false); got.relayName != "bsb" {
		t.Fatalf("placed call relay = %s, want bsb", got.relayName)
	}
}

func TestInviteIdentitiesOnLID(t *testing.T) {
	peer := types.NewJID("10000000000003", types.HiddenUserServer)
	self := types.NewJID("100000000000002", types.HiddenUserServer)
	pnDevice := types.JID{User: "558590000024", Server: types.DefaultUserServer, Device: 0}
	got := deviceOnLID(pnDevice, peer)
	if got.Server != types.HiddenUserServer || got.User != peer.User || got.Device != 0 {
		t.Fatalf("phone-number device = %s, want the peer's LID", got)
	}
	lidDevice := types.JID{User: peer.User, Server: types.HiddenUserServer, Device: 19}
	if deviceOnLID(lidDevice, peer) != lidDevice {
		t.Fatal("a LID device must be kept")
	}
	if deviceOnLID(pnDevice, types.JID{User: "1", Server: types.DefaultUserServer}) != pnDevice {
		t.Fatal("without the account's LID the device must be kept")
	}
	pnCreator := types.NewJID("558590000024", types.DefaultUserServer)
	if creatorOnLID(pnCreator, peer, self, true) != peer {
		t.Fatal("a received call's creator is the peer")
	}
	if creatorOnLID(pnCreator, peer, self, false) != self {
		t.Fatal("a placed call's creator is this client")
	}
	if creatorOnLID(peer, peer, self, true) != peer {
		t.Fatal("a LID creator must be kept")
	}
}

func TestGroupAllocateResentWhenPIDsChange(t *testing.T) {
	s := newGroupRelayAllocateStateWithHBHFEC(nil, nil, [2]uint32{1, 2})
	ep := &relayEndpoint{relayName: "bsb", addresses: []relayAddress{{ipv4: "1.2.3.4", port: 3478}}}
	relayUpdate := &groupCallRelay{TransactionID: 1, Key: []byte("k"), Tokens: [][]byte{[]byte("t")},
		Endpoints: []groupCallRelayEndpoint{{RelayName: "bsb", IPv4: "1.2.3.4", Port: 3478}}}
	sent := 0
	send := func([]byte) error { sent++; return nil }
	apply := func(pids []uint32) bool {
		ok, err := s.ApplyWithSubscriptions(ep, relayUpdate, [9]uint32{}, 0, pids, [12]byte{}, send)
		if err != nil {
			t.Fatal(err)
		}
		return ok
	}
	if !apply([]uint32{2, 0}) {
		t.Fatal("first group allocate not sent")
	}
	if apply([]uint32{0, 2}) {
		t.Fatal("same PIDs, same relay transaction: must not resend")
	}
	if !apply([]uint32{2}) {
		t.Fatal("a participant left: subscriptions must be resent")
	}
	if !apply([]uint32{2, 0}) {
		t.Fatal("a participant came back: subscriptions must be resent")
	}
	if sent != 3 {
		t.Fatalf("sent = %d, want 3", sent)
	}
}

func TestGroupRelaySelectionMatchesReference(t *testing.T) {
	tokens := [][]byte{[]byte("a"), nil, []byte("c")}
	ep := func(name string, port uint16, token uint32, fna bool) relayEndpoint {
		return relayEndpoint{relayName: name, tokenID: token, isFNA: fna,
			addresses: []relayAddress{{ipv4: "10.0.0." + name, port: port}}}
	}
	rd := &relayData{group: true, relayTokens: tokens, endpoints: []relayEndpoint{
		ep("1", 3480, 0, true),  // FNA: never
		ep("2", 3478, 1, false), // empty token: never
		ep("3", 3478, 0, false), // first usable
		ep("4", 3480, 2, false), // web client port wins
	}}
	if got := selectGroupRelayEndpoint(rd); got == nil || got.relayName != "4" {
		t.Fatalf("selected %+v, want 4 (port 3480)", got)
	}
	rd.endpoints = rd.endpoints[:3]
	if got := selectGroupRelayEndpoint(rd); got == nil || got.relayName != "3" {
		t.Fatalf("selected %+v, want 3 (first usable)", got)
	}
}

func TestGroupRelayMigratesWhenSelectionDiffers(t *testing.T) {
	relayUpdate := &groupCallRelay{Key: []byte("k"), Tokens: [][]byte{[]byte("t")},
		Endpoints: []groupCallRelayEndpoint{
			{RelayName: "bsb1c01", IPv4: "57.144.137.57", Port: 3478},
			{RelayName: "for2c01", IPv4: "57.144.129.57", Port: 3478},
		}}
	direct := &relayEndpoint{relayName: "for2c01", addresses: []relayAddress{{ipv4: "57.144.129.57", port: 3478}}}
	got, err := groupRelayMigrationTarget(direct, relayUpdate, false)
	if err != nil || got == nil || got.relayName != "bsb1c01" {
		t.Fatalf("target = %+v, %v; want bsb1c01 even though for2c01 is still listed", got, err)
	}
	same := &relayEndpoint{relayName: "bsb1c01", addresses: []relayAddress{{ipv4: "57.144.137.57", port: 3478}}}
	if got, err := groupRelayMigrationTarget(same, relayUpdate, true); err != nil || got != nil {
		t.Fatalf("already on the selected relay: target = %+v, %v", got, err)
	}
}

func TestRecoverMediaPanicCancelsLoopWithoutCrashing(t *testing.T) { // LiteZapp (C2)
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() {
		defer close(done)
		defer recoverMediaPanic(zerolog.Nop(), "CID", "test_goroutine", cancel)
		panic("simulated media goroutine panic")
	}()
	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("panicking goroutine did not exit cleanly")
	}
	if ctx.Err() == nil {
		t.Fatal("recoverMediaPanic did not cancel stopLoop context")
	}
}

func TestMigrateGroupRelayRejectsClosedLinkUnderMoveMu(t *testing.T) { // LiteZapp (Q3)
	eng := &engine{c: &Client{log: zerolog.Nop()}}
	ch := newFakeRelayChannel()
	ep := &relayEndpoint{relayName: "bsb", addresses: []relayAddress{{ipv4: "127.0.0.1", port: 3478}}}
	link := newRelayLink(ch, ep)
	_ = link.Close()
	if err := eng.migrateGroupRelay(context.Background(), "CID", link, ep); err == nil {
		t.Fatal("expected error when migrating a closed relayLink")
	}
}

func TestOnUnsupportedCodecReplaysAndNotifiesOnce(t *testing.T) { // LiteZapp (QL1)
	c := &Call{}
	c.markUnsupportedCodec("opus")
	var got []string
	c.OnUnsupportedCodec(func(codec string) {
		got = append(got, codec)
	})
	c.markUnsupportedCodec("opus")
	if len(got) != 1 || got[0] != "opus" {
		t.Fatalf("OnUnsupportedCodec = %v, want [opus] once", got)
	}
}
