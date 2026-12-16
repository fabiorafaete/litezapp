package meowcaller

// LiteZapp: a call's media on more than one relay at once.
//
// In a group, each person may be on a different relay of the group's list, and stays there. Log of
// 15/12 13:27: A was only ever heard on for2c01 (the relay the 1:1 call had used) and B only on
// bsb1c01. Being on one of them meant losing the other person, in both directions. So this client
// is allocated on every relay the group lists, takes audio from all of them and sends its audio to
// all of them; receivers drop the copies by sequence number.
//
// Connections are kept instead of reopened: a relay that the 1:1 race had used and closed accepted
// the new allocate but forwarded no RTP (15/12 00:34 and 12:32). The relays that lose the race
// stay open as standbys, so a group move reuses them. A 1:1 call still sends on one relay only.

import (
	"context"
	"crypto/rand"
	"errors"
	"net"
	"slices"
	"sync"
	"sync/atomic"
	"time"

	"github.com/purpshell/meowcaller/relay"
	"github.com/purpshell/meowcaller/rtp"
	"github.com/purpshell/meowcaller/stun"
)

const (
	maxStandbyRelays     = 4
	standbyMediaWindow   = 2 * time.Second  // a standby that delivered media this recently also gets ours
	groupRelayDialWindow = 5 * time.Second  // below relayLostAfter: a slow dial must not look like a lost link
	groupRelayRetry      = 10 * time.Second // between two attempts at the group relays still missing
)

var errRelayLinkClosed = errors.New("meowcaller: relay link is closed")

// relayPort is one open relay connection: the link's current one or a standby.
type relayPort struct {
	ch       relayChannel
	endpoint *relayEndpoint
	alloc    *groupRelayAllocateState // what keeps it allocated while it is a standby
	group    bool                     // alloc is a group allocation (under relayLink.mu)
	pumping  sync.Once
	lastRTP  atomic.Int64 // unix nanos of the last authenticated media packet
	pingAt   atomic.Int64 // unix nanos of the consent ping not answered yet, 0 if none
	rttMs    atomic.Int64 // last measured round trip, 0 if never
	sendOwn  atomic.Bool  // our audio always goes here too, whether or not someone was heard
}

type relayInbound struct {
	port *relayPort
	data []byte
	err  error
}

func isMediaPacket(packet []byte) bool { return len(packet) > 0 && packet[0]>>6 == 2 }

// startPump starts p's reader once.
func (l *relayLink) startPump(p *relayPort) { p.pumping.Do(func() { go l.pump(p) }) }

// pump reads one connection for as long as it is open, whatever its role.
func (l *relayLink) pump(p *relayPort) {
	buf := make([]byte, 1500)
	for {
		n, err := p.ch.Recv(buf)
		if err != nil {
			if !l.dropStandby(p) {
				l.deliver(relayInbound{port: p, err: err})
			}
			return
		}
		pkt := buf[:n]
		p.observePong(pkt, time.Now())
		if !l.isCurrent(p) && !l.standbyWantsDelivery(p, pkt) {
			continue
		}
		if !l.deliver(relayInbound{port: p, data: append([]byte(nil), pkt...)}) {
			return
		}
	}
}

// standbyWantsDelivery answers a standby's own STUN traffic and passes on only its media.
func (l *relayLink) standbyWantsDelivery(p *relayPort, pkt []byte) bool {
	inner, _, valid := relay.UnwrapGroupForwardingPacket(pkt)
	if !valid {
		return false
	}
	switch relay.ClassifyRelayPacket(inner) {
	case relay.RelayPacketRtp, relay.RelayPacketRtcp:
		return true
	case relay.RelayPacketStun:
		l.mu.RLock()
		alloc, endpoint := p.alloc, p.endpoint
		l.mu.RUnlock()
		if mt, ok := stun.StunMessageType(inner); ok && endpoint != nil {
			l.reportRefusal(endpoint.relayName, mt)
		}
		if alloc != nil {
			_, _, _ = alloc.SendBindingSuccess(inner, func(b []byte) error {
				_, err := p.ch.Send(b)
				return err
			})
		}
	}
	return false
}

func (l *relayLink) deliver(in relayInbound) bool {
	select {
	case l.inbox <- in:
		return true
	case <-l.done:
		return false
	}
}

func (l *relayLink) isCurrent(p *relayPort) bool {
	l.mu.RLock()
	defer l.mu.RUnlock()
	return l.cur == p
}

