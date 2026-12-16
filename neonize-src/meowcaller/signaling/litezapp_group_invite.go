package signaling

// LiteZapp: adding someone to a call that is already a group call.

import (
	"fmt"
	waBinary "go.mau.fi/whatsmeow/binary"
	"go.mau.fi/whatsmeow/types"
)

// GroupCallInviteParams (LiteZapp) contains the wire inputs for adding one person to a call
// the server already holds as a group call.
type GroupCallInviteParams struct {
	CallID        string
	CallCreator   types.JID
	Target        types.JID
	TargetPN      types.JID // optional
	TargetDevices []types.JID
	Video         bool
}

// BuildGroupCallInvite (LiteZapp) addresses the offer to the call and names only the invited
// person, as WhatsApp Web does.
func BuildGroupCallInvite(params GroupCallInviteParams) (waBinary.Node, error) {
	// Source of truth: WhatsApp Web capture of 2026-11-17 in WinZapp's meowcaller patch 0028 (gabrielhhaber/WinZapp_Python)
	if params.CallID == "" || params.CallCreator.IsEmpty() || params.Target.IsEmpty() || len(params.TargetDevices) == 0 {
		return waBinary.Node{}, fmt.Errorf("signaling: build group call invite: call identity, target and target devices are required")
	}
	devices := make([]waBinary.Node, len(params.TargetDevices))
	for i, device := range params.TargetDevices {
		devices[i] = waBinary.Node{Tag: "device", Attrs: waBinary.Attrs{"jid": device}}
	}
	user := waBinary.Attrs{"jid": params.Target.ToNonAD()}
	if !params.TargetPN.IsEmpty() {
		user["user_pn"] = params.TargetPN.ToNonAD()
	}
	children := []waBinary.Node{audioOpus("16000")}
	if params.Video {
		children = append(children, groupVideoOfferNode())
	}
	children = append(children,
		waBinary.Node{Tag: "net", Attrs: waBinary.Attrs{"medium": "2"}},
		waBinary.Node{Tag: "invite", Content: []waBinary.Node{{Tag: "user", Attrs: user, Content: devices}}},
	)
	return callWrap(types.NewJID(params.CallID, "call"), nil,
		offerAction("offer", params.CallID, params.CallCreator, children)), nil
}
