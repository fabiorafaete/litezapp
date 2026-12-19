package meowcaller

// LiteZapp: call admin actions on another participant (mute request and removal). The stanza
// formats are in signaling/litezapp_group_moderation.go.

import (
	"context"
	"errors"

	"go.mau.fi/whatsmeow/types"

	"github.com/purpshell/meowcaller/signaling"
)

// ErrNotInCall is returned when the person is no longer in the call's roster.
var ErrNotInCall = errors.New("meowcaller: participant is not in the call")

// RequestParticipantMute asks the participant's devices in the call to mute their microphone.
// It returns the request IDs sent, so the caller can match the server's ack.
func (c *Call) RequestParticipantMute(participant types.JID) ([]string, error) {
	if c == nil || c.eng == nil {
		return nil, errors.New("meowcaller: no call")
	}
	return c.eng.requestParticipantMute(c.id, participant)
}

// RemoveParticipant asks the server to remove the participant from the group call. Only a call
// admin may do it; the server's ack (or error) answers the returned request ID.
func (c *Call) RemoveParticipant(participant types.JID) (string, error) {
	if c == nil || c.eng == nil {
		return "", errors.New("meowcaller: no call")
	}
	return c.eng.removeParticipant(c.id, participant)
}

// participantDevices is the roster entry for the person (matched by LID or phone) and the
// devices the roster lists for it.
func (e *engine) participantDevices(callID string, who types.JID) (types.JID, []types.JID, error) {
	e.mu.Lock()
	defer e.mu.Unlock()
	m := e.calls[callID]
	if m == nil || !m.group {
		return types.EmptyJID, nil, errors.New("meowcaller: not a group call")
	}
	if m.groupUpdate == nil {
		return types.EmptyJID, nil, ErrNotInCall
	}
	user := who.ToNonAD()
	for _, p := range m.groupUpdate.Participants {
		if p.JID.ToNonAD() != user && (p.PN.IsEmpty() || p.PN.ToNonAD() != user) {
			continue
		}
		var devices []types.JID
		for _, d := range p.Devices {
			if !d.JID.IsEmpty() {
				devices = append(devices, d.JID)
			}
		}
		return p.JID.ToNonAD(), devices, nil
	}
	return types.EmptyJID, nil, ErrNotInCall
}

func (e *engine) requestParticipantMute(callID string, who types.JID) ([]string, error) {
	if err := e.requireRawCallAdapter(); err != nil {
		return nil, err
	}
	creator, err := e.callControlCreator(callID)
	if err != nil {
		return nil, err
	}
	user, devices, err := e.participantDevices(callID, who)
	if err != nil {
		return nil, err
	}
	if len(devices) == 0 {
		devices = []types.JID{user} // no device in the roster yet: the server fans out to the user
	}
	var ids []string
	for _, device := range devices {
		id := e.nextCallNodeID()
		if err = e.transmitCallNode(context.Background(), signaling.BuildPeerMuteRequest(callID, device, creator, id)); err != nil {
			return ids, err
		}
		ids = append(ids, id)
	}
	e.c.log.Info().Str("call_id", callID).Int("devices", len(ids)).Msg("LiteZapp: peer mute requested")
	return ids, nil
}

func (e *engine) removeParticipant(callID string, who types.JID) (string, error) {
	if err := e.requireRawCallAdapter(); err != nil {
		return "", err
	}
	creator, err := e.callControlCreator(callID)
	if err != nil {
		return "", err
	}
	user, _, err := e.participantDevices(callID, who)
	if err != nil {
		return "", err
	}
	id := e.nextCallNodeID()
	if err = e.transmitCallNode(context.Background(), signaling.BuildRemoveUser(callID, creator, user, id)); err != nil {
		return "", err
	}
	e.c.log.Info().Str("call_id", callID).Msg("LiteZapp: participant removal requested")
	return id, nil
}
