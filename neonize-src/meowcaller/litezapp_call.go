package meowcaller

// LiteZapp: what Call offers to the app beyond upstream. The fields stay in livecall.go.

import (
	"github.com/rs/zerolog"
	"go.mau.fi/whatsmeow/types"
)

// SetSendWhileMuted (LiteZapp) makes the send loop keep pulling the Player while muted.
// Only for a source that silences the microphone itself (the mute_v2 announcement is
// unchanged). Off by default: muted calls send silence, as upstream.
func (c *Call) SetSendWhileMuted(on bool) {
	c.mu.Lock()
	c.sendWhileMuted = on
	c.mu.Unlock()
}

// sendsPlayerAudio reports whether the send loop should use the Player's frame now.
func (c *Call) sendsPlayerAudio() bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	return !c.localMuted || c.sendWhileMuted
}

// OnParticipantMute (LiteZapp) registers a listener for each received mute_v2 with the
// sender (non-AD JID, empty if absent). OnMuteState keeps firing as before.
func (c *Call) OnParticipantMute(fn func(from types.JID, muted bool)) {
	c.mu.Lock()
	c.onParticipantMute = fn
	c.mu.Unlock()
}

func (c *Call) onParticipantMuteFn() func(types.JID, bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.onParticipantMute
}

// OnUnsupportedCodec (LiteZapp, QL1) registers a listener fired once when voip_settings
// negotiates an audio codec other than MLow (use_mlow_codec_v1=false). Replays if already seen.
func (c *Call) OnUnsupportedCodec(fn func(codec string)) {
	c.mu.Lock()
	c.onUnsupportedCodec = fn
	var codec string
	if fn != nil && c.unsupportedCodec != "" && !c.codecWarned {
		c.codecWarned = true
		codec = c.unsupportedCodec
	}
	c.mu.Unlock()
	if codec != "" {
		c.enqueueNotification(func() { fn(codec) })
	}
}

func (c *Call) markUnsupportedCodec(codec string) {
	if c == nil || codec == "" {
		return
	}
	c.mu.Lock()
	c.unsupportedCodec = codec
	var fn func(string)
	if !c.codecWarned && c.onUnsupportedCodec != nil {
		c.codecWarned = true
		fn = c.onUnsupportedCodec
	}
	c.mu.Unlock()
	if fn != nil {
		c.enqueueNotification(func() { fn(codec) })
	}
}

// callFailure starts the log line of a failure that leaves a call without audio: an error while the
// call is up, a warning once it has ended (a key that arrives just after hanging up is normal).
func (e *engine) callFailure(callID string) *zerolog.Event {
	if e.lookup(callID) == nil {
		return e.c.log.Warn()
	}
	return e.c.log.Error()
}
