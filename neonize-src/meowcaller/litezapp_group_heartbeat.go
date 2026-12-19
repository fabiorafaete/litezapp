package meowcaller

// LiteZapp: what keeps a group call up on the server and how people join one already going on.

import (
	"context"
	"time"

	waBinary "go.mau.fi/whatsmeow/binary"
	"go.mau.fi/whatsmeow/types"

	"github.com/purpshell/meowcaller/signaling"
)

// groupHeartbeatInterval is WA Web's heartbeat_interval_s default.
const groupHeartbeatInterval = 10 * time.Second

// startGroupHeartbeat tells the server every 10 s that this device is still in the group call.
// WinZapp saw the server drop a group participant that sent none, about 21 s after its media
// started (reason user_invisible). It runs once per call, from the moment the call is a group
// call with media, and stops with the call. 1:1 calls send none.
func (e *engine) startGroupHeartbeat(callID string) {
	// Source of truth: https://github.com/gabrielhhaber/WinZapp_Python/issues/1052
	e.startGroupHeartbeatWhen(callID, true)
}

// KeepGroupCallAlive starts the group heartbeat before any media: the creator alone in a call link has no
// relay yet, so media (and its heartbeat) never starts, and the server ended the call about 60 s later
// (LiteZapp log, 2026-12-19 10:50:04 -> 10:51:04, reason group_call_ended). Safe to call more than once.
func (c *Call) KeepGroupCallAlive() {
	if c == nil || c.eng == nil {
		return
	}
	c.eng.startGroupHeartbeatWhen(c.id, false)
}

func (e *engine) startGroupHeartbeatWhen(callID string, needMedia bool) {
	e.mu.Lock()
	m := e.calls[callID]
	if m == nil || m.call == nil || !m.group || (needMedia && !m.started) || m.heartbeatCancel != nil {
		e.mu.Unlock()
		return
	}
	ctx, cancel := context.WithCancel(context.Background())
	m.heartbeatCancel = cancel
	e.mu.Unlock()
	interval := e.groupHeartbeatInterval
	if interval <= 0 {
		interval = groupHeartbeatInterval
	}
	e.c.log.Info().Str("call_id", callID).Msg("LiteZapp: group heartbeat started")
	go func() {
		ticker := time.NewTicker(interval)
		defer ticker.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
				e.sendGroupHeartbeat(ctx, callID, m)
			}
		}
	}()
}

func (e *engine) sendGroupHeartbeat(ctx context.Context, callID string, m *engineCall) {
	e.mu.Lock()
	current, group, creator := e.calls[callID] == m, m.group, m.creator
	e.mu.Unlock()
	if !current || !group || creator.IsEmpty() {
		return
	}
	node := signaling.BuildHeartbeat(callID, creator, e.nextCallNodeID())
	node.Attrs["to"] = types.NewJID(callID, "call") // a JID on the wire, as in the other group stanzas
	// A failure is only logged: the next beat tries again, and media has its own watchdog.
	if err := e.transmitCallNode(ctx, node); err != nil && ctx.Err() == nil {
		e.c.log.Warn().Err(err).Str("call_id", callID).Msg("LiteZapp: group heartbeat failed")
	}
}

// participantInviteNode builds the offer that adds someone to a call. The offer sent to the
// person, with the whole roster, is what turns a 1:1 call into a group call. Once the server
// holds the group call, WhatsApp Web sends the offer to the call and names only who is invited;
// WinZapp saw the server ignore the other one then.
func (e *engine) participantInviteNode(
	ctx context.Context, callID string, params signaling.GroupInviteOfferParams,
) (waBinary.Node, error) {
	e.mu.Lock()
	m := e.calls[callID]
	onServer := m != nil && m.group && m.groupUpdate != nil
	e.mu.Unlock()
	if !onServer {
		return signaling.BuildGroupInviteOffer(params)
	}
	var phone types.JID
	if e.c.wa != nil && e.c.wa.Store != nil && e.c.wa.Store.LIDs != nil {
		phone, _ = e.c.wa.Store.LIDs.GetPNForLID(ctx, params.To)
	}
	e.c.log.Info().Str("call_id", callID).Msg("LiteZapp: inviting into the ongoing group call")
	return signaling.BuildGroupCallInvite(signaling.GroupCallInviteParams{
		CallID: callID, CallCreator: params.CallCreator, Target: params.To, TargetPN: phone,
		TargetDevices: params.TargetDevices, Video: params.Video,
	})
}
