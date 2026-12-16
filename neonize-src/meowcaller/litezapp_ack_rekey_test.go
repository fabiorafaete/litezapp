package meowcaller

// LiteZapp: a group_info rekey="1" in a call ACK (the ACK of Call.AddParticipant's invite offer)
// must be answered, or after adding someone nobody receives the media key and nobody hears anybody.

import (
	"testing"

	waBinary "go.mau.fi/whatsmeow/binary"
	"go.mau.fi/whatsmeow/types"
)

func ackWithGroupInfo(creator types.JID, txID string, rekey bool, withRemotePID bool) *waBinary.Node {
	self := types.NewADJID("300", 0, 2)
	peer := types.NewADJID("400", 0, 5)
	peerDevice := waBinary.Attrs{"jid": peer}
	if withRemotePID {
		peerDevice["pid"] = "0"
	}
	info := waBinary.Attrs{
		"call-id": "GROUP", "call-creator": creator,
		"transaction-id": txID, "connected-limit": "32", "media": "audio",
	}
	if rekey {
		info["rekey"] = "1"
	}
	return &waBinary.Node{
		Tag:   "ack",
		Attrs: waBinary.Attrs{"class": "call", "type": "offer", "id": "REQUEST"},
		Content: []waBinary.Node{{
			Tag: "group_info", Attrs: info,
			Content: []waBinary.Node{
				{Tag: "user", Attrs: waBinary.Attrs{"jid": self.ToNonAD(), "state": "connected"},
					Content: []waBinary.Node{{Tag: "device", Attrs: waBinary.Attrs{"jid": self, "pid": "1"}}}},
				{Tag: "user", Attrs: waBinary.Attrs{"jid": peer.ToNonAD(), "state": "connected"},
					Content: []waBinary.Node{{Tag: "device", Attrs: peerDevice}}},
			},
		}},
	}
}

type rekeyCall struct {
	callID string
	txID   uint32
}

func TestAckRekeyRequestIsAnswered(t *testing.T) {
	eng, _, creator := testGroupEngine("GROUP")
	eng.testOwnLID = types.NewADJID("300", 0, 2)
	eng.calls["GROUP"].direction = CallDirectionOutgoing
	var got []rekeyCall
	eng.ackRekeyHook = func(callID string, txID uint32) { got = append(got, rekeyCall{callID, txID}) }

	eng.onCallAck(ackWithGroupInfo(creator, "9", true, true))
	if len(got) != 1 || got[0] != (rekeyCall{"GROUP", 9}) {
		t.Fatalf("rekey answers = %+v, want one for transaction 9", got)
	}
}

func TestAckWithoutRekeyIsNotAnswered(t *testing.T) {
	eng, _, creator := testGroupEngine("GROUP")
	eng.testOwnLID = types.NewADJID("300", 0, 2)
	var got []rekeyCall
	eng.ackRekeyHook = func(callID string, txID uint32) { got = append(got, rekeyCall{callID, txID}) }

	eng.onCallAck(ackWithGroupInfo(creator, "9", false, true))
	if len(got) != 0 {
		t.Fatalf("answered a rekey nobody requested: %+v", got)
	}
}

func TestAckRekeyWaitsForRemotePIDOfSameTransaction(t *testing.T) {
	eng, _, creator := testGroupEngine("GROUP")
	eng.testOwnLID = types.NewADJID("300", 0, 2)
	var got []rekeyCall
	eng.ackRekeyHook = func(callID string, txID uint32) { got = append(got, rekeyCall{callID, txID}) }

	eng.onCallAck(ackWithGroupInfo(creator, "9", true, false))
	if len(got) != 0 {
		t.Fatalf("answered before any remote device had a PID: %+v", got)
	}
	// The same transaction now names the remote device's PID: the request is answered once.
	eng.onCallAck(ackWithGroupInfo(creator, "9", false, true))
	if len(got) != 1 || got[0] != (rekeyCall{"GROUP", 9}) {
		t.Fatalf("rekey answers = %+v, want one for transaction 9", got)
	}
	eng.onCallAck(ackWithGroupInfo(creator, "9", false, true))
	if len(got) != 1 {
		t.Fatalf("pending rekey answered twice: %+v", got)
	}
}

func TestAckRekeyPendingIsDroppedByNewerTransaction(t *testing.T) {
	eng, _, creator := testGroupEngine("GROUP")
	eng.testOwnLID = types.NewADJID("300", 0, 2)
	var got []rekeyCall
	eng.ackRekeyHook = func(callID string, txID uint32) { got = append(got, rekeyCall{callID, txID}) }

	eng.onCallAck(ackWithGroupInfo(creator, "9", true, false))
	eng.onCallAck(ackWithGroupInfo(creator, "10", false, true))
	if len(got) != 0 {
		t.Fatalf("answered a stale transaction's rekey: %+v", got)
	}
}

// A later transaction that lists the connected devices without PIDs (an invite or a departure)
// must not drop them from media: they keep the PIDs of the committed roster.
func TestNewTransactionWithoutPIDsKeepsConnectedDevicesPIDs(t *testing.T) {
	eng, _, creator := testGroupEngine("GROUP")
	b := types.NewADJID("400", 0, 5)
	c := types.NewADJID("500", 0, 19)
	d := types.NewADJID("600", 0, 3)
	roster := func(tx uint32, withPIDs bool, extra ...groupCallParticipant) groupCallUpdate {
		u := groupCallUpdate{CallID: "GROUP", CallCreator: creator, TransactionID: tx,
			Participants: []groupCallParticipant{
				{JID: b.ToNonAD(), State: "connected", Devices: []groupCallDevice{{JID: b}}},
				{JID: c.ToNonAD(), State: "connected", Devices: []groupCallDevice{{JID: c}}},
			}}
		if withPIDs {
			u.Participants[0].Devices[0].PID, u.Participants[0].Devices[0].HasPID = 0, true
			u.Participants[1].Devices[0].PID, u.Participants[1].Devices[0].HasPID = 2, true
		}
		u.Participants = append(u.Participants, extra...)
		return u
	}
	if !eng.applyGroupUpdate(roster(22, true)) {
		t.Fatal("roster with PIDs was not applied")
	}
	invited := groupCallParticipant{JID: d.ToNonAD(), State: "ringing", Devices: []groupCallDevice{{JID: d}}}
	if !eng.applyGroupUpdate(roster(42, false, invited)) {
		t.Fatal("newer roster was not applied")
	}
	got := eng.calls["GROUP"].groupUpdate
	if got.TransactionID != 42 {
		t.Fatalf("transaction = %d, want 42", got.TransactionID)
	}
	for i, want := range []uint32{0, 2} {
		dev := got.Participants[i].Devices[0]
		if !dev.HasPID || dev.PID != want {
			t.Fatalf("participant %d device = %+v, want PID %d kept", i, dev, want)
		}
	}
	if got.Participants[2].Devices[0].HasPID {
		t.Fatal("a ringing device received a PID")
	}
	// A device that left is not given its old PID back.
	left := roster(44, false)
	left.Participants[1].State = "left"
	eng.applyGroupUpdate(left)
	if eng.calls["GROUP"].groupUpdate.Participants[1].Devices[0].HasPID {
		t.Fatal("a departed device kept its PID")
	}
}
