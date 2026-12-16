package meowcaller

import (
	"context"
	"slices"
	"testing"

	waBinary "go.mau.fi/whatsmeow/binary"
	"go.mau.fi/whatsmeow/types"
	"go.mau.fi/whatsmeow/types/events"
)

func joinableEngine(t *testing.T) (*engine, *[]bool) {
	t.Helper()
	eng, _ := upgradeEngine(t, true)
	var got []bool
	eng.c.OnJoinableCall(func(_ JoinableCall, active bool) { got = append(got, active) })
	return eng, &got
}

func TestHangupLeavesGroupCallJoinable(t *testing.T) {
	eng, seen := joinableEngine(t)
	eng.finishCall("CALL", "hangup")
	calls := eng.c.JoinableCalls()
	if len(calls) != 1 || len(calls[0].Participants) != 1 || calls[0].Participants[0].JID.User != "400" {
		t.Fatalf("joinable = %+v, want the call with the one still connected", calls)
	}
	if len(*seen) != 1 || !(*seen)[0] {
		t.Fatalf("events = %v, want one active", *seen)
	}
}

func TestJoinableFollowsRosterAndEnds(t *testing.T) {
	eng, seen := joinableEngine(t)
	eng.finishCall("CALL", "hangup")
	creator := types.NewJID("100", types.HiddenUserServer)
	eng.applyGroupUpdate(groupCallUpdate{CallID: "CALL", CallCreator: creator, TransactionID: 20,
		Participants: []groupCallParticipant{
			{JID: types.NewJID("400", types.HiddenUserServer), State: "connected"},
			{JID: types.NewJID("500", types.HiddenUserServer), State: "connected"},
		}})
	if calls := eng.c.JoinableCalls(); len(calls) != 1 || len(calls[0].Participants) != 2 {
		t.Fatalf("joinable after update = %+v, want 2 participants", calls)
	}
	onTerm := func(reason string) {
		eng.onTerminateEvent(&events.CallTerminate{
			BasicCallMeta: types.BasicCallMeta{CallID: "CALL", From: types.NewJID("CALL", "call")},
			Reason:        reason,
		})
	}
	onTerm("group_call_ended")
	if len(eng.c.JoinableCalls()) != 0 {
		t.Fatal("ended call still joinable")
	}
	if last := (*seen)[len(*seen)-1]; last {
		t.Fatal("last event must be inactive")
	}
}

func TestEmptyRosterEndsJoinable(t *testing.T) {
	eng, _ := joinableEngine(t)
	eng.finishCall("CALL", "hangup")
	eng.applyGroupUpdate(groupCallUpdate{CallID: "CALL", TransactionID: 30,
		Participants: []groupCallParticipant{{JID: types.NewJID("400", types.HiddenUserServer), State: "invited"}}})
	if len(eng.c.JoinableCalls()) != 0 {
		t.Fatal("a call with nobody connected must not be joinable")
	}
}

func TestTerminateFromServerIsNotJoinable(t *testing.T) {
	eng, _ := joinableEngine(t)
	eng.finishCall("CALL", "group_call_ended")
	if len(eng.c.JoinableCalls()) != 0 {
		t.Fatal("a call the server ended must not be joinable")
	}
}

// lobbyAnswer makes the server answer the lobby query with who is in the call; nil = call over.
func lobbyAnswer(eng *engine, sent *[]string, users map[string]string) {
	eng.requestCallNode = func(_ context.Context, node waBinary.Node, _ string) (*waBinary.Node, error) {
		*sent = append(*sent, node.GetChildren()[0].Tag)
		ack := &waBinary.Node{Tag: "ack", Attrs: waBinary.Attrs{"class": "call", "type": "lobby"}}
		if users == nil {
			return ack, nil
		}
		var nodes []waBinary.Node
		for user, state := range users {
			jid := types.NewJID(user, types.HiddenUserServer)
			nodes = append(nodes, waBinary.Node{Tag: "user", Attrs: waBinary.Attrs{"jid": jid, "state": state},
				Content: []waBinary.Node{{Tag: "device", Attrs: waBinary.Attrs{"jid": jid}}}})
		}
		ack.Content = []waBinary.Node{{Tag: "group_info", Attrs: waBinary.Attrs{
			"call-creator": types.NewJID("100", types.HiddenUserServer), "call-id": "CALL",
			"transaction-id": "40", "media": "audio", "connected-limit": "32"}, Content: nodes}}
		return ack, nil
	}
}

