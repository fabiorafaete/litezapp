package meowcaller

// LiteZapp: identities in a group invite. The added person derives each participant's media
// SSRC and keys from the device IDs the invite names, so they must be LIDs.

import (
	"slices"

	"go.mau.fi/whatsmeow/types"
)

// ---- LiteZapp: invite identities on LID ----

// deviceOnLID names device by the LID user of account, keeping the device number, when device
// is the same account addressed by phone number (or carries no user). A device already on a
// LID is kept as is.
func deviceOnLID(device, account types.JID) types.JID {
	if account.IsEmpty() || account.Server != types.HiddenUserServer {
		return device
	}
	if !device.IsEmpty() && device.Server == types.HiddenUserServer {
		return device
	}
	out := types.JID{User: account.User, Server: types.HiddenUserServer}
	if !device.IsEmpty() {
		out.Device = device.Device
	}
	return out
}

// creatorOnLID names a direct call's creator by LID when it came by phone number: the caller
// of a received call is the peer, the caller of a placed call is this client.
func creatorOnLID(creator, peer, self types.JID, inbound bool) types.JID {
	if creator.IsEmpty() || creator.Server == types.HiddenUserServer {
		return creator
	}
	account := self
	if inbound {
		account = peer
	}
	if account.Server != types.HiddenUserServer {
		return creator
	}
	return account.ToNonAD()
}

// samePIDSet (LiteZapp) compares two PID lists as sets.
func samePIDSet(a, b []uint32) bool {
	x := slices.Compact(slices.Sorted(slices.Values(a)))
	y := slices.Compact(slices.Sorted(slices.Values(b)))
	return slices.Equal(x, y)
}
