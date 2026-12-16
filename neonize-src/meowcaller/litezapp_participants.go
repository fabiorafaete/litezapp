package meowcaller

// LiteZapp: per-participant call lifecycle.
//
//   - A <terminate> ends the call only when it ends it for this client. In a group call (or a
//     direct call being upgraded), a terminate from one participant's device (an invitee that
//     declined, timed out or stopped ringing, or a participant that left) leaves the call up
//     while another remote participant is still connected; the server's roster update removes
//     that participant.
//   - A direct call whose group upgrade never formed (no shared group key yet: the invitee
//     never connected) goes back to being the direct call when the server ends the upgrade
//     (group_call_ended) while the original peer is still connected: on WhatsApp the call with
//     the first person continues when the person you add does not answer.
//   - The invite roster names the callee device that answered, with that device's capability.

import (
	"go.mau.fi/whatsmeow/types"
	"go.mau.fi/whatsmeow/types/events"
)

func (m *engineCall) rememberPreacceptDevice(device groupCallDevice) {
	if device.JID.IsEmpty() {
		return
	}
	if m.preacceptDevices == nil {
		m.preacceptDevices = make(map[types.JID]groupCallDevice)
	}
	m.preacceptDevices[device.JID] = device
}

// answeringDevice is the invite identity of the device that accepted: its own preaccept
// capability when it sent one, otherwise the last capability seen on that device's JID.
func (m *engineCall) answeringDevice(from types.JID) groupCallDevice {
	if from.IsEmpty() {
		return m.invitePeerDevice
	}
	if device, ok := m.preacceptDevices[from]; ok {
		return device
	}
	device := m.invitePeerDevice
	device.JID = from
	return device
}

func (e *engine) onTerminateEvent(ev *events.CallTerminate) {
	if ev == nil {
		return
	}
	if e.forgetJoinable(ev.CallID) { // LiteZapp: a call this client left has ended
		e.c.log.Info().Str("call_id", ev.CallID).Str("reason", ev.Reason).Msg("LiteZapp: joinable group call ended")
		return
	}
	if e.lookup(ev.CallID) == nil {
		// The server repeats the final terminate (one per stanza it fans out): the call is already over.
		e.c.log.Debug().Str("call_id", ev.CallID).Str("reason", ev.Reason).Msg("LiteZapp: duplicate terminate ignored")
		return
	}
	if e.keepCallOnTerminate(ev.CallID, ev.From, ev.Reason) {
		return
	}
	e.onTerminate(ev.CallID, ev.Reason)
}

// keepCallOnTerminate decides, under the engine lock, whether a terminate leaves this call up.
func (e *engine) keepCallOnTerminate(callID string, from types.JID, reason string) bool {
	self := e.ownLID()
	e.mu.Lock()
	m := e.calls[callID]
	if m == nil || m.groupUpdate == nil {
		e.mu.Unlock()
		return false // a direct call: the peer's terminate ends it, as upstream
	}
	sender := from.ToNonAD()
	fromServer := from.Server == "call" || from.IsEmpty()
	others := connectedRemoteUsers(*m.groupUpdate, self, sender)
	revert := fromServer && reason == "group_call_ended" && !m.hasGroupEpoch && m.relay != nil &&
		len(others) > 0 && !m.directFrom.IsEmpty()
	var call *Call
	var peerState []GroupCallParticipant
	if revert {
		peerState = directPeerState(*m.groupUpdate, others)
		m.group = false
		m.groupUpdate = nil
		m.from = m.directFrom
		m.ackRekeyTxID = 0
		call = m.call
	}
	keepForParticipant := !fromServer && !sender.IsEmpty() && sender != self.ToNonAD() && len(others) > 0
	e.mu.Unlock()

	switch {
	case revert:
		e.c.log.Info().Str("call_id", callID).Str("reason", reason).
			Msg("LiteZapp: group upgrade ended before anyone joined; the direct call continues")
		if call != nil {
			call.revertGroupState(peerState)
		}
		return true
	case keepForParticipant:
		e.c.log.Info().Str("call_id", callID).Str("from", from.String()).Str("reason", reason).
			Int("still_connected", len(others)).
			Msg("LiteZapp: one participant's terminate; the call continues")
		return true
	}
	if fromServer && len(others) > 0 {
		e.c.log.Info().Str("call_id", callID).Str("reason", reason).Int("still_connected", len(others)).
			Msg("LiteZapp: server ended the group call")
	}
	return false
}

// connectedRemoteUsers lists the connected participants other than this client and sender.
func connectedRemoteUsers(update groupCallUpdate, self, sender types.JID) []groupCallParticipant {
	selfUser := self.ToNonAD()
	var out []groupCallParticipant
	for _, p := range update.Participants {
		if p.State != "connected" {
			continue
		}
		user := p.JID.ToNonAD()
		if user == selfUser || (!sender.IsEmpty() && (user == sender || p.PN.ToNonAD() == sender)) {
			continue
		}
		out = append(out, p)
	}
	return out
}

func directPeerState(update groupCallUpdate, connected []groupCallParticipant) []GroupCallParticipant {
	return groupCallStateFromUpdate(groupCallUpdate{
		CallID: update.CallID, CallCreator: update.CallCreator, TransactionID: update.TransactionID,
		Participants: connected,
	}).Participants
}

// revertGroupState publishes a roster with only the participants still in the direct call,
// at a newer transaction so it replaces the upgrade's roster.
func (c *Call) revertGroupState(participants []GroupCallParticipant) {
	c.mu.Lock()
	next := uint32(1)
	if c.groupState != nil {
		next = c.groupState.TransactionID + 1
	}
	c.mu.Unlock()
	c.setGroupState(GroupCallState{TransactionID: next, Participants: participants})
}
