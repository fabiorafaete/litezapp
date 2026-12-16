package meowcaller

// LiteZapp: reconnects the call's media the way WhatsApp does when this side's connection
// drops. The relay answers our 1 Hz consent ping, so a live link always brings packets back.
// Once the link has carried packets and then stays silent (or fails), the call shows
// "reconnecting" and the same relay is dialed again with the same credentials, while every
// RTP/SRTCP stream, key and sequence counter stays in place. Only if that fails for
// relayReconnectWindow does the media loop end (and the call with it, as before).

import (
	"context"
	"sync/atomic"
	"time"
)

const (
	relayLostAfter       = 6 * time.Second  // no packet from the relay for this long: link lost
	relayReconnectWindow = 30 * time.Second // keep trying this long before giving up on the call
	relayReconnectProbe  = 5 * time.Second  // after a redial, wait this long for packets back
)

type relayReconnector struct {
	lastRx        atomic.Int64  // unix nanos of the last packet from the relay; 0 = none yet
	lost          atomic.Bool   // the receive side saw the channel fail
	failed        atomic.Bool   // gave up: the media loop must end
	peerRTP       atomic.Bool   // an RTP packet from a peer arrived (the relay is bridging)
	groupRTPCount atomic.Uint64 // LiteZapp: contador de RTP autenticado após entrar em modo grupo
}

func (r *relayReconnector) observeRx() {
	r.lastRx.Store(time.Now().UnixNano())
	r.lost.Store(false)
}

func (r *relayReconnector) observePeerRTP()  { r.peerRTP.Store(true) }
func (r *relayReconnector) observeGroupRTP() { r.groupRTPCount.Add(1) }

func (r *relayReconnector) silentFor(now time.Time) time.Duration {
	last := r.lastRx.Load()
	if last == 0 {
		return 0
	}
	return now.Sub(time.Unix(0, last))
}

// waitForReconnect is called by the receive loop when the channel fails. It returns true
// (after a short pause) while a reconnect may still restore the link, false when the loop
// must end: the call is over, the link was closed on purpose, or the reconnect gave up.
func (r *relayReconnector) waitForReconnect(ctx context.Context, link *relayLink) bool {
	if ctx.Err() != nil || r.failed.Load() || link.isClosed() || r.lastRx.Load() == 0 {
		return false
	}
	r.lost.Store(true)
	select {
	case <-ctx.Done():
		return false
	case <-time.After(100 * time.Millisecond):
		return true
	}
}

// OnReconnecting (LiteZapp) registers a listener for this side's media reconnect: true when
// the link to the relay was lost and is being restored, false when media flows again.
func (c *Call) OnReconnecting(fn func(reconnecting bool)) {
	c.mu.Lock()
	c.onReconnecting = fn
	c.mu.Unlock()
}

func (c *Call) notifyReconnecting(on bool) {
	if c == nil {
		return
	}
	c.mu.Lock()
	fn := c.onReconnecting
	c.mu.Unlock()
	if fn != nil {
		fn(on)
	}
}

func (e *engine) startRelayReconnector(
	ctx context.Context,
	callID string,
	call *Call,
	link *relayLink,
	resendAllocate func() error,
	forgetGroupAllocation func(),
) *relayReconnector {
	r := &relayReconnector{}
	go func() {
		defer recoverMediaPanic(e.c.log, callID, "relay_reconnector", nil) // LiteZapp (C2)
		t := time.NewTicker(time.Second)
		defer t.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-t.C:
			}
			if r.lastRx.Load() == 0 || link.isClosed() {
				continue
			}
			if !r.lost.Load() && r.silentFor(time.Now()) < relayLostAfter {
				continue
			}
			if !e.reconnectRelay(ctx, callID, call, link, r, resendAllocate, forgetGroupAllocation) {
				return
			}
		}
	}()
	return r
}