// dropStandby forgets a standby whose connection ended; false if p is the current connection.
func (l *relayLink) dropStandby(p *relayPort) bool {
	l.mu.Lock()
	if l.cur == p {
		l.mu.Unlock()
		return false
	}
	l.standbys = slices.DeleteFunc(l.standbys, func(s *relayPort) bool { return s == p })
	l.mu.Unlock()
	_ = p.ch.Close()
	return true
}

func (l *relayLink) standbyList() []*relayPort {
	l.mu.RLock()
	defer l.mu.RUnlock()
	return slices.Clone(l.standbys)
}

func (l *relayLink) standbyAt(ep *relayEndpoint) *relayPort {
	for _, p := range l.standbyList() {
		if sameRelayAddress(p.endpoint, ep) {
			return p
		}
	}
	return nil
}

// addStandbyLocked keeps p warm. Over the limit it returns the one to close: of the others, the
// one where someone was heard longest ago, if ever.
func (l *relayLink) addStandbyLocked(p *relayPort) *relayPort {
	l.standbys = append(l.standbys, p)
	if len(l.standbys) <= maxStandbyRelays {
		return nil
	}
	out := l.standbys[0]
	for _, s := range l.standbys[1 : len(l.standbys)-1] {
		if s.lastRTP.Load() < out.lastRTP.Load() {
			out = s
		}
	}
	l.standbys = slices.DeleteFunc(l.standbys, func(s *relayPort) bool { return s == out })
	return out
}

// keepStandby adopts an open connection as a standby. It does nothing when the link already
// owns ch; false means the link is closed and ch is still the caller's.
func (l *relayLink) keepStandby(ch relayChannel, ep *relayEndpoint, alloc *groupRelayAllocateState, group bool) bool {
	l.mu.Lock()
	if l.closed {
		l.mu.Unlock()
		return false
	}
	if l.cur.ch == ch || slices.ContainsFunc(l.standbys, func(s *relayPort) bool { return s.ch == ch }) {
		l.mu.Unlock()
		return true
	}
	p := &relayPort{ch: ch, endpoint: ep, alloc: alloc, group: group}
	evicted := l.addStandbyLocked(p)
	l.mu.Unlock()
	l.startPump(p)
	if evicted != nil {
		_ = evicted.ch.Close()
	}
	return true
}

// switchTo makes next the current connection and keeps the retired one as a standby, allocated
// by retiredAlloc. next is a standby of this link or a new connection.
func (l *relayLink) switchTo(next *relayPort, retiredAlloc *groupRelayAllocateState, retiredGroup bool) error {
	l.mu.Lock()
	if l.closed {
		l.mu.Unlock()
		return errRelayLinkClosed
	}
	l.standbys = slices.DeleteFunc(l.standbys, func(s *relayPort) bool { return s == next })
	retired := l.cur
	retired.alloc, retired.group = retiredAlloc, retiredGroup
	evicted := l.addStandbyLocked(retired)
	l.cur = next
	l.swaps++
	l.mu.Unlock()
	l.startPump(retired)
	l.startPump(next)
	if evicted != nil {
		_ = evicted.ch.Close()
	}
	return nil
}

// activateStandby moves the link to a standby already connected to ep; false when there is none.
func (l *relayLink) activateStandby(ep *relayEndpoint, retiredAlloc *groupRelayAllocateState, retiredGroup bool) bool {
	p := l.standbyAt(ep)
	if p == nil {
		return false
	}
	// The group allocation names the endpoint as the group's relay list does.
	l.mu.Lock()
	p.endpoint = ep
	l.mu.Unlock()
	return l.switchTo(p, retiredAlloc, retiredGroup) == nil
}

// sendToStandbys repeats our audio and RTCP on every group relay, and any media (video is heavy)
// only where someone was just heard.
func (l *relayLink) sendToStandbys(packet []byte) {
	if !isMediaPacket(packet) {
		return
	}
	l.mu.RLock()
	if len(l.standbys) == 0 {
		l.mu.RUnlock()
		return
	}
	light := len(packet) > 1 && (rtp.IsWhatsappOpusRtpPayload(packet[1]&0x7f) || (packet[1] >= 192 && packet[1] <= 223))
	var targets []relayChannel
	since := time.Now().Add(-standbyMediaWindow).UnixNano()
	for _, p := range l.standbys {
		if p.lastRTP.Load() > since || (light && (p.group || p.sendOwn.Load())) {
			targets = append(targets, p.ch)
		}
	}
	l.mu.RUnlock()
	for _, ch := range targets {
		_, _ = ch.Send(packet)
	}
}

