package meowcaller

import (
	"bytes"
	"context"
	"testing"
	"time"

	"go.mau.fi/whatsmeow/types"
	"go.mau.fi/whatsmeow/types/events"

	"github.com/purpshell/meowcaller/signaling"
	"github.com/purpshell/meowcaller/stun"
)

func announceRoster(txID uint32, pids map[string]uint32) *groupCallUpdate {
	u := &groupCallUpdate{CallID: "CID", CallCreator: creatorJID(), Relay: &groupCallRelay{TransactionID: txID, Endpoints: []groupCallRelayEndpoint{
		{RelayName: "bsb1c01", IPv4: "10.0.0.1", Port: 3478}, {RelayName: "bsb1c01"}, // IPv6 entry: no IPv4
		{RelayName: "for2c02", IPv4: "10.0.0.2", Port: 3478, CrossRegion: true},
	}}}
	for _, user := range []string{"1", "2", "3"} {
		if pid, ok := pids[user]; ok {
			jid := types.JID{User: user, Server: types.HiddenUserServer, Device: 5}
			u.Participants = append(u.Participants, groupCallParticipant{JID: jid.ToNonAD(), State: "connected",
				Devices: []groupCallDevice{{JID: jid, PID: pid, HasPID: true}}})
		}
	}
	return u
}

func TestGroupReportsRelaysOncePerAllocationAndPerArrival(t *testing.T) {
	at := func(ip string) *relayEndpoint {
		return &relayEndpoint{addresses: []relayAddress{{ipv4: ip, port: 3478}}}
	}
	link := newRelayLink(nil, at("10.0.0.1"))
	second := &relayPort{endpoint: at("10.0.0.2")}
	link.standbys = []*relayPort{second}
	self := types.JID{User: "1", Server: types.HiddenUserServer, Device: 5}
	var a groupRelayAnnouncer
	now := time.Now()

	if _, ok := a.due(now, link, announceRoster(1, map[string]uint32{"1": 0}), self); ok {
		t.Fatal("reported while alone")
	}
	two := announceRoster(1, map[string]uint32{"1": 0, "2": 1})
	link.cur.rttMs.Store(30)
	if _, ok := a.due(now, link, two, self); ok {
		t.Fatal("did not wait for the second relay")
	}
	second.rttMs.Store(70)
	got, ok := a.due(now, link, two, self)
	if !ok || len(got.entries) != 2 || len(got.newDevices) != 1 || got.entries[1].LatencyMs != 70 || !got.entries[1].CrossRegion ||
		!bytes.Equal(got.entries[0].AddressBytes, []byte{10, 0, 0, 1, 0x0d, 0x96}) {
		t.Fatalf("report = %+v, %v", got, ok)
	}
	if _, ok = a.due(now, link, two, self); ok {
		t.Fatal("reported twice")
	}
	three := announceRoster(1, map[string]uint32{"1": 0, "2": 1, "3": 2})
	if got, ok = a.due(now, link, three, self); !ok || len(got.newDevices) != 1 || got.newDevices[0].User != "3" {
		t.Fatalf("arrival: %+v, %v", got, ok)
	}
	if got, ok = a.due(now, link, announceRoster(9, map[string]uint32{"1": 0, "2": 1, "3": 2}), self); !ok || len(got.newDevices) != 0 {
		t.Fatalf("new allocation: %+v, %v", got, ok)
	}
	if got, ok = a.due(now, link, announceRoster(9, map[string]uint32{"1": 0, "2": 7, "3": 2}), self); !ok || len(got.newDevices) != 1 {
		t.Fatalf("returned with another PID: %+v, %v", got, ok)
	}
	second.rttMs.Store(0)
	var late groupRelayAnnouncer
	late.due(now, link, two, self)
	if got, ok = late.due(now.Add(groupAnnounceWait), link, two, self); !ok || len(got.entries) != 1 {
		t.Fatalf("an unreachable relay must not block the report: %+v, %v", got, ok)
	}
}

func TestGroupRelayReportStanzas(t *testing.T) {
	e, _, sent := heartbeatEngine(true, true)
	device := types.JID{User: "2", Server: types.HiddenUserServer, Device: 5}
	e.announceGroupRelays(context.Background(), "CID", groupAnnouncement{
		creator: creatorJID(), newDevices: []types.JID{device},
		entries: []signaling.RelayLatencyEntry{
			{RelayName: "bsb1c01", LatencyMs: 36, AddressBytes: []byte{10, 0, 0, 1, 0x0d, 0x96}},
			{RelayName: "for2c02", LatencyMs: 70, CrossRegion: true, AddressBytes: []byte{10, 0, 0, 2, 0x0d, 0x96}},
		},
	})
	nodes := sent()
	if len(nodes) != 4 {
		t.Fatalf("%d stanzas, want 4", len(nodes))
	}
	group := types.NewJID("CID", "call")
	want := []struct {
		to  types.JID
		tag string
		typ any
	}{{group, "mute_v2", nil}, {device.ToNonAD(), "transport", "4"}, {group, "relaylatency", nil}, {group, "transport", "3"}}
	for i, w := range want {
		action := nodes[i].GetChildren()[0]
		if nodes[i].Attrs["to"] != w.to || nodes[i].Attrs["id"] == "" || nodes[i].Attrs["id"] == nil || action.Tag != w.tag || action.Attrs["transport-message-type"] != w.typ {
			t.Fatalf("stanza %d = %v", i, nodes[i])
		}
	}
	te := nodes[2].GetChildren()[0].GetChildren()
	if te[0].Attrs["latency"] != "33554468" || te[1].Attrs["xlatency"] == nil || te[1].Attrs["latency"] != nil {
		t.Fatalf("latencies = %v", te)
	}
}

func TestGroupRelayLatencyIsNotEchoed(t *testing.T) {
	e, _, sent := heartbeatEngine(true, true)
	e.calls["CID"].direction = CallDirectionIncoming
	ev := &events.CallRelayLatency{BasicCallMeta: types.BasicCallMeta{CallID: "CID", From: peerJID()}}
	node, err := signaling.BuildGroupRelayLatency("CID", creatorJID(), "ID", []signaling.RelayLatencyEntry{{RelayName: "x", LatencyMs: 5, AddressBytes: make([]byte, 6)}})
	if err != nil {
		t.Fatal(err)
	}
	ev.Data = &node
	e.onRelayLatency(ev)
	if n := len(sent()); n != 0 {
		t.Fatalf("%d stanzas sent in answer to a group report", n)
	}
}

func TestPongMeasuresRelay(t *testing.T) {
	p := &relayPort{}
	now := time.Now()
	p.pingAt.Store(now.Add(-42 * time.Millisecond).UnixNano())
	pong := make([]byte, 20)
	pong[0], pong[1] = byte(stun.MsgWhatsappPong>>8), byte(stun.MsgWhatsappPong&0xff)
	p.observePong([]byte{0x80, 0x78}, now) // RTP is not an answer
	if p.rttMs.Load() != 0 {
		t.Fatal("measured from RTP")
	}
	p.observePong(pong, now)
	if got := p.rttMs.Load(); got != 42 {
		t.Fatalf("rtt = %d ms, want 42", got)
	}
}
