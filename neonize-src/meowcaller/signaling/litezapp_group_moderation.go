package signaling

// LiteZapp: a call admin muting or removing someone in a group call.
//
// Read from WhatsApp Desktop's own call engine (WhatsAppNative.Voip.dll 2.2647.101, functions
// serialize_mute_v2, wa_call_request_peer_mute_in_group_call, serialize_remove_user and
// wa_call_remove_user_internal):
//   - mute request: <mute_v2 call-id call-creator request-state="1"/> (no mute-state), sent to the
//     muted person's active device; that device mutes and broadcasts its own mute_v2 mute-state="1".
//   - remove: <remove_user call-id call-creator jid=removee/>, sent to the call; the server answers
//     with an ack carrying <user jid> or an <error>. Only a call admin may send it.

import (
	waBinary "go.mau.fi/whatsmeow/binary"
	"go.mau.fi/whatsmeow/types"
)

// BuildPeerMuteRequest asks one participant device to mute its microphone.
func BuildPeerMuteRequest(callID string, to, creator types.JID, requestID string) waBinary.Node {
	return callWrap(to, &requestID, waBinary.Node{
		Tag:   "mute_v2",
		Attrs: waBinary.Attrs{"call-id": callID, "call-creator": creator, "request-state": "1"},
	})
}

// BuildRemoveUser asks the server to take one participant out of the group call.
func BuildRemoveUser(callID string, creator, removee types.JID, requestID string) waBinary.Node {
	return callWrap(types.NewJID(callID, "call"), &requestID, waBinary.Node{
		Tag:   "remove_user",
		Attrs: waBinary.Attrs{"call-id": callID, "call-creator": creator, "jid": removee},
	})
}
