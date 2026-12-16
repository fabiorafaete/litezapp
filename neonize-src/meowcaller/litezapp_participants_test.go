package meowcaller

import (
	"testing"

	"go.mau.fi/whatsmeow/types"
)

func upgradeEngine(t *testing.T, withEpoch bool) (*engine, *Call) {
	t.Helper()
	eng, call, creator := testGroupEngine("CALL")
	self := types.NewADJID("300", 0, 21)
	peer := types.JID{User: "400", Server: types.HiddenUserServer, Device: 19}
	invitee := types.JID{User: "500", Server: types.HiddenUserServer}
	eng.testOwnLID = self
	m := eng.calls["CALL"]
	m.group = false
	m.relay = &relayData{}
	m.from = peer
	eng.applyGroupUpdate(groupCallUpdate{CallID: "CALL", CallCreator: creator, TransactionID: 12,
		Participants: []groupCallParticipant{
			{JID: self.ToNonAD(), State: "connected", Devices: []groupCallDevice{{JID: self}}},
			{JID: peer.ToNonAD(), State: "connected", Devices: []groupCallDevice{{JID: peer}}},
			{JID: invitee, State: "invited", Devices: []groupCallDevice{{JID: invitee}}},
		}})
	if withEpoch {
		m.hasGroupEpoch = true
	}
	return eng, call
}

func TestInviteeTerminateKeepsCall(t *testing.T) {
	eng, _ := upgradeEngine(t, true)
	if !eng.keepCallOnTerminate("CALL", types.JID{User: "500", Server: types.HiddenUserServer, Device: 3}, "timeout") {
		t.Fatal("an invitee's terminate ended the call while the first person is connected")
	}
	if eng.calls["CALL"] == nil {
		t.Fatal("call removed")
	}
}

func TestLastPeerTerminateEndsCall(t *testing.T) {
	eng, _ := upgradeEngine(t, true)
	if eng.keepCallOnTerminate("CALL", types.JID{User: "400", Server: types.HiddenUserServer, Device: 19}, "") {
		t.Fatal("the last connected peer left but the call was kept")
	}
}

func TestUnformedUpgradeRevertsToDirect(t *testing.T) {
	eng, call := upgradeEngine(t, false)
	server := types.NewJID("CALL", "call")
	if !eng.keepCallOnTerminate("CALL", server, "group_call_ended") {
		t.Fatal("the direct call ended when the invitee did not answer")
	}
	m := eng.calls["CALL"]
	if m.group || m.groupUpdate != nil || m.from.User != "400" {
		t.Fatalf("not reverted to the direct call: group=%v from=%s", m.group, m.from)
	}
	state, _ := call.GroupState()
	if len(state.Participants) != 1 || state.Participants[0].JID.User != "400" {
		t.Fatalf("roster after revert = %+v, want only the first person", state.Participants)
	}
	// From now on the peer's terminate ends it as a direct call.
	if eng.keepCallOnTerminate("CALL", types.JID{User: "400", Server: types.HiddenUserServer}, "") {
		t.Fatal("the direct call ignored the peer's terminate")
	}
}

func TestFormedGroupServerEndEndsCall(t *testing.T) {
	eng, _ := upgradeEngine(t, true)
	if eng.keepCallOnTerminate("CALL", types.NewJID("CALL", "call"), "group_call_ended") {
		t.Fatal("the server ended a formed group call but it was kept")
	}
}

func TestAnsweringDeviceIsTheOneThatAccepted(t *testing.T) {
	m := &engineCall{}
	phone := types.JID{User: "400", Server: types.HiddenUserServer}
	web := types.JID{User: "400", Server: types.HiddenUserServer, Device: 19}
	m.rememberPreacceptDevice(groupCallDevice{JID: web, CapabilityVersion: 1, Capability: []byte{1}})
	m.rememberPreacceptDevice(groupCallDevice{JID: phone, CapabilityVersion: 1, Capability: []byte{2}})
	m.invitePeerDevice = groupCallDevice{JID: phone, CapabilityVersion: 1, Capability: []byte{2}}
	got := m.answeringDevice(web)
	if got.JID != web || got.Capability[0] != 1 {
		t.Fatalf("answering device = %+v, want the web device with its capability", got)
	}
	other := types.JID{User: "400", Server: types.HiddenUserServer, Device: 24}
	if got = m.answeringDevice(other); got.JID != other || len(got.Capability) == 0 {
		t.Fatalf("unknown answering device = %+v, want its JID with a capability", got)
	}
}

func TestSoftLimit(t *testing.T) {
	if softLimit(0.5) != 0.5 || softLimit(-0.9) != -0.9 {
		t.Fatal("a single voice must pass unchanged")
	}
	for _, x := range []float32{1, 2, 5, 31} {
		y := softLimit(x)
		if y <= softLimitKnee || y > 1 || softLimit(-x) != -y {
			t.Fatalf("softLimit(%v) = %v, want in (knee, 1] and odd", x, y)
		}
	}
	if softLimit(2) <= softLimit(1.2) {
		t.Fatal("must stay monotonic")
	}
}
