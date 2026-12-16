package meowcaller

// LiteZapp: corrida paralela de relays para chamadas 1:1 (saída e entrada).
// Em vez de testar 1 relay por vez (~3,5 s cada), abre todos os candidatos oferecidos
// em paralelo, envia STUN Allocate a cada 500 ms e promove na hora:
//   1. o primeiro que responder STUN Allocate Success (menor RTT);
//   2. qualquer candidato secundário que receber o 1º pacote RTP autenticado do par.
// Ao estabilizar a mídia no vencedor, fecha todos os perdedores.

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"net"
	"sync"
	"sync/atomic"
	"time"

	"github.com/purpshell/meowcaller/relay"
	"github.com/purpshell/meowcaller/stun"
	"github.com/rs/zerolog"
)

const relayRaceAllocateInterval = 500 * time.Millisecond

type relayConn interface {
	Send(data []byte) (int, error)
	Recv(buf []byte) (int, error)
	Close() error
}

type relayRaceDialFunc func(ctx context.Context, addr *net.UDPAddr) (relayConn, error)

type relayRaceCandidate struct {
	ep       *relayEndpoint
	ch       relayConn
	allocate []byte
	rtt      time.Duration

	mu      sync.Mutex
	allocOK bool
	closed  bool
	isOwner bool
}

func (c *relayRaceCandidate) close() {
	c.mu.Lock()
	if c.closed {
		c.mu.Unlock()
		return
	}
	c.closed = true
	ch := c.ch
	c.mu.Unlock()
	if ch != nil {
		_ = ch.Close()
	}
}

// collectDirectRaceCandidates lista todos os endpoints utilizáveis sem duplicar ip:porta,
// respeitando a porta listada (3478/3480) e incluindo sonda em 3480 para relays FNA em 3478.
func collectDirectRaceCandidates(rd *relayData) []*relayEndpoint {
	if rd == nil || len(rd.relayKeyASCII) == 0 {
		return nil
	}
	var out []*relayEndpoint
	seen := make(map[string]struct{}, len(rd.endpoints)*2)
	appendEp := func(ep relayEndpoint, ipv4 string, port uint16) {
		if ipv4 == "" || port == 0 {
			return
		}
		if int(ep.tokenID) >= len(rd.relayTokens) || len(rd.relayTokens[ep.tokenID]) == 0 {
			return
		}
		key := fmt.Sprintf("%s:%d", ipv4, port)
		if _, exists := seen[key]; exists {
			return
		}
		seen[key] = struct{}{}
		copyEp := ep
		copyEp.addresses = []relayAddress{{ipv4: ipv4, port: port}}
		out = append(out, &copyEp)
	}
	for i := range rd.endpoints {
		ep := rd.endpoints[i]
		for _, addr := range ep.addresses {
			appendEp(ep, addr.ipv4, addr.port)
			if ep.isFNA && addr.port == 3478 {
				appendEp(ep, addr.ipv4, 3480)
			}
		}
	}
	return out
}

type relayRaceSession struct {
	callID     string
	log        zerolog.Logger
	ctx        context.Context
	cancel     context.CancelFunc
	mu         sync.Mutex
	active     *relayRaceCandidate
	candidates []*relayRaceCandidate
	promoted   atomic.Bool
	settled    atomic.Bool

	// firstRTPCh entrega o pacote que comprovou mídia em um candidato secundário.
	firstRTPCh chan []byte
	promoteFn  func(winner *relayRaceCandidate) error
	validateFn func(packet []byte) bool
	// keepFn guarda um perdedor já alocado como reserva aquecida (litezapp_group_links.go): se a
	// ligação virar grupo nesse relay, a conexão é reaproveitada. false = não guardou; fecha.
	keepFn func(c *relayRaceCandidate) bool
}

// stopLosers encerra a corrida: guarda como reserva os perdedores já alocados e fecha os demais.
func (s *relayRaceSession) stopLosers() {
	if !s.settled.CompareAndSwap(false, true) {
		return
	}
	s.mu.Lock()
	active := s.active
	cands := append([]*relayRaceCandidate(nil), s.candidates...)
	keep := s.keepFn
	s.mu.Unlock()
	if s.cancel != nil {
		s.cancel()
	}
	for _, c := range cands {
		if c == active {
			continue
		}
		c.mu.Lock()
		ready := c.ch != nil && c.allocOK && !c.closed
		c.mu.Unlock()
		if ready && keep != nil && keep(c) {
			continue
		}
		c.close()
	}
}

// closeAll fecha todos os candidatos da corrida (chamado no encerramento da mídia).
func (s *relayRaceSession) closeAll() {
	if s.cancel != nil {
		s.cancel()
	}
	s.mu.Lock()
	cands := append([]*relayRaceCandidate(nil), s.candidates...)
	s.mu.Unlock()
	for _, c := range cands {
		c.close()
	}
}

