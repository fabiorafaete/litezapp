package meowcaller

import (
	"errors"
	"testing"

	"go.mau.fi/whatsmeow/types"
)

func moderationEngine(t *testing.T) (*Call, func() int, func(int) (string, map[string]any)) {
	t.Helper()
	e, call, sent := heartbeatEngine(true, true)
	e.calls["CID"].groupUpdate = &groupCallUpdate{CallID: "CID", Participants: []groupCallParticipant{{
		JID: types.NewJID("111", types.HiddenUserServer), PN: types.NewJID("5511999", types.DefaultUserServer),
		State: "connected",
		Devices: []groupCallDevice{
			{JID: types.JID{User: "111", Device: 2, Server: types.HiddenUserServer}},
			{JID: types.JID{User: "111", Device: 5, Server: types.HiddenUserServer}},
		},
	}, {JID: types.NewJID("222", types.HiddenUserServer), State: "connected"}}}
	return call, func() int { return len(sent()) }, func(i int) (string, map[string]any) {
		n := sent()[i]
		child := n.GetChildren()[0]
		attrs := map[string]any{"to": n.Attrs["to"]}
		for k, v := range child.Attrs {
			attrs[k] = v
		}
		return child.Tag, attrs
	}
}

func TestPeerMuteRequestGoesToEachDevice(t *testing.T) {
	call, count, node := moderationEngine(t)
	ids, err := call.RequestParticipantMute(types.NewJID("5511999", types.DefaultUserServer)) // matched by phone too
	if err != nil || len(ids) != 2 || count() != 2 {
		t.Fatalf("ids=%v err=%v sent=%d", ids, err, count())
	}
	tag, attrs := node(1)
	if tag != "mute_v2" || attrs["request-state"] != "1" || attrs["mute-state"] != nil || attrs["call-id"] != "CID" {
		t.Fatalf("mute request %s %v", tag, attrs)
	}
	if attrs["to"] != (types.JID{User: "111", Device: 5, Server: types.HiddenUserServer}) {
		t.Fatalf("sent to %v", attrs["to"])
	}
	if _, err = call.RequestParticipantMute(types.NewJID("222", types.HiddenUserServer)); err != nil || count() != 3 {
		t.Fatalf("no device in the roster must go to the user: err=%v sent=%d", err, count())
	}
	if _, attrs = node(2); attrs["to"] != types.NewJID("222", types.HiddenUserServer) {
		t.Fatalf("fallback sent to %v", attrs["to"])
	}
}

func TestRemoveUserGoesToTheCall(t *testing.T) {
	call, count, node := moderationEngine(t)
	id, err := call.RemoveParticipant(types.JID{User: "111", Device: 2, Server: types.HiddenUserServer})
	if err != nil || id == "" || count() != 1 {
		t.Fatalf("id=%q err=%v", id, err)
	}
	tag, attrs := node(0)
	if tag != "remove_user" || attrs["jid"] != types.NewJID("111", types.HiddenUserServer) ||
		attrs["to"] != types.NewJID("CID", "call") || attrs["call-creator"] == nil {
		t.Fatalf("remove %s %v", tag, attrs)
	}
	if _, err = call.RemoveParticipant(types.NewJID("999", types.HiddenUserServer)); !errors.Is(err, ErrNotInCall) {
		t.Fatalf("someone not in the call: %v", err)
	}
	var none *Call
	if _, err = none.RemoveParticipant(types.EmptyJID); err == nil {
		t.Fatal("nil call must fail")
	}
}
