package meowcaller

import (
	"testing"
	"time"

	"github.com/purpshell/meowcaller/rtp"
	"github.com/purpshell/meowcaller/signaling"
	"github.com/rs/zerolog"
	"go.mau.fi/whatsmeow/types"
)

func TestSelfRejoinClearsExpiredRelayAndBuildsDeviceIdentityRekey(t *testing.T) {
	self := types.JID{User: "100000000000002", Device: 21, Server: "lid"}
	peerA := types.JID{User: "10000000000001", Device: 19, Server: "lid"}
	peerB := types.JID{User: "100000000000004", Device: 0, Server: "lid"}
	eng := &engine{
		c:          &Client{log: zerolog.Nop()},
		calls:      make(map[string]*engineCall),
		testOwnLID: self,
	}

	m := &engineCall{
		call:    &Call{eng: eng, id: "REJOIN1", peer: peerB},
		creator: peerB,
		group:   true,
		groupUpdate: &groupCallUpdate{
			CallID:        "REJOIN1",
			TransactionID: 20,
			Participants: []groupCallParticipant{
				{JID: self.ToNonAD(), State: "connected", Devices: []groupCallDevice{{JID: self, PID: 1, HasPID: true}}},
				{JID: peerA.ToNonAD(), State: "connected", Devices: []groupCallDevice{{JID: peerA, PID: 2, HasPID: true}}},
				{JID: peerB.ToNonAD(), State: "connected", Devices: []groupCallDevice{{JID: peerB, PID: 0, HasPID: true}}},
			},
			Relay: &groupCallRelay{
				TransactionID: 20,
				Endpoints:     []groupCallRelayEndpoint{{RelayName: "bsb1c01", IPv4: "57.144.137.57", Port: 3478}},
				Tokens:        [][]byte{[]byte("old-token")},
			},
		},
	}

	left := leftGroupCall(m, "hangup")
	if left == nil {
		t.Fatal("expected leftGroupCall to return joinable entry")
	}
	if left.update.Relay != nil {
		t.Fatal("expected leftGroupCall to clear expired pre-hangup Relay")
	}
	if len(left.update.Participants) != 3 {
		t.Fatalf("expected 3 participants preserved, got %d", len(left.update.Participants))
	}

	eng.rememberJoinable(*left)
	// updateJoinable também não pode reidratar Relay expirado antes do reingresso.
	updated := eng.updateJoinable(groupCallUpdate{
		CallID:        "REJOIN1",
		TransactionID: 21,
		Participants: []groupCallParticipant{
			{JID: peerA.ToNonAD(), State: "connected", Devices: []groupCallDevice{{JID: peerA}}},
			{JID: peerB.ToNonAD(), State: "connected", Devices: []groupCallDevice{{JID: peerB}}},
		},
	})
	if !updated {
		t.Fatal("expected updateJoinable to return true")
	}
	eng.joinable.mu.Lock()
	if eng.joinable.entries["REJOIN1"].update.Relay != nil {
		eng.joinable.mu.Unlock()
		t.Fatal("expected updateJoinable to keep Relay nil")
	}
	eng.joinable.mu.Unlock()

	node, err := signaling.BuildGroupEncRekey(signaling.GroupEncRekeyParams{
		CallID:         "REJOIN1",
		To:             peerA,
		CallCreator:    peerB,
		TransactionID:  31,
		RequestID:      "req-1",
		DeviceIdentity: []byte{0x01, 0x02, 0x03},
		DeviceKey: signaling.OfferDeviceKey{
			DeviceJid:  peerA,
			Ciphertext: []byte{0xaa, 0xbb},
			EncType:    "pkmsg",
		},
	})
	if err != nil {
		t.Fatalf("BuildGroupEncRekey: %v", err)
	}
	encRekey := findChild(&node, "enc_rekey")
	if encRekey == nil || findChild(encRekey, "device-identity") == nil {
		t.Fatal("expected <device-identity> inside pkmsg <enc_rekey>")
	}
}

