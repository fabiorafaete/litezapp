package meowcaller

// LiteZapp: group calls that are still going after this client left them.
//
// Leaving a group call sends <terminate> to the call's server JID (hangup): only this client's
// leg ends and the others carry on. The server keeps sending this account the call's roster
// updates, and a final <terminate reason="group_call_ended"> when the last people leave (live
// log, 2026-12-13 16:10:03 -> 16:10:47). While someone is still connected the call is joinable,
// as in WhatsApp's "Join" in the calls list: RejoinCall joins it again under the same call ID,
// as WhatsApp Web does (signaling/litezapp_group_rejoin.go): lobby query, then <accept>.
//
// Nothing of the previous session is reused on the relays. Until 2026-12-15 the relays where people
// had been heard were reopened with the old allocation. In the three rejoins of 15:48 it was active
// (bsb1c01) with the same participant ID as the new one, and no relay delivered any audio.

import (
	"context"
	"errors"
	"sync"
	"time"

	"github.com/purpshell/meowcaller/signaling"
	waBinary "go.mau.fi/whatsmeow/binary"
	"go.mau.fi/whatsmeow/types"
)

const lobbyTimeout = 5 * time.Second

var errCallNotActive = errors.New("meowcaller: call is no longer active")

// JoinableCall is a group call this client left (or did not answer) that is still going.
type JoinableCall struct {
	CallID  string
	Creator types.JID
	Video   bool
	// Participants are the other participants still connected.
	Participants []GroupCallParticipant
}

type joinableEntry struct {
	creator types.JID
	video   bool
	update  groupCallUpdate
	relay   *relayEndpoint // where the group was heard before leaving
}

type joinableRegistry struct {
	mu      sync.Mutex
	entries map[string]*joinableEntry
	hook    func(JoinableCall, bool)
}

// OnJoinableCall is called when a group call becomes joinable (active=true), when its
// participants change, and when it ends or is joined again (active=false).
func (c *Client) OnJoinableCall(fn func(call JoinableCall, active bool)) {
	c.eng.joinable.mu.Lock()
	c.eng.joinable.hook = fn
	c.eng.joinable.mu.Unlock()
}

// JoinableCalls lists the group calls that can be joined again.
func (c *Client) JoinableCalls() []JoinableCall {
	e := c.eng
	self := e.ownLID()
	e.joinable.mu.Lock()
	defer e.joinable.mu.Unlock()
	out := make([]JoinableCall, 0, len(e.joinable.entries))
	for id, entry := range e.joinable.entries {
		out = append(out, joinableView(id, entry, self))
	}
	return out
}

// RejoinCall prepares joining again a group call from JoinableCalls (the server is asked who is in it).
// Attach audio to the returned call, then Answer it to join; media starts when the server's
// relay allocation arrives.
func (c *Client) RejoinCall(ctx context.Context, callID string) (*Call, error) {
	return c.eng.rejoin(ctx, callID)
}

// leftGroupCall is the joinable entry for a group call this client is leaving (under e.mu).
func leftGroupCall(m *engineCall, reason string) *joinableEntry {
	if m == nil || !m.group || m.groupUpdate == nil {
		return nil
	}
	switch reason {
	case "hangup", "rejected", "media_lost":
	default:
		return nil
	}
	cloned := cloneGroupCallUpdate(*m.groupUpdate)
	// LiteZapp: o token de relay pré-desligamento expira no <terminate>; preservamos só o roster e PIDs
	// para que o reingresso aguarde o <relay> novo antes de iniciar mídia.
	cloned.Relay = nil
	return &joinableEntry{
		creator: m.creator, video: m.localVideo || m.remoteVideo,
		update: cloned, relay: m.heardRelay,
	}
}

func joinableView(callID string, entry *joinableEntry, self types.JID) JoinableCall {
	return JoinableCall{
		CallID: callID, Creator: entry.creator, Video: entry.video,
		Participants: groupCallStateFromUpdate(groupCallUpdate{
			CallID: callID, Participants: connectedRemoteUsers(entry.update, self, types.EmptyJID),
		}).Participants,
	}
}

func (e *engine) rememberJoinable(entry joinableEntry) {
	if len(connectedRemoteUsers(entry.update, e.ownLID(), types.EmptyJID)) == 0 {
		return
	}
	e.joinable.mu.Lock()
	if e.joinable.entries == nil {
		e.joinable.entries = make(map[string]*joinableEntry)
	}
	e.joinable.entries[entry.update.CallID] = &entry
	e.joinable.mu.Unlock()
	e.c.log.Info().Str("call_id", entry.update.CallID).Msg("LiteZapp: left a group call that is still going; joinable")
	e.emitJoinable(entry.update.CallID, &entry, true)
}

