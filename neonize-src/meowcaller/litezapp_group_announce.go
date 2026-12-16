package meowcaller

// LiteZapp: telling the server which relays of a group call this device is on.
//
// In a group each person may be on a different relay, and WhatsApp's relays pass the audio among
// themselves (Meta, "Improving International Calls": all packets go through a central relay). That
// takes each device reporting its relays, which this client never did in a group: on 15/12 13:54
// A (for2c02) and B (bsb1c01) did not hear each other, and neither was heard on the other's relay.
// whatsapp-rust issue 1098 measured the same in 1:1 calls: without <relaylatency> and <transport>,
// both with an id, the relay forwarded no media to the caller. 1:1 calls are not changed here.

import (
	"context"
	"fmt"
	"net"
	"slices"
	"time"

	waBinary "go.mau.fi/whatsmeow/binary"
	"go.mau.fi/whatsmeow/types"

	"github.com/purpshell/meowcaller/signaling"
	"github.com/purpshell/meowcaller/stun"
)

// groupAnnounceWait is how long to wait for every relay to be measured before reporting those
// that were.
const groupAnnounceWait = 4 * time.Second

// markPing notes that the consent ping is about to go to the current relay.
func (l *relayLink) markPing() {
	l.mu.RLock()
	defer l.mu.RUnlock()
	l.cur.pingAt.Store(time.Now().UnixNano())
}

// observePong measures the round trip from the relay's answer to the consent ping.
func (p *relayPort) observePong(packet []byte, now time.Time) {
	if len(packet) == 0 || packet[0]>>6 != 0 {
		return
	}
	if mt, ok := stun.StunMessageType(packet); !ok || mt != stun.MsgWhatsappPong {
		return
	}
	if sent := p.pingAt.Swap(0); sent != 0 {
		p.rttMs.Store(max(now.Sub(time.Unix(0, sent)).Milliseconds(), 1))
	}
}

// rttTo is the measured round trip to ep, 0 if there is none yet.
func (l *relayLink) rttTo(ep *relayEndpoint) int64 {
	l.mu.RLock()
	defer l.mu.RUnlock()
	for _, p := range append([]*relayPort{l.cur}, l.standbys...) {
		if sameRelayAddress(p.endpoint, ep) {
			return p.rttMs.Load()
		}
	}
	return 0
}

type groupAnnouncement struct {
	creator    types.JID
	entries    []signaling.RelayLatencyEntry
	newDevices []types.JID
}

// groupRelayAnnouncer decides when to report: once per relay allocation, and again when someone
// connects. Used by the keepalive loop only.
type groupRelayAnnouncer struct {
	reported uint32              // relay transaction last reported
	told     map[string]struct{} // device and PID already notified
	waiting  time.Time           // zero when there is nothing to report
}

func (a *groupRelayAnnouncer) due(now time.Time, link *relayLink, update *groupCallUpdate, self types.JID) (groupAnnouncement, bool) {
	out := groupAnnouncement{creator: update.CallCreator}
	present := make(map[string]struct{})
	for _, participant := range update.Participants {
		if participant.State != "connected" {
			continue
		}
		for _, device := range participant.Devices {
			if !device.HasPID || device.JID.IsEmpty() || device.JID == self {
				continue
			}
			key := fmt.Sprintf("%s/%d", device.JID, device.PID)
			present[key] = struct{}{}
			if _, known := a.told[key]; !known {
				out.newDevices = append(out.newDevices, device.JID)
			}
		}
	}
	if len(present) == 0 {
		return out, false
	}
	if a.reported == update.Relay.TransactionID && a.told != nil && len(out.newDevices) == 0 {
		a.told = present // someone who leaves and comes back is told again
		a.waiting = time.Time{}
		return out, false
	}
	if a.waiting.IsZero() {
		a.waiting = now
	}
	missing := false
	for _, ep := range update.Relay.Endpoints {
		ip := net.ParseIP(ep.IPv4).To4()
		if ep.IsFNA || ip == nil || ep.Port == 0 {
			continue
		}
		rtt := link.rttTo(&relayEndpoint{addresses: []relayAddress{{ipv4: ep.IPv4, port: ep.Port}}})
		if rtt <= 0 {
			missing = true
			continue
		}
		out.entries = append(out.entries, signaling.RelayLatencyEntry{
			RelayName: ep.RelayName, LatencyMs: uint32(rtt), CrossRegion: ep.CrossRegion,
			AddressBytes: append(slices.Clone([]byte(ip)), byte(ep.Port>>8), byte(ep.Port)),
		})
	}
	if len(out.entries) == 0 || (missing && now.Sub(a.waiting) < groupAnnounceWait) {
		return out, false
	}
	a.reported, a.told, a.waiting = update.Relay.TransactionID, present, time.Time{}
	return out, true
}

// repeatMuteState tells the group whether our microphone is on: whoever just connected, or the
// group we just joined again, has not been told.
func (c *Call) repeatMuteState() error {
	c.muteSendMu.Lock()
	defer c.muteSendMu.Unlock()
	return c.eng.sendMuteState(c.id, c.IsMuted())
}

// announceGroupRelays sends the report in WhatsApp Web's order: our mute state, a transport notice to each person
// who connected, our relay latencies to the call, and the transport notice to the call.
func (e *engine) announceGroupRelays(ctx context.Context, callID string, a groupAnnouncement) {
	if a.creator.IsEmpty() {
		if m := e.lookup(callID); m != nil {
			e.mu.Lock()
			a.creator = m.creator
			e.mu.Unlock()
		}
	}
	latency, err := signaling.BuildGroupRelayLatency(callID, a.creator, e.nextCallNodeID(), a.entries)
	if err != nil {
		e.c.log.Warn().Err(err).Str("call_id", callID).Msg("LiteZapp: group relay report not sent")
		return
	}
	if m := e.lookup(callID); m != nil && m.call != nil {
		if err := m.call.repeatMuteState(); err != nil {
			e.c.log.Warn().Err(err).Str("call_id", callID).Msg("LiteZapp: group mute state not sent")
		}
	}
	var nodes []waBinary.Node
	var users []types.JID
	for _, device := range a.newDevices {
		if user := device.ToNonAD(); !slices.Contains(users, user) {
			users = append(users, user)
			nodes = append(nodes, signaling.BuildParticipantTransport(callID, user, a.creator, e.nextCallNodeID()))
		}
	}
	nodes = append(nodes, latency, signaling.BuildGroupTransport(callID, a.creator, e.nextCallNodeID()))
	for _, node := range nodes {
		if err := e.transmitCallNode(ctx, node); err != nil {
			e.c.log.Warn().Err(err).Str("call_id", callID).Msg("LiteZapp: group relay report failed")
			return
		}
	}
}

// isGroupCall tells whether a call is a group call. There another device's relay report is not echoed
// back as in a 1:1 call: that would claim its latencies as ours.
func (e *engine) isGroupCall(callID string) bool {
	e.mu.Lock()
	defer e.mu.Unlock()
	m := e.calls[callID]
	return m != nil && m.group
}
