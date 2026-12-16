package meowcaller

import (
	"bytes"
	"fmt"
	"sync"

	"github.com/purpshell/meowcaller/rtp"
	"github.com/purpshell/meowcaller/stun"
	"github.com/rs/zerolog"
)

type groupRelayAllocateState struct {
	mu            sync.RWMutex
	packet        []byte
	key           []byte
	transactionID uint32
	hasGroup      bool
	hbhFECSSRCs   [2]uint32
	pids          []uint32 // LiteZapp: subscriptions of the last allocate sent
}

func newGroupRelayAllocateStateWithHBHFEC(
	initial, initialKey []byte,
	hbhFECSSRCs [2]uint32,
) *groupRelayAllocateState {
	// Source of truth: https://github.com/purpshell/meowcaller/blob/89ebce510859a415ef19e9b5d74b0006b60ba634/datasheets/group-video-reactions.md#L47-L53
	return &groupRelayAllocateState{
		packet:      bytes.Clone(initial),
		key:         bytes.Clone(initialKey),
		hbhFECSSRCs: hbhFECSSRCs,
	}
}

func (s *groupRelayAllocateState) Current() []byte {
	// Source of truth: https://github.com/purpshell/meowcaller/blob/a9e4195fb846a730f30ce98c26a7d1c03993fdb2/datasheets/group-media-relay-refresh.md#L60
	s.mu.RLock()
	defer s.mu.RUnlock()
	return bytes.Clone(s.packet)
}