// keepStandbysAlive repeats each standby's allocate and the consent ping (1 Hz). refresh renews
// a group allocation and reports whether it sent one.
func (l *relayLink) keepStandbysAlive(ping []byte, refresh func(p *relayPort) bool) {
	for _, p := range l.standbyList() {
		send := func(b []byte) error {
			_, err := p.ch.Send(b)
			return err
		}
		l.mu.RLock()
		group, alloc := p.group, p.alloc
		l.mu.RUnlock()
		if !(group && refresh != nil && refresh(p)) && alloc != nil && len(alloc.Current()) > 0 {
			_ = alloc.SendCurrent(send)
		}
		p.pingAt.Store(time.Now().UnixNano())
		_ = send(ping)
	}
}

// groupRelayHeard is the group relay where participants are being heard now; nil if none.
func (l *relayLink) groupRelayHeard(now time.Time) *relayEndpoint {
	since := now.Add(-standbyMediaWindow).UnixNano()
	l.mu.RLock()
	defer l.mu.RUnlock()
	if l.cur.lastRTP.Load() > since {
		return l.cur.endpoint
	}
	for _, p := range l.standbys {
		if p.group && p.lastRTP.Load() > since {
			return p.endpoint
		}
	}
	return nil
}

// listedGroupEndpoint returns want as relayUpdate lists it, if it is usable.
func listedGroupEndpoint(relayUpdate *groupCallRelay, want *relayEndpoint) *relayEndpoint {
	if want == nil {
		return nil
	}
	for _, ep := range groupFallbackEndpoints(relayUpdate, nil) {
		if sameRelayAddress(&ep, want) {
			return &ep
		}
	}
	return nil
}

// readyGroupTarget avoids waiting for a connection when one of the group's relays is already open.
// Opening the elected relay took 3 s on 15/12 14:38, with no keepalive meanwhile, although the call
// was connected to another relay of the list. The open one is used at once; joinGroupRelays opens
// the elected one, and the next keepalive moves there. nil means stay on the current relay.
func (l *relayLink) readyGroupTarget(relayUpdate *groupCallRelay, target *relayEndpoint) *relayEndpoint {
	if target == nil || l.standbyAt(target) != nil {
		return target
	}
	if listedGroupEndpoint(relayUpdate, l.Endpoint()) != nil {
		return nil
	}
	for _, ep := range groupFallbackEndpoints(relayUpdate, nil) {
		if l.standbyAt(&ep) != nil {
			return &ep
		}
	}
	return target
}

// snapshot copies the allocation in force, to keep a connection that stops being the current one.
func (s *groupRelayAllocateState) snapshot() (*groupRelayAllocateState, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return &groupRelayAllocateState{
		packet: slices.Clone(s.packet), key: slices.Clone(s.key),
		transactionID: s.transactionID, hasGroup: s.hasGroup,
		hbhFECSSRCs: s.hbhFECSSRCs, pids: slices.Clone(s.pids),
	}, s.hasGroup
}

// moveGroupRelay moves a group call's media to target, reusing the connection this call already
// has to that relay. The previous relay stays open as a standby.
func (e *engine) moveGroupRelay(ctx context.Context, callID string, link *relayLink, target *relayEndpoint, state *groupRelayAllocateState) error {
	link.moveMu.Lock()
	defer link.moveMu.Unlock()
	if link.isClosed() {
		return errRelayLinkClosed
	}
	retired, retiredGroup := state.snapshot()
	reused := link.activateStandby(target, retired, retiredGroup)
	if !reused {
		ch, err := e.dialGroupRelay(ctx, target)
		if err != nil {
			return err
		}
		if err = link.switchTo(&relayPort{ch: ch, endpoint: target}, retired, retiredGroup); err != nil {
			ch.Close()
			return err
		}
	}
	e.c.log.Info().Str("call_id", callID).Str("relay_name", target.relayName).
		Bool("reused_connection", reused).Msg("LiteZapp: group media moved to the group's relay")
	e.mu.Lock()
	var vs *videoSender
	if m := e.calls[callID]; m != nil {
		vs = m.videoTx
	}
	e.mu.Unlock()
	vs.relayReconnected()
	return nil
}

func (e *engine) dialGroupRelay(ctx context.Context, target *relayEndpoint) (*relay.RelayMediaChannel, error) {
	dialCtx, cancel := context.WithTimeout(ctx, groupRelayDialWindow)
	defer cancel()
	ch, err := e.dialRelay(dialCtx, &net.UDPAddr{IP: net.ParseIP(target.addresses[0].ipv4), Port: int(target.addresses[0].port)})
	if err != nil {
		return nil, err
	}
	var tx [12]byte
	_, _ = rand.Read(tx[:])
	ping := stun.BuildWhatsappPing(tx, e.c.log)
	if _, err = ch.Send(ping[:]); err != nil {
		ch.Close()
		return nil, err
	}
	return ch, nil
}