// updateJoinable applies a roster update to a joinable call; false if the call is not joinable.
func (e *engine) updateJoinable(update groupCallUpdate) bool {
	e.joinable.mu.Lock()
	entry := e.joinable.entries[update.CallID]
	if entry == nil {
		e.joinable.mu.Unlock()
		return false
	}
	if update.TransactionID != 0 && update.TransactionID <= entry.update.TransactionID {
		e.joinable.mu.Unlock()
		return true
	}
	stored := cloneGroupCallUpdate(update)
	// LiteZapp: não reutilizar relay expirado antes de reingressar na chamada.
	stored.Relay = nil
	fillMissingGroupPIDs(&stored, entry.update)
	entry.update = stored
	active := len(connectedRemoteUsers(stored, e.ownLID(), types.EmptyJID)) > 0
	if !active {
		delete(e.joinable.entries, update.CallID)
	}
	e.joinable.mu.Unlock()
	e.emitJoinable(update.CallID, entry, active)
	return true
}

// forgetJoinable drops a joinable call and reports it inactive; false if it was not joinable.
func (e *engine) forgetJoinable(callID string) bool {
	e.joinable.mu.Lock()
	entry := e.joinable.entries[callID]
	delete(e.joinable.entries, callID)
	e.joinable.mu.Unlock()
	if entry == nil {
		return false
	}
	e.emitJoinable(callID, entry, false)
	return true
}

func (e *engine) emitJoinable(callID string, entry *joinableEntry, active bool) {
	e.joinable.mu.Lock()
	hook := e.joinable.hook
	view := joinableView(callID, entry, e.ownLID())
	e.joinable.mu.Unlock()
	if hook != nil {
		hook(view, active)
	}
}

// queryLobby asks the server who is in a call this client left. over means the server no longer has
// it. No answer is not an error: the roster kept from the server's updates is used instead.
func (e *engine) queryLobby(ctx context.Context, callID string, creator types.JID) (update *groupCallUpdate, over bool) {
	ctx, cancel := context.WithTimeout(ctx, lobbyTimeout)
	defer cancel()
	requestID := e.nextCallNodeID()
	node, err := signaling.BuildLobbyQuery(callID, creator, requestID)
	var ack *waBinary.Node
	if err == nil {
		ack, err = e.requestCall(ctx, node, requestID)
	}
	if err == nil {
		if code := ack.AttrGetter().OptionalString("error"); code != "" {
			err = errors.New("server error " + code)
		}
	}
	var parsed *signaling.GroupCallUpdate
	var found bool
	if err == nil {
		parsed, found, err = signaling.ParseInitialGroupCallAck(ack)
	}
	if err != nil {
		e.c.log.Warn().Err(err).Str("call_id", callID).Msg("LiteZapp: group call lobby not available, using the last roster")
		return nil, false
	}
	if !found {
		return nil, true
	}
	lobby := groupCallUpdateFromSignaling(*parsed)
	lobby.Relay = nil // only the allocation that follows our <accept> is ours
	return &lobby, len(connectedRemoteUsers(lobby, e.ownLID(), types.EmptyJID)) == 0
}

func (e *engine) rejoin(ctx context.Context, callID string) (*Call, error) {
	e.joinable.mu.Lock()
	listed := e.joinable.entries[callID]
	var creator types.JID
	if listed != nil {
		creator = listed.creator
	}
	e.joinable.mu.Unlock()
	if listed == nil {
		return nil, errCallNotActive
	}
	// Asked while the call is still listed, so the roster updates that arrive meanwhile are kept.
	lobby, over := e.queryLobby(ctx, callID, creator)
	if over {
		e.forgetJoinable(callID)
		return nil, errCallNotActive
	}
	e.joinable.mu.Lock()
	entry := e.joinable.entries[callID]
	delete(e.joinable.entries, callID)
	e.joinable.mu.Unlock()
	if entry == nil {
		return nil, errCallNotActive
	}
	restore := func() {
		e.joinable.mu.Lock()
		if e.joinable.entries == nil {
			e.joinable.entries = make(map[string]*joinableEntry)
		}
		if _, again := e.joinable.entries[callID]; !again {
			e.joinable.entries[callID] = entry
		}
		e.joinable.mu.Unlock()
	}
	peer := entry.creator
	call := &Call{eng: e, id: callID, peer: peer, phase: CallPhaseRinging}
	e.mu.Lock()
	if current := e.calls[callID]; current != nil && current.call != nil && current.call.State() != CallPhaseEnded {
		e.mu.Unlock()
		restore()
		return nil, errors.New("meowcaller: already in this call")
	}
	m := e.entry(callID)
	m.call = call
	m.selfLID = e.ownLID().String()
	m.peerLID = peer.String()
	m.creator = entry.creator
	m.from = types.NewJID(callID, "call")
	m.direction = CallDirectionIncoming
	m.group = true
	m.localVideo = entry.video
	m.remoteVideo = entry.video
	m.heardRelay = entry.relay
	m.rejoining = true
	m.inviteSelfDevice = groupCallDevice{
		JID:        e.ownLID(),
		Capability: signaling.CapabilityOffer,
	}
	e.mu.Unlock()
	e.applyGroupUpdate(entry.update)
	if lobby != nil {
		e.applyGroupUpdate(*lobby)
	}
	e.c.log.Info().Str("call_id", callID).Bool("lobby", lobby != nil).Msg("LiteZapp: rejoining group call")
	e.emitJoinable(callID, entry, false)
	return call, nil
}