func (s *groupRelayAllocateState) SendCurrent(send func([]byte) error) error {
	// Source of truth: https://github.com/purpshell/meowcaller/blob/bcfb7f0c076b131422c22f024dfff080448e70f4/datasheets/group-media-relay-refresh.md#L59-L67
	if send == nil {
		return fmt.Errorf("meowcaller: relay keepalive send is nil")
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	return send(s.packet)
}

func (s *groupRelayAllocateState) ApplyWithSubscriptions(
	endpoint *relayEndpoint,
	relayUpdate *groupCallRelay,
	streamSSRCs [9]uint32,
	appDataSSRC uint32,
	participantPIDs []uint32,
	transactionID [12]byte,
	send func([]byte) error,
) (bool, error) {
	// Source of truth: https://github.com/purpshell/meowcaller/blob/99134bb900df3ee83a69d9a38112e623817597ae/datasheets/group-video-reactions.md#L36-L50
	if relayUpdate == nil {
		return false, nil
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	// LiteZapp: also re-allocate when the connected remote PIDs change under the same relay
	// transaction (someone left, joined or came back); the subscriptions name them by PID.
	if s.hasGroup && relayUpdate.TransactionID <= s.transactionID && samePIDSet(s.pids, participantPIDs) {
		return false, nil
	}
	if endpoint == nil || endpoint.relayName == "" || len(endpoint.addresses) == 0 ||
		endpoint.addresses[0].ipv4 == "" || endpoint.addresses[0].port == 0 {
		return false, fmt.Errorf("meowcaller: active relay endpoint is incomplete")
	}
	if len(relayUpdate.Key) == 0 {
		return false, fmt.Errorf("meowcaller: group relay has no key")
	}
	if send == nil {
		return false, fmt.Errorf("meowcaller: group relay send is nil")
	}

	var matched *groupCallRelayEndpoint
	for i := range relayUpdate.Endpoints {
		candidate := &relayUpdate.Endpoints[i]
		if candidate.RelayName == endpoint.relayName && candidate.IsFNA == endpoint.isFNA {
			matched = candidate
			break
		}
	}
	if matched == nil {
		return false, fmt.Errorf("meowcaller: active relay %s missing from group allocation", endpoint.relayName)
	}
	if int(matched.TokenID) >= len(relayUpdate.Tokens) || len(relayUpdate.Tokens[matched.TokenID]) == 0 {
		return false, fmt.Errorf("meowcaller: group relay token %d is missing", matched.TokenID)
	}
	endpointXOR, ok := stun.EncodeXorRelayEndpoint(endpoint.addresses[0].ipv4, endpoint.addresses[0].port)
	if !ok {
		return false, fmt.Errorf("meowcaller: active relay IPv4 is malformed")
	}
	packet := stun.BuildWasmStunAllocateRequestWithGroupSubscriptionsAndHBHFEC(
		transactionID,
		relayUpdate.Tokens[matched.TokenID],
		endpointXOR,
		streamSSRCs,
		appDataSSRC,
		s.hbhFECSSRCs,
		participantPIDs,
		relayUpdate.Key,
	)
	if err := send(packet); err != nil {
		return false, err
	}
	s.packet = append(s.packet[:0], packet...)
	s.key = append(s.key[:0], relayUpdate.Key...)
	if relayUpdate.TransactionID > s.transactionID || !s.hasGroup {
		s.transactionID = relayUpdate.TransactionID
	}
	s.pids = append(s.pids[:0], participantPIDs...)
	s.hasGroup = true
	return true, nil
}

func buildRelayBindingSuccess(request, integrityKey []byte) ([]byte, bool) {
	// Source of truth: https://github.com/purpshell/meowcaller/blob/a9e4195fb846a730f30ce98c26a7d1c03993fdb2/datasheets/group-media-relay-refresh.md#L72-L92
	messageType, ok := stun.StunMessageType(request)
	if !ok || messageType != stun.MsgBindingRequest || len(integrityKey) == 0 {
		return nil, false
	}
	transactionID, ok := stun.StunTransactionID(request)
	if !ok || len(transactionID) != 12 {
		return nil, false
	}
	var transaction [12]byte
	copy(transaction[:], transactionID)
	return stun.EncodeStunRequest(stun.MsgBindingSuccess, transaction, nil, integrityKey, true), true
}

func (s *groupRelayAllocateState) SendBindingSuccess(
	request []byte,
	send func([]byte) error,
) ([]byte, bool, error) {
	// Source of truth: https://github.com/purpshell/meowcaller/blob/bcfb7f0c076b131422c22f024dfff080448e70f4/datasheets/group-media-relay-refresh.md#L77-L111
	if send == nil {
		return nil, false, fmt.Errorf("meowcaller: relay binding-success send is nil")
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	response, ok := buildRelayBindingSuccess(request, s.key)
	if !ok {
		return nil, false, nil
	}
	if err := send(response); err != nil {
		return response, true, err
	}
	return response, true, nil
}

func groupRelayData(update groupCallUpdate, inbound bool) (*relayData, error) {
	// Source of truth: https://github.com/purpshell/meowcaller/blob/a9e4195fb846a730f30ce98c26a7d1c03993fdb2/datasheets/group-media-relay-refresh.md#L64-L92
	if update.Relay == nil {
		return nil, fmt.Errorf("meowcaller: group call has no authoritative relay")
	}
	groupRelay := update.Relay
	rd := &relayData{
		group:         true, // LiteZapp
		relayKeyASCII: bytes.Clone(groupRelay.Key),
		relayTokens:   cloneByteSlices(groupRelay.Tokens),
	}
	for _, endpoint := range groupRelay.Endpoints {
		if endpoint.IPv4 == "" || endpoint.Port == 0 {
			continue
		}
		rd.endpoints = append(rd.endpoints, relayEndpoint{
			relayID: endpoint.RelayID, relayName: endpoint.RelayName,
			tokenID: endpoint.TokenID, authTokenID: endpoint.AuthTokenID,
			isFNA:     endpoint.IsFNA,
			addresses: []relayAddress{{ipv4: endpoint.IPv4, port: endpoint.Port}},
		})
	}
	if getMediaRelayEndpoint(rd, inbound) == nil {
		return nil, fmt.Errorf("meowcaller: group relay has no usable endpoint")
	}
	return rd, nil
}

func connectedRemoteParticipantPIDs(update groupCallUpdate, selfID string) []uint32 {
	// Source of truth: https://github.com/purpshell/meowcaller/blob/99134bb900df3ee83a69d9a38112e623817597ae/datasheets/group-video-reactions.md#L40-L50
	var pids []uint32
	for _, participant := range update.Participants {
		if participant.State != "connected" {
			continue
		}
		for _, device := range participant.Devices {
			if !device.HasPID || rtp.FormatE2ESrtpParticipantID(device.JID.String()) == selfID {
				continue
			}
			pids = append(pids, device.PID)
		}
	}
	return pids
}

// relayChannel is one open relay media channel.
type relayChannel interface {
	Send(packet []byte) (int, error)
	Recv(buf []byte) (int, error)
	BufferedAmount() uint64
	Close() error
}

// relayLink is the media loop's relay channel. A group relay migration swaps
// the channel underneath it while the senders and the receive loop keep going.
// LiteZapp: each connection has its own reader (pump), so the link can also keep standby
// connections (litezapp_group_links.go) and take media from them.
type relayLink struct {
	moveMu   sync.Mutex // LiteZapp (Q3): serializes concurrent relay migrations (keepalive, reconnector)
	mu       sync.RWMutex
	cur      *relayPort
	standbys []*relayPort
	swaps    uint64
	closed   bool
	inbox    chan relayInbound
	done     chan struct{}
	lastRead *relayPort // where the last received packet came from (receive loop only)
	refused  sync.Map   // relays whose refused allocation was already logged
	log      zerolog.Logger
}

func newRelayLink(ch relayChannel, endpoint *relayEndpoint) *relayLink {
	return &relayLink{
		cur:   &relayPort{ch: ch, endpoint: endpoint},
		inbox: make(chan relayInbound, 64), done: make(chan struct{}),
	}
}

func (l *relayLink) current() (relayChannel, uint64) {
	l.mu.RLock()
	defer l.mu.RUnlock()
	return l.cur.ch, l.swaps
}

// replaced reports whether the channel taken at swaps has since been swapped
// out while the link is still open.
func (l *relayLink) replaced(swaps uint64) bool {
	l.mu.RLock()
	defer l.mu.RUnlock()
	return !l.closed && l.swaps != swaps
}

// Send writes one packet to the current channel. A write that fails because
// the channel was swapped out under it goes to the replacement.
func (l *relayLink) Send(packet []byte) (int, error) {
	l.sendToStandbys(packet) // LiteZapp
	ch, swaps := l.current()
	n, err := ch.Send(packet)
	if err != nil && l.replaced(swaps) {
		ch, _ = l.current()
		return ch.Send(packet)
	}
	return n, err
}

// Recv returns the next packet of the current channel, or media from a standby. The failure of
// a channel that is no longer the current one is not an error.
func (l *relayLink) Recv(buf []byte) (int, error) {
	l.mu.RLock()
	first := l.cur
	l.mu.RUnlock()
	l.startPump(first)
	for {
		select {
		case <-l.done:
			return 0, errRelayLinkClosed
		default:
		}
		select {
		case <-l.done:
			return 0, errRelayLinkClosed
		case in := <-l.inbox:
			if in.err != nil {
				if !l.isCurrent(in.port) {
					continue
				}
				return 0, in.err
			}
			l.lastRead = in.port
			return copy(buf, in.data), nil
		}
	}
}

func (l *relayLink) BufferedAmount() uint64 {
	ch, _ := l.current()
	return ch.BufferedAmount()
}

// Endpoint is the relay endpoint the current channel is connected to.
func (l *relayLink) Endpoint() *relayEndpoint {
	l.mu.RLock()
	defer l.mu.RUnlock()
	return l.cur.endpoint
}

// Close closes every channel and ends the link: a reader sees the error
// instead of waiting for a replacement.
func (l *relayLink) Close() error {
	l.mu.Lock()
	if l.closed {
		l.mu.Unlock()
		return nil
	}
	l.closed = true
	ch, standbys := l.cur.ch, l.standbys
	l.standbys = nil
	l.mu.Unlock()
	close(l.done)
	for _, p := range standbys {
		_ = p.ch.Close()
	}
	return ch.Close()
}

// swap installs a replacement channel connected to endpoint and closes the one
// it retires. It fails, leaving the replacement to the caller, once the link
// has been closed.
func (l *relayLink) swap(ch relayChannel, endpoint *relayEndpoint) error {
	// Source of truth: https://github.com/oxidezap/whatsapp-rust/blob/5d8f97fe2d73f96d2e042769b432be56b6dc747b/src/voip/transport/native.rs#L850-L864
	next := &relayPort{ch: ch, endpoint: endpoint}
	l.mu.Lock()
	if l.closed {
		l.mu.Unlock()
		return fmt.Errorf("meowcaller: relay link closed during migration")
	}
	retired := l.cur
	l.cur = next
	l.swaps++
	l.mu.Unlock()
	l.startPump(next)
	_ = retired.ch.Close()
	return nil
}

// groupRelayMigrationTarget returns the endpoint a group call's media has to
// move to when a new allocation no longer lists the relay it is connected to,
// or nil when the current relay is still part of it.
func groupRelayMigrationTarget(current *relayEndpoint, relayUpdate *groupCallRelay, inbound bool) (*relayEndpoint, error) {
	// Source of truth: https://github.com/oxidezap/whatsapp-rust/blob/5d8f97fe2d73f96d2e042769b432be56b6dc747b/wacore/src/voip/engine.rs#L1883-L1948
	if relayUpdate == nil {
		return nil, nil
	}
	rd, err := groupRelayData(groupCallUpdate{Relay: relayUpdate}, inbound)
	if err != nil {
		return nil, err
	}
	target := *getMediaRelayEndpoint(rd, inbound)
	// LiteZapp: as whatsapp-rust (commit_group_allocate), move only when the selected endpoint's
	// coordinates change. Staying on the current relay just because the list still names it left
	// an upgraded 1:1 call on the direct relay while the others used the group's relay.
	if sameRelayAddress(current, &target) {
		return nil, nil
	}
	return &target, nil
}

// forgetGroupAllocation makes the next ApplyWithSubscriptions send an allocate
// whatever its relay transaction, as a fresh relay connection needs one.
func (s *groupRelayAllocateState) forgetGroupAllocation() {
	s.mu.Lock()
	s.hasGroup = false
	s.mu.Unlock()
}