// groupRelayJoiner opens the group's relays this client is not on yet.
type groupRelayJoiner struct {
	busy   atomic.Bool
	lastTx uint32
	next   time.Time
}

// due reports, at 1 Hz, whether to start a round: at once for a new relay list, then every
// groupRelayRetry while some relay is missing.
func (j *groupRelayJoiner) due(now time.Time, link *relayLink, relayUpdate *groupCallRelay) bool {
	if relayUpdate.TransactionID == j.lastTx && now.Before(j.next) {
		return false
	}
	missing := slices.ContainsFunc(groupFallbackEndpoints(relayUpdate, link.Endpoint()), func(ep relayEndpoint) bool {
		p := link.standbyAt(&ep)
		return p == nil || !link.isGroupPort(p)
	})
	if !missing || !j.busy.CompareAndSwap(false, true) {
		return false
	}
	j.lastTx, j.next = relayUpdate.TransactionID, now.Add(groupRelayRetry)
	return true
}

func (l *relayLink) isGroupPort(p *relayPort) bool {
	l.mu.RLock()
	defer l.mu.RUnlock()
	return p.group
}

// joinGroupRelays puts this client on every other relay of the group's list. Connections already
// open get the group allocation on the next keepalive; the others are dialed in parallel.
func (e *engine) joinGroupRelays(ctx context.Context, callID string, link *relayLink, update groupCallUpdate, fec [2]uint32) {
	var wg sync.WaitGroup
	for _, ep := range groupFallbackEndpoints(update.Relay, link.Endpoint()) {
		if warm := link.standbyAt(&ep); warm != nil {
			link.mu.Lock()
			warm.endpoint, warm.group = &ep, true
			link.mu.Unlock()
			continue
		}
		wg.Add(1)
		go func() {
			defer wg.Done()
			defer recoverMediaPanic(e.c.log, callID, "group_relay_join", nil)
			state := newGroupRelayAllocateStateWithHBHFEC(nil, update.Relay.Key, fec)
			e.openStandby(ctx, callID, link, &ep, state)
		}()
	}
	wg.Wait()
	e.nudgeGroupRelay(callID)
}

// openStandby connects to ep, a relay of the group, and keeps it as a standby that also gets our audio.
func (e *engine) openStandby(ctx context.Context, callID string, link *relayLink, ep *relayEndpoint, alloc *groupRelayAllocateState) {
	ch, err := e.dialGroupRelay(ctx, ep)
	if err != nil {
		e.c.log.Warn().Err(err).Str("call_id", callID).Str("relay_name", ep.relayName).Msg("LiteZapp: could not join another relay of the group")
		return
	}
	if !link.keepStandby(ch, ep, alloc, true) {
		ch.Close()
		return
	}
	if p := link.standbyAt(ep); p != nil {
		p.sendOwn.Store(true)
	}
	e.c.log.Info().Str("call_id", callID).Str("relay_name", ep.relayName).Msg("LiteZapp: also on this relay")
}

// fromCurrent (LiteZapp) reports whether the last received packet came on the current channel.
func (l *relayLink) fromCurrent() bool { return l.lastRead == nil || l.isCurrent(l.lastRead) }

// markHeard (LiteZapp) records that the last packet's connection carries authenticated voice.
func (l *relayLink) markHeard() {
	if p := l.lastRead; p != nil {
		p.lastRTP.Store(time.Now().UnixNano())
	}
}

// reportRefusal (LiteZapp) logs, once per relay, that it refused our allocation: whoever is heard
// only there is silent for us.
func (l *relayLink) reportRefusal(relayName string, messageType uint16) {
	if messageType != stun.MsgAllocateError {
		return
	}
	if _, logged := l.refused.LoadOrStore(relayName, struct{}{}); !logged {
		l.log.Error().Str("relay_name", relayName).Msg("LiteZapp: relay refused the allocation")
	}
}

// isClosed (LiteZapp) reports whether the link was ended by Close.
func (l *relayLink) isClosed() bool {
	l.mu.RLock()
	defer l.mu.RUnlock()
	return l.closed
}

// lastRelayName (LiteZapp) names the relay of the last packet read.
func (l *relayLink) lastRelayName() string {
	p := l.lastRead
	if p == nil {
		return ""
	}
	l.mu.RLock()
	defer l.mu.RUnlock()
	if p.endpoint == nil {
		return ""
	}
	return p.endpoint.relayName
}
