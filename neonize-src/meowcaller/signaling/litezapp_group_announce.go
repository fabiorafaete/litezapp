package signaling

import (
	"errors"

	waBinary "go.mau.fi/whatsmeow/binary"
	"go.mau.fi/whatsmeow/types"
)

// LiteZapp: what WhatsApp Web sends once a group call has its relays: how far each relay is from
// this device, and the transport notices to the call and to each person.
// Source of truth: the WhatsApp Web capture of 2026-11-18 in WinZapp's meowcaller patch 0030
// (gabrielhhaber/WinZapp_Python, datasheets/voip-call-link-join.md).

// MaxRelayLatencyEntries is how many relays one report holds (whatsapp-rust, relay_latency.rs).
const MaxRelayLatencyEntries = 8

// RelayLatencyEntry is this device's round trip to one relay.
type RelayLatencyEntry struct {
	RelayName    string
	LatencyMs    uint32
	CrossRegion  bool   // reported as xlatency
	AddressBytes []byte // IPv4 and port, 6 bytes
}

// BuildGroupRelayLatency reports this device's latency to the group's relays, to the call.
func BuildGroupRelayLatency(callID string, creator types.JID, requestID string, entries []RelayLatencyEntry) (waBinary.Node, error) {
	if callID == "" || creator.IsEmpty() || requestID == "" || len(entries) == 0 {
		return waBinary.Node{}, errors.New("signaling: build group relay latency: incomplete report")
	}
	children := make([]waBinary.Node, 0, len(entries))
	for _, entry := range entries[:min(len(entries), MaxRelayLatencyEntries)] {
		name := "latency"
		if entry.CrossRegion {
			name = "xlatency"
		}
		children = append(children, waBinary.Node{
			Tag:     "te",
			Attrs:   waBinary.Attrs{name: EncodeLatency(entry.LatencyMs), "relay_name": entry.RelayName},
			Content: entry.AddressBytes,
		})
	}
	return callWrap(types.NewJID(callID, "call"), &requestID, offerAction("relaylatency", callID, creator, children)), nil
}

// BuildGroupTransport is the notice to the whole call (type 3).
func BuildGroupTransport(callID string, creator types.JID, requestID string) waBinary.Node {
	return groupTransport(callID, types.NewJID(callID, "call"), creator, requestID, "3", waBinary.Attrs{"medium": "2"})
}

// BuildParticipantTransport is the notice to one person who just connected (type 4).
func BuildParticipantTransport(callID string, to, creator types.JID, requestID string) waBinary.Node {
	return groupTransport(callID, to, creator, requestID, "4", waBinary.Attrs{"medium": "2", "protocol": "0"})
}

func groupTransport(callID string, to, creator types.JID, requestID, messageType string, net waBinary.Attrs) waBinary.Node {
	return callWrap(to, &requestID, waBinary.Node{
		Tag:     "transport",
		Attrs:   waBinary.Attrs{"call-id": callID, "call-creator": creator, "transport-message-type": messageType},
		Content: []waBinary.Node{{Tag: "net", Attrs: net}},
	})
}