// WhatsApp Web's sequence: the lobby query, then one <accept> with the capability and no <preaccept>.
func TestRejoinFollowsWhatsAppWeb(t *testing.T) {
	eng, _ := joinableEngine(t)
	eng.finishCall("CALL", "hangup")
	var tags []string
	var accept waBinary.Node
	lobbyAnswer(eng, &tags, map[string]string{"400": "connected", "500": "connected", "300": "invited"})
	eng.sendCallNode = func(_ context.Context, node waBinary.Node) error {
		accept = node
		tags = append(tags, node.GetChildren()[0].Tag)
		return nil
	}
	call, err := eng.c.RejoinCall(context.Background(), "CALL")
	if err != nil {
		t.Fatalf("RejoinCall: %v", err)
	}
	if n := len(connectedRemoteUsers(*eng.lookup("CALL").groupUpdate, eng.ownLID(), types.EmptyJID)); n != 2 {
		t.Fatalf("%d people connected, want the 2 of the lobby", n)
	}
	if err = call.Answer(); err != nil {
		t.Fatalf("Answer: %v", err)
	}
	if call.State() != CallPhaseConnecting || !slices.Equal(tags, []string{"lobby", "accept"}) {
		t.Fatalf("rejoin phase=%d sent=%v, want connecting with lobby+accept", call.State(), tags)
	}
	if to := accept.AttrGetter().JID("to"); to != types.NewJID("CALL", "call") {
		t.Fatalf("accept sent to %s", to)
	}
	kid := accept.GetChildren()[0]
	if _, ok := kid.GetOptionalChildByTag("capability"); !ok {
		t.Fatal("the accept must carry the capability")
	}
	if len(eng.c.JoinableCalls()) != 0 {
		t.Fatal("rejoined call still listed as joinable")
	}
	if _, err = eng.c.RejoinCall(context.Background(), "CALL"); err == nil {
		t.Fatal("rejoining a call not joinable must fail")
	}
}

func TestRejoinStopsWhenTheCallIsOver(t *testing.T) {
	for name, users := range map[string]map[string]string{"unknown to the server": nil, "nobody connected": {"400": "invited"}} {
		eng, seen := joinableEngine(t)
		eng.finishCall("CALL", "hangup")
		var tags []string
		lobbyAnswer(eng, &tags, users)
		if _, err := eng.c.RejoinCall(context.Background(), "CALL"); err == nil {
			t.Fatalf("%s: joined a call that is over", name)
		}
		if len(eng.c.JoinableCalls()) != 0 || (*seen)[len(*seen)-1] || eng.lookup("CALL") != nil {
			t.Fatalf("%s: the call must stop being offered", name)
		}
	}
}

func TestRejoinWithoutLobbyUsesTheLastRoster(t *testing.T) {
	eng, _ := joinableEngine(t)
	eng.finishCall("CALL", "hangup")
	eng.requestCallNode = func(context.Context, waBinary.Node, string) (*waBinary.Node, error) {
		return nil, context.DeadlineExceeded
	}
	if _, err := eng.c.RejoinCall(context.Background(), "CALL"); err != nil {
		t.Fatalf("RejoinCall: %v", err)
	}
}

// Leaving must end only this client's leg: one terminate, to the call's server address and not to
// a participant, with no reason. Both after a 1:1 call became a group and after rejoining.
func TestLeavingAGroupCallTellsOnlyTheServer(t *testing.T) {
	eng, _ := joinableEngine(t)
	var sent []waBinary.Node
	eng.sendCallNode = func(_ context.Context, node waBinary.Node) error {
		if kids := node.GetChildren(); len(kids) == 1 && kids[0].Tag == "terminate" {
			sent = append(sent, node)
		}
		return nil
	}
	check := func(step string) {
		t.Helper()
		if len(sent) != 1 {
			t.Fatalf("%s: %d terminates, want 1", step, len(sent))
		}
		if to := sent[0].AttrGetter().JID("to"); to != types.NewJID("CALL", "call") {
			t.Fatalf("%s: terminate sent to %s, want the call's address", step, to)
		}
		kid := sent[0].GetChildren()[0]
		if _, has := kid.Attrs["reason"]; has || len(kid.GetChildren()) != 0 {
			t.Fatalf("%s: terminate must carry neither reason nor target devices", step)
		}
		sent = nil
	}
	eng.mu.Lock()
	call := eng.calls["CALL"].call
	eng.mu.Unlock()
	if err := call.Hangup(); err != nil {
		t.Fatal(err)
	}
	check("after the upgrade")
	call, err := eng.c.RejoinCall(context.Background(), "CALL")
	if err != nil {
		t.Fatal(err)
	}
	if err = call.Answer(); err != nil {
		t.Fatal(err)
	}
	if err = call.Hangup(); err != nil {
		t.Fatal(err)
	}
	check("after rejoining")
}