// reconnectRelay redials the relay until packets come back or the window closes. It
// returns false when it gave up (the link is then closed, ending the media loop).
func (e *engine) reconnectRelay(
	ctx context.Context,
	callID string,
	call *Call,
	link *relayLink,
	r *relayReconnector,
	resendAllocate func() error,
	forgetGroupAllocation func(),
) bool {
	log := e.c.log
	log.Warn().Str("call_id", callID).Dur("silent", r.silentFor(time.Now())).
		Msg("LiteZapp: relay link lost, reconnecting media")
	call.notifyReconnecting(true)
	deadline := time.Now().Add(relayReconnectWindow)
	for attempt := 1; ctx.Err() == nil && time.Now().Before(deadline); attempt++ {
		target := link.Endpoint()
		if target == nil || len(target.addresses) == 0 {
			break
		}
		dialCtx, cancel := context.WithDeadline(ctx, deadline)
		err := e.migrateGroupRelay(dialCtx, callID, link, target)
		cancel()
		if err != nil {
			log.Warn().Err(err).Str("call_id", callID).Int("attempt", attempt).Msg("LiteZapp: relay redial failed")
		} else {
			swappedAt := time.Now().UnixNano()
			forgetGroupAllocation()
			_ = resendAllocate()
			e.nudgeGroupRelay(callID)
			probeEnd := time.Now().Add(relayReconnectProbe)
			for ctx.Err() == nil && time.Now().Before(probeEnd) {
				if r.lastRx.Load() > swappedAt {
					r.lost.Store(false)
					log.Info().Str("call_id", callID).Int("attempt", attempt).Msg("LiteZapp: media reconnected")
					call.notifyReconnecting(false)
					return true
				}
				time.Sleep(100 * time.Millisecond)
			}
			log.Warn().Str("call_id", callID).Int("attempt", attempt).Msg("LiteZapp: relay redialed but still silent")
		}
		select {
		case <-ctx.Done():
		case <-time.After(time.Second):
		}
	}
	if ctx.Err() != nil {
		return false
	}
	log.Error().Str("call_id", callID).Msg("LiteZapp: media reconnect gave up, ending call")
	r.failed.Store(true)
	_ = link.Close()
	return false
}

// webClientRelayPort is the relay port the WhatsApp web client prefers (whatsapp-rust
// WEB_CLIENT_RELAY_PORT).
const webClientRelayPort = 3480

// selectGroupRelayEndpoint (LiteZapp) picks a group call's relay the way whatsapp-rust does
// (voip_control/group.rs): never an FNA endpoint, only one with an address and a non-empty token,
// the web client port first, otherwise the first usable endpoint in list order. Every
// participant derives the same relay from the same list.
//
// Before, an inbound group allocation (invite answer, rejoin) took the FNA endpoint and an
// outbound one the first endpoint with an auth token. Live log 2026-12-13 17:29:59: the rejoin
// went to the FNA relay gru2c02 and received nothing while the others heard us.
func selectGroupRelayEndpoint(rd *relayData) *relayEndpoint {
	usable := func(e *relayEndpoint) bool {
		if e.isFNA || len(e.addresses) == 0 || e.addresses[0].ipv4 == "" || e.addresses[0].port == 0 {
			return false
		}
		return int(e.tokenID) < len(rd.relayTokens) && len(rd.relayTokens[e.tokenID]) > 0
	}
	for i := range rd.endpoints {
		if e := &rd.endpoints[i]; usable(e) && e.addresses[0].port == webClientRelayPort {
			return e
		}
	}
	for i := range rd.endpoints {
		if e := &rd.endpoints[i]; usable(e) {
			return e
		}
	}
	return nil
}

// sameRelayAddress reports whether two endpoints are the same relay socket.
func sameRelayAddress(a, b *relayEndpoint) bool {
	if a == nil || b == nil || len(a.addresses) == 0 || len(b.addresses) == 0 {
		return false
	}
	return a.addresses[0].ipv4 == b.addresses[0].ipv4 && a.addresses[0].port == b.addresses[0].port
}
