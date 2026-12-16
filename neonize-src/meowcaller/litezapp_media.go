package meowcaller

// LiteZapp: helpers of the media loop (engine_media.go) and of the participant receivers (group_media_receive.go).

import (
	"context"
	"crypto/rand"
	"fmt"
	"github.com/purpshell/meowcaller/relay"
	"github.com/purpshell/meowcaller/rtp"
	"github.com/purpshell/meowcaller/stun"
	"github.com/rs/zerolog"
	"go.mau.fi/whatsmeow/types"
	"maps"
	"net"
	"runtime/debug"
)

// LiteZapp (C2): contains any panic inside a media goroutine, logs the stack trace,
// and cancels the media loop cleanly instead of crashing the Nim/NVDA host process.
func recoverMediaPanic(log zerolog.Logger, callID, where string, stop context.CancelFunc) {
	if r := recover(); r != nil {
		log.Error().
			Str("call_id", callID).
			Str("goroutine", where).
			Interface("panic", r).
			Bytes("stack", debug.Stack()).
			Msg("LiteZapp: panic recovered in media goroutine")
		if stop != nil {
			stop()
		}
	}
}

// connectGroupRelay (LiteZapp) abre o DataChannel do relay eleito do grupo e envia o ping de
// consentimento (0x0801) sem enviar um STUN Allocate 1:1 de 9 streams antes do Allocate de grupo.
func (e *engine) connectGroupRelay(ctx context.Context, rd *relayData, inbound bool) (*relay.RelayMediaChannel, *relayEndpoint, error) {
	log := e.c.log
	ep := getMediaRelayEndpoint(rd, inbound)
	if ep == nil || len(ep.addresses) == 0 {
		return nil, nil, fmt.Errorf("relay has no usable endpoint")
	}
	addr := &net.UDPAddr{IP: net.ParseIP(ep.addresses[0].ipv4), Port: int(ep.addresses[0].port)}
	log.Info().Str("relay_name", ep.relayName).Str("addr", addr.String()).Msg("connecting group media transport to relay")
	e.c.diag.Emit("relay", map[string]any{
		"event": "endpoint", "relay_name": ep.relayName,
		"ipv4": ep.addresses[0].ipv4, "port": ep.addresses[0].port, "token_id": ep.tokenID,
	})
	ch, err := e.dialRelay(ctx, addr)
	if err != nil {
		return nil, nil, err
	}
	var ptx [12]byte
	_, _ = rand.Read(ptx[:])
	initPing := stun.BuildWhatsappPing(ptx, log)
	if _, err = ch.Send(initPing[:]); err != nil {
		ch.Close()
		return nil, nil, fmt.Errorf("group consent ping: %w", err)
	}
	log.Info().Str("relay_name", ep.relayName).Msg("group relay DataChannel open")
	return ch, ep, nil
}

// LiteZapp: interface opcional para recuperar quadros redundantes (SplitRed) antes do quadro principal.
type participantRedundantAudioDecoder interface {
	DecodeRedundant(payload []byte, lostBefore int) (recovered [][]float32, main []float32)
}

// LiteZapp: decodes RTP payload type 121, whose frames travel inside SplitRed blocks.
type participantRedAudioDecoder interface {
	DecodeRed(payload []byte, lostBefore int) (recovered [][]float32, main []float32)
}

// PreRegisterPeerDevice (LiteZapp) pré-deriva e registra as chaves SRTP de um dispositivo do par
// no momento do <preaccept>, evitando descarte de RTP entre o atendimento e a conclusão do rekey.
func (r *participantReceiveRegistry) PreRegisterPeerDevice(peerLID string) error {
	peerJID, err := types.ParseJID(peerLID)
	if err != nil {
		return fmt.Errorf("meowcaller: parse preaccept media peer: %w", err)
	}
	participantID := rtp.FormatE2ESrtpParticipantID(peerJID.String())
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.hasGroupUpdate {
		return nil
	}
	if _, ok := r.byDeviceID[participantID]; ok {
		return nil
	}
	receiver, err := r.newReceiver(peerJID.ToNonAD(), peerJID, 0, false)
	if err != nil {
		return err
	}
	r.byDeviceID[participantID] = receiver
	r.bySSRC[receiver.ssrc] = receiver
	r.byVideoSSRC[receiver.videoSSRC] = receiver
	r.byAppDataSSRC[receiver.appDataSSRC] = receiver
	for _, streamSSRC := range receiver.streamSSRCs {
		r.bySRTCPSSRC[streamSSRC] = receiver
	}
	r.rosterGeneration++
	return nil
}

