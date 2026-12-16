package signaling

import (
	"fmt"

	waBinary "go.mau.fi/whatsmeow/binary"
	"go.mau.fi/whatsmeow/types"
)

// LiteZapp: joining a group call that is already going on, as WhatsApp Web does it (capture in
// WinZapp's datasheets/voip-ongoing-group-join.md): the lobby query, then one <accept> carrying
// the capability. There is no <preaccept>; that one answers an invite that is ringing.

// BuildLobbyQuery asks the server who is in a group call this account is not in.
func BuildLobbyQuery(callID string, callCreator types.JID, requestID string) (waBinary.Node, error) {
	if callID == "" || callCreator.IsEmpty() || requestID == "" {
		return waBinary.Node{}, fmt.Errorf("signaling: build lobby query: incomplete identity")
	}
	return callWrap(types.NewJID(callID, "call"), &requestID, waBinary.Node{
		Tag:   "lobby",
		Attrs: waBinary.Attrs{"call-id": callID, "call-creator": callCreator, "query": "1"},
	}), nil
}

// BuildOngoingGroupJoin builds the <accept> that joins a group call already going on.
func BuildOngoingGroupJoin(callID string, callCreator types.JID, requestID string, video bool) (waBinary.Node, error) {
	if callID == "" || callCreator.IsEmpty() || requestID == "" {
		return waBinary.Node{}, fmt.Errorf("signaling: build ongoing group join: incomplete identity")
	}
	accept := BuildAccept(&AcceptParams{
		CallID:      callID,
		To:          types.NewJID(callID, "call"),
		CallCreator: callCreator,
		AudioRates:  []string{"16000"},
		Capability:  append([]byte(nil), CapabilityOffer...),
		Video:       video,
	})
	accept.Attrs["id"] = requestID
	return accept, nil
}