func (s *relayRaceSession) setActive(c *relayRaceCandidate) {
	s.mu.Lock()
	s.active = c
	if c != nil {
		c.isOwner = true
	}
	s.mu.Unlock()
}

func (s *relayRaceSession) attachSecondaryHandlers(
	validateFn func(packet []byte) bool,
	promoteFn func(winner *relayRaceCandidate) error,
) {
	s.mu.Lock()
	s.validateFn = validateFn
	s.promoteFn = promoteFn
	s.mu.Unlock()
}

// startDirectRelayRace abre todos os relays candidatos 1:1 em paralelo, retorna o primeiro que
// confirmar STUN Allocate (0x0103) e mantém os demais prontos para promover caso recebam o 1º RTP.
func (e *engine) startDirectRelayRace(
	parentCtx context.Context,
	callID string,
	rd *relayData,
	streamSsrcs [9]uint32,
	dialFn relayRaceDialFunc,
) (*relayRaceSession, *relayRaceCandidate, error) {
	candidates := collectDirectRaceCandidates(rd)
	if len(candidates) == 0 {
		return nil, nil, fmt.Errorf("relay has no usable endpoint")
	}
	if dialFn == nil {
		dialFn = func(ctx context.Context, addr *net.UDPAddr) (relayConn, error) {
			return e.dialRelay(ctx, addr)
		}
	}

	raceCtx, cancel := context.WithTimeout(parentCtx, 30*time.Second)
	sess := &relayRaceSession{
		callID:     callID,
		log:        e.c.log,
		ctx:        raceCtx,
		cancel:     cancel,
		firstRTPCh: make(chan []byte, 4),
	}

	winnerCh := make(chan *relayRaceCandidate, len(candidates))
	winnerChosen := make(chan struct{})
	errCh := make(chan error, len(candidates))
	var activeCount atomic.Int32
	activeCount.Store(int32(len(candidates)))

	for _, ep := range candidates {
		ep := ep
		allocate, err := buildDirectAllocate(rd, ep, streamSsrcs, e)
		if err != nil {
			if activeCount.Add(-1) == 0 {
				errCh <- err
			}
			continue
		}
		cand := &relayRaceCandidate{
			ep:       ep,
			allocate: allocate,
		}
		sess.mu.Lock()
		sess.candidates = append(sess.candidates, cand)
		sess.mu.Unlock()

		go func() {
			defer recoverMediaPanic(e.c.log, callID, "relay_race_candidate", nil)
			addr := &net.UDPAddr{IP: net.ParseIP(ep.addresses[0].ipv4), Port: int(ep.addresses[0].port)}
			startAt := time.Now()
			ch, err := dialFn(raceCtx, addr)
			if err != nil {
				e.c.log.Debug().Err(err).Str("call_id", callID).Str("relay_name", ep.relayName).
					Str("addr", addr.String()).Msg("LiteZapp: relay race dial failed")
				if activeCount.Add(-1) == 0 {
					errCh <- err
				}
				return
			}
			cand.mu.Lock()
			if cand.closed || raceCtx.Err() != nil {
				cand.mu.Unlock()
				_ = ch.Close()
				return
			}
			cand.ch = ch
			cand.mu.Unlock()

			// Envia ping de consentimento (0x0801) e STUN Allocate inicial na hora.
			var ptx [12]byte
			_, _ = rand.Read(ptx[:])
			ping := stun.BuildWhatsappPing(ptx, e.c.log)
			_, _ = ch.Send(ping[:])
			if _, err := ch.Send(allocate); err != nil {
				cand.close()
				if activeCount.Add(-1) == 0 {
					errCh <- err
				}
				return
			}
			e.c.log.Debug().Str("call_id", callID).Str("relay_name", ep.relayName).
				Str("addr", addr.String()).Msg("LiteZapp: relay race candidate probing")

			// Reenvia STUN Allocate a cada 500 ms até receber 0x0103; depois mantém consentimento (1 Hz)
			// enquanto estiver em standby para não esfriar durante o toque.
			stopRetry := make(chan struct{})
			defer close(stopRetry)
			go func() {
				ticker := time.NewTicker(relayRaceAllocateInterval)
				defer ticker.Stop()
				var tick uint64
				for {
					select {
					case <-raceCtx.Done():
						return
					case <-stopRetry:
						return
					case <-ticker.C:
						tick++
						cand.mu.Lock()
						doneAlloc := cand.allocOK
						inactive := cand.closed || cand.isOwner
						cand.mu.Unlock()
						if inactive {
							return
						}
						if doneAlloc && tick%2 != 0 {
							continue // 1 Hz após confirmar 0x0103
						}
						_, _ = ch.Send(allocate)
						if doneAlloc {
							var ktx [12]byte
							_, _ = rand.Read(ktx[:])
							kp := stun.BuildWhatsappPing(ktx, e.c.log)
							_, _ = ch.Send(kp[:])
						}
					}
				}
			}()

			buf := make([]byte, 1500)
			for {
				if raceCtx.Err() != nil {
					return
				}
				n, err := ch.Recv(buf)
				if err != nil {
					if activeCount.Add(-1) == 0 {
						select {
						case errCh <- err:
						default:
						}
					}
					return
				}
				pkt := buf[:n]
				if stun.IsStunPacket(pkt) {
					if mt, ok := stun.StunMessageType(pkt); ok {
						if mt == stun.MsgAllocateSuccess {
							cand.mu.Lock()
							first := !cand.allocOK
							cand.allocOK = true
							cand.rtt = time.Since(startAt)
							cand.mu.Unlock()
							if first {
								select {
								case winnerCh <- cand:
								default:
								}
								select {
								case <-winnerChosen:
								case <-raceCtx.Done():
									return
								}
								cand.mu.Lock()
								owner := cand.isOwner
								cand.mu.Unlock()
								if owner {
									return
								}
							}
						} else if mt == stun.MsgBindingRequest {
							if txBytes, ok := stun.StunTransactionID(pkt); ok && len(txBytes) == 12 {
								var reqTx [12]byte
								copy(reqTx[:], txBytes)
								resp := stun.EncodeStunRequest(stun.MsgBindingSuccess, reqTx, nil, rd.relayKeyASCII, false)
								_, _ = ch.Send(resp)
							}
						}
					}
					continue
				}

				// Pacote não-STUN em candidato secundário: se for RTP autenticado do par, promove na hora!
				sess.mu.Lock()
				isActive := sess.active == cand
				validate := sess.validateFn
				promote := sess.promoteFn
				sess.mu.Unlock()
				if isActive || sess.settled.Load() {
					return
				}
				if validate != nil && validate(pkt) {
					if sess.promoted.CompareAndSwap(false, true) {
						e.c.log.Info().Str("call_id", callID).Str("relay_name", ep.relayName).
							Str("addr", addr.String()).Msg("LiteZapp: secondary relay received first peer RTP, promoting")
						if promote != nil && promote(cand) == nil {
							pktCopy := append([]byte(nil), pkt...)
							select {
							case sess.firstRTPCh <- pktCopy:
							default:
							}
							sess.setActive(cand)
							sess.stopLosers()
						}
					}
					return
				}
			}
		}()
	}

	var winner *relayRaceCandidate
	select {
	case winner = <-winnerCh:
		sess.setActive(winner)
		close(winnerChosen)
	case err := <-errCh:
		// Só falha se todos os candidatos falharam antes de qualquer winner.
		select {
		case winner = <-winnerCh:
			sess.setActive(winner)
			close(winnerChosen)
		default:
			close(winnerChosen)
			sess.closeAll()
			return nil, nil, fmt.Errorf("all relay race candidates failed: %w", err)
		}
	case <-raceCtx.Done():
		close(winnerChosen)
		sess.closeAll()
		return nil, nil, raceCtx.Err()
	}

	e.c.log.Info().
		Str("call_id", callID).
		Str("relay_name", winner.ep.relayName).
		Str("addr", fmt.Sprintf("%s:%d", winner.ep.addresses[0].ipv4, winner.ep.addresses[0].port)).
		Dur("rtt", winner.rtt).
		Int("candidates", len(candidates)).
		Msg("LiteZapp: relay race initial winner")
	e.c.diag.Emit("relay", map[string]any{
		"event": "race_winner", "relay_name": winner.ep.relayName,
		"ipv4": winner.ep.addresses[0].ipv4, "port": winner.ep.addresses[0].port,
		"rtt_ms": winner.rtt.Milliseconds(), "candidates": len(candidates),
		"tx_id_hex": hex.EncodeToString(winner.allocate[8:20]),
	})
	return sess, winner, nil
}