// ActiveAudioReceivers (LiteZapp) maps each active audio SSRC to its participant's receiver.
func (r *participantReceiveRegistry) ActiveAudioReceivers() map[uint32]*participantAudioReceiver {
	r.mu.RLock()
	defer r.mu.RUnlock()
	return maps.Clone(r.bySSRC)
}

// LiteZapp: autentica e decifra o SRTP de áudio antes da fila de reordenação,
// impedindo que pacotes corrompidos alterem a janela de SequenceNumber.
func (r *participantReceiveRegistry) UnprotectAudioPacket(packet []byte) (unprotectedParticipantMedia, bool) {
	header, ok := rtp.ParseRtpHeader(packet)
	if !ok {
		return unprotectedParticipantMedia{}, false
	}
	r.mu.RLock()
	defer r.mu.RUnlock()
	return r.unprotectAudioLocked(header, packet)
}

func (r *participantReceiveRegistry) unprotectAudioLocked(header rtp.RtpHeader, packet []byte) (unprotectedParticipantMedia, bool) {
	receiver := r.bySSRC[header.Ssrc]
	if receiver == nil {
		return unprotectedParticipantMedia{}, false
	}

	receiver.mu.Lock()
	defer receiver.mu.Unlock()
	authenticatedHeader, payload, ok := receiver.pipe.UnprotectAudio(packet)
	if !ok {
		return unprotectedParticipantMedia{}, false
	}
	return receiver.unprotectedMedia(authenticatedHeader, payload), true
}

// LiteZapp: decodifica um pacote de áudio já autenticado e ordenado por SequenceNumber,
// mantendo r.mu.RLock() durante o decode e descartando se o participante já saiu do grupo.
func (r *participantReceiveRegistry) DecodeOrderedAudio(media unprotectedParticipantMedia, lostBefore int) (decodedParticipantAudio, bool) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	if r.bySSRC[media.Header.Ssrc] != media.receiver {
		return decodedParticipantAudio{}, false
	}
	return r.decodeOrderedLocked(media, lostBefore), true
}

func (r *participantReceiveRegistry) decodeOrderedLocked(media unprotectedParticipantMedia, lostBefore int) decodedParticipantAudio {
	receiver := media.receiver
	receiver.mu.Lock()
	var recovered [][]float32
	var pcm []float32
	payloadType := media.Header.PayloadType
	red, isRed := receiver.decoder.(participantRedAudioDecoder)
	if isRed && payloadType == rtp.RtpPayloadTypeMlowRed {
		recovered, pcm = red.DecodeRed(media.Payload, lostBefore)
	} else if lostBefore > 0 {
		if redDec, ok := receiver.decoder.(participantRedundantAudioDecoder); ok {
			recovered, pcm = redDec.DecodeRedundant(media.Payload, lostBefore)
		} else {
			pcm = receiver.decoder.Decode(media.Payload)
		}
	} else {
		pcm = receiver.decoder.Decode(media.Payload)
	}
	receiver.mu.Unlock()
	return decodedParticipantAudio{
		ParticipantID: media.ParticipantID,
		UserJID:       media.UserJID,
		DeviceJID:     media.DeviceJID,
		PID:           media.PID,
		HasPID:        media.HasPID,
		SSRC:          media.Header.Ssrc,
		Timestamp:     media.Header.Timestamp,
		Recovered:     recovered,
		PCM:           pcm,
	}
}
