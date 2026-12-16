package meowcaller

// LiteZapp: relay choice for a received 1:1 call. getMediaRelayEndpoint starts on the offer's
// Meta relay; if the caller's media does not arrive soon after answering, the offer's other
// relays are tried (FNA last). Also logs the offered relays for diagnosis.

import (
	"context"
	"crypto/rand"
	"fmt"
	"time"

	"github.com/purpshell/meowcaller/stun"
)

// ---- LiteZapp: inbound relay fallback ----
//
// A received 1:1 call allocates on the offer's FNA relay (getMediaRelayEndpoint). When the
// caller's uplink is not there, that relay answers our pings but never forwards the caller's
// RTP: we are heard, the caller is not. After answering, if no RTP arrives within
// inboundMediaWait, try the offer's other endpoints, one at a time, with a fresh allocate
// for each, keeping every stream and key. The first relay that bridges is kept.

const inboundMediaWait = 2500 * time.Millisecond

// replaceDirect swaps the 1:1 allocate the keepalive repeats, after a move to another relay.
func (s *groupRelayAllocateState) replaceDirect(packet []byte) {
	s.mu.Lock()
	s.packet = append([]byte(nil), packet...)
	s.hasGroup = false
	s.mu.Unlock()
}

// fallbackEndpoints lists the offer's other usable endpoints, preferring the ones an
// outgoing call uses (non-FNA with an auth token), then other non-FNA, then FNA.
func fallbackEndpoints(rd *relayData, current *relayEndpoint) []*relayEndpoint {
	if rd == nil {
		return nil
	}
	same := func(a, b *relayEndpoint) bool {
		return a != nil && b != nil && len(a.addresses) > 0 && len(b.addresses) > 0 &&
			a.addresses[0] == b.addresses[0]
	}
	var out []*relayEndpoint
	add := func(keep func(*relayEndpoint) bool) {
		for i := range rd.endpoints {
			ep := &rd.endpoints[i]
			if len(ep.addresses) == 0 || same(ep, current) || !keep(ep) {
				continue
			}
			dup := false
			for _, o := range out {
				if same(o, ep) {
					dup = true
					break
				}
			}
			if !dup {
				out = append(out, ep)
			}
		}
	}
	add(func(e *relayEndpoint) bool { return !e.isFNA && e.authTokenID != 0 })
	add(func(e *relayEndpoint) bool { return !e.isFNA })
	add(func(e *relayEndpoint) bool { return e.isFNA })
	return out
}

func buildDirectAllocate(rd *relayData, ep *relayEndpoint, streamSsrcs [9]uint32, e *engine) ([]byte, error) {
	if int(ep.tokenID) >= len(rd.relayTokens) || rd.relayTokens[ep.tokenID] == nil {
		return nil, fmt.Errorf("no relay token #%d", ep.tokenID)
	}
	if len(rd.relayKeyASCII) == 0 {
		return nil, fmt.Errorf("relay has no <key>")
	}
	endpointXor, ok := stun.EncodeXorRelayEndpoint(ep.addresses[0].ipv4, ep.addresses[0].port, e.c.log)
	if !ok {
		return nil, fmt.Errorf("bad endpoint XOR")
	}
	var tx [12]byte
	_, _ = rand.Read(tx[:])
	return stun.BuildWasmStunAllocateRequestWithStreamSsrcs(tx, rd.relayTokens[ep.tokenID], endpointXor,
		streamSsrcs, rd.relayKeyASCII, e.c.log), nil
}

// startInboundRelayFallback runs only for a received 1:1 call (its media starts on answer).
func (e *engine) startInboundRelayFallback(
	ctx context.Context,
	callID string,
	link *relayLink,
	rd *relayData,
	streamSsrcs [9]uint32,
	allocateState *groupRelayAllocateState,
	r *relayReconnector,
	isGroup func() bool,
) {
	go func() {
		log := e.c.log
		original := link.Endpoint()
		candidates := fallbackEndpoints(rd, original)
		wait := func() bool { // true = peer media arrived (or the call ended)
			end := time.Now().Add(inboundMediaWait)
			for time.Now().Before(end) {
				if ctx.Err() != nil || r.peerRTP.Load() {
					return true
				}
				time.Sleep(100 * time.Millisecond)
			}
			return r.peerRTP.Load()
		}
		if wait() || len(candidates) == 0 || isGroup() {
			return
		}
		for _, target := range append(candidates, original) {
			if ctx.Err() != nil || r.peerRTP.Load() || isGroup() || link.isClosed() {
				return
			}
			allocate, err := buildDirectAllocate(rd, target, streamSsrcs, e)
			if err != nil {
				log.Debug().Err(err).Str("relay_name", target.relayName).Msg("LiteZapp: relay fallback skipped")
				continue
			}
			log.Warn().Str("call_id", callID).Str("relay_name", target.relayName).Bool("fna", target.isFNA).
				Msg("LiteZapp: no media from the caller on this relay, trying another")
			if err = e.migrateGroupRelay(ctx, callID, link, target); err != nil {
				log.Warn().Err(err).Str("relay_name", target.relayName).Msg("LiteZapp: relay fallback dial failed")
				continue
			}
			allocateState.replaceDirect(allocate)
			_ = allocateState.SendCurrent(func(p []byte) error { _, err := link.Send(p); return err })
			if wait() {
				if r.peerRTP.Load() {
					log.Info().Str("call_id", callID).Str("relay_name", target.relayName).
						Msg("LiteZapp: caller media flowing on fallback relay")
				}
				return
			}
		}
	}()
}

// groupFallbackEndpoints (LiteZapp) lists the other usable non-FNA endpoints in a group relay
// allocation, deduplicated by socket address. Used by joinGroupRelays.
func groupFallbackEndpoints(relayUpdate *groupCallRelay, current *relayEndpoint) []relayEndpoint {
	if relayUpdate == nil {
		return nil
	}
	var out []relayEndpoint
	add := func(keep func(groupCallRelayEndpoint) bool) {
		for _, ep := range relayUpdate.Endpoints {
			if ep.IsFNA || ep.IPv4 == "" || ep.Port == 0 || !keep(ep) {
				continue
			}
			if int(ep.TokenID) >= len(relayUpdate.Tokens) || len(relayUpdate.Tokens[ep.TokenID]) == 0 {
				continue
			}
			cand := relayEndpoint{
				relayID:     ep.RelayID,
				relayName:   ep.RelayName,
				tokenID:     ep.TokenID,
				authTokenID: ep.AuthTokenID,
				isFNA:       false,
				addresses:   []relayAddress{{ipv4: ep.IPv4, port: ep.Port}},
			}
			if sameRelayAddress(&cand, current) {
				continue
			}
			dup := false
			for i := range out {
				if sameRelayAddress(&out[i], &cand) {
					dup = true
					break
				}
			}
			if !dup {
				out = append(out, cand)
			}
		}
	}
	// Prioriza relays com auth_token_id != 0 (sessão autenticada no servidor), depois os demais non-FNA.
	add(func(ep groupCallRelayEndpoint) bool { return ep.AuthTokenID != 0 })
	add(func(ep groupCallRelayEndpoint) bool { return ep.AuthTokenID == 0 })
	return out
}