// promoteRaceCandidate troca o relayLink ativo pelo vencedor secundário quando ele é um *relay.RelayMediaChannel.
func (e *engine) promoteRaceCandidate(
	callID string,
	link *relayLink,
	allocateState *groupRelayAllocateState,
	reconnector *relayReconnector,
	winner *relayRaceCandidate,
) error {
	rawCh, ok := winner.ch.(*relay.RelayMediaChannel)
	if !ok || rawCh == nil {
		return fmt.Errorf("candidate channel is not a RelayMediaChannel")
	}
	link.moveMu.Lock()
	defer link.moveMu.Unlock()
	if link.isClosed() {
		return fmt.Errorf("relay link is closed")
	}
	// O relay que sai continua aberto como reserva (antes era fechado; ver litezapp_group_links.go).
	retired, _ := allocateState.snapshot()
	if err := link.switchTo(&relayPort{ch: rawCh, endpoint: winner.ep}, retired, false); err != nil {
		return err
	}
	allocateState.replaceDirect(winner.allocate)
	reconnector.observeRx()
	reconnector.observePeerRTP()
	e.mu.Lock()
	var vs *videoSender
	if m := e.calls[callID]; m != nil {
		vs = m.videoTx
	}
	e.mu.Unlock()
	vs.relayReconnected()
	return nil
}