func TestRemoteParticipantLeaveAndRejoinPreservesRelayAndResetsReorder(t *testing.T) {
	self := types.JID{User: "100000000000002", Device: 21, Server: "lid"}
	peerA := types.JID{User: "10000000000001", Device: 19, Server: "lid"}
	peerB := types.JID{User: "100000000000004", Device: 0, Server: "lid"}
	eng := &engine{
		c:          &Client{log: zerolog.Nop()},
		calls:      make(map[string]*engineCall),
		testOwnLID: self,
	}
	nudge := make(chan struct{}, 1)
	m := eng.entry("SYM1")
	m.call = &Call{eng: eng, id: "SYM1", peer: peerB}
	m.group = true
	m.relayNudge = nudge
	m.groupUpdate = &groupCallUpdate{
		CallID:        "SYM1",
		TransactionID: 20,
		Participants: []groupCallParticipant{
			{JID: self.ToNonAD(), State: "connected", Devices: []groupCallDevice{{JID: self, PID: 1, HasPID: true}}},
			{JID: peerA.ToNonAD(), State: "connected", Devices: []groupCallDevice{{JID: peerA, PID: 2, HasPID: true}}},
			{JID: peerB.ToNonAD(), State: "connected", Devices: []groupCallDevice{{JID: peerB, PID: 0, HasPID: true}}},
		},
		Relay: &groupCallRelay{
			TransactionID: 20,
			Endpoints: []groupCallRelayEndpoint{
				{RelayName: "bsb1c01", IPv4: "57.144.137.57", Port: 3478, TokenID: 0},
			},
			Tokens: [][]byte{[]byte("valid-relay-tok")},
		},
	}

	// Participante B sai em um group_update sem <relay> (has_relay=false).
	if !eng.applyGroupUpdate(groupCallUpdate{
		CallID:        "SYM1",
		TransactionID: 21,
		Participants: []groupCallParticipant{
			{JID: self.ToNonAD(), State: "connected", Devices: []groupCallDevice{{JID: self}}},
			{JID: peerA.ToNonAD(), State: "connected", Devices: []groupCallDevice{{JID: peerA}}},
		},
	}) {
		t.Fatal("expected applyGroupUpdate leave to succeed")
	}
	if m.groupUpdate.Relay == nil {
		t.Fatal("expected m.groupUpdate.Relay to be preserved on roster-only update")
	}
	select {
	case <-nudge:
	default:
		t.Fatal("expected relayNudge to wake so subscribed_pids updates on leave")
	}

	// Participante B reingressa com novo PID=3 sem <relay>.
	if !eng.applyGroupUpdate(groupCallUpdate{
		CallID:        "SYM1",
		TransactionID: 22,
		Participants: []groupCallParticipant{
			{JID: self.ToNonAD(), State: "connected", Devices: []groupCallDevice{{JID: self}}},
			{JID: peerA.ToNonAD(), State: "connected", Devices: []groupCallDevice{{JID: peerA}}},
			{JID: peerB.ToNonAD(), State: "connected", Devices: []groupCallDevice{{JID: peerB, PID: 3, HasPID: true}}},
		},
	}) {
		t.Fatal("expected applyGroupUpdate rejoin to succeed")
	}
	pids := connectedRemoteParticipantPIDs(*m.groupUpdate, self.String())
	if len(pids) != 2 || pids[0] != 2 || pids[1] != 3 {
		t.Fatalf("expected subscribed PIDs [2 3] after remote rejoin, got %v", pids)
	}

	// audioReorder.Retain deve limpar janela antiga de SSRC que saiu para que seq=1 ao voltar não seja descartado.
	rb := newAudioReorderBuffer()
	const ssrcB = uint32(0x12345678)
	now := time.Now()
	_, _ = rb.Push(now, unprotectedParticipantMedia{Header: rtp.RtpHeader{Ssrc: ssrcB, SequenceNumber: 50}})
	if !rb.TooOldOrDuplicate(ssrcB, 1) {
		t.Fatal("expected seq=1 to look late while seq=51 is still expected")
	}
	rb.Retain([]uint32{0x99999999}) // B saiu do roster ativo
	if rb.TooOldOrDuplicate(ssrcB, 1) {
		t.Fatal("expected seq=1 to be accepted after SSRC left and rejoined")
	}
}

func TestGroupFallbackEndpointsPrioritizesAuthToken(t *testing.T) {
	relayUpdate := &groupCallRelay{
		TransactionID: 28,
		Endpoints: []groupCallRelayEndpoint{
			{RelayName: "for2c02", IPv4: "57.144.165.57", Port: 3478, TokenID: 2, AuthTokenID: 0},
			{RelayName: "for2c01", IPv4: "57.144.129.57", Port: 3478, TokenID: 1, AuthTokenID: 1},
			{RelayName: "gru1c02", IPv4: "157.240.226.133", Port: 3478, TokenID: 0, AuthTokenID: 1},
			{RelayName: "fna", IPv4: "200.208.121.227", Port: 3480, TokenID: 0, AuthTokenID: 1, IsFNA: true},
		},
		Tokens: [][]byte{[]byte("t0"), []byte("t1"), []byte("t2")},
	}
	current := &relayEndpoint{
		relayName: "for2c02",
		addresses: []relayAddress{{ipv4: "57.144.165.57", port: 3478}},
	}
	cands := groupFallbackEndpoints(relayUpdate, current)
	if len(cands) != 2 {
		t.Fatalf("expected 2 non-FNA fallback endpoints, got %d", len(cands))
	}
	if cands[0].relayName != "for2c01" || cands[1].relayName != "gru1c02" {
		t.Fatalf("unexpected fallback order: %s, %s", cands[0].relayName, cands[1].relayName)
	}
}
