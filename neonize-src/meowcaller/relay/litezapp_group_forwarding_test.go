package relay

// LiteZapp: header of an unknown group forwarding subtype.

import (
	"bytes"
	"encoding/hex"
	"testing"
)

func TestUnwrapGroupForwardingPacketOtherSubtype(t *testing.T) {
	// LiteZapp: subtype 5 -> 14-byte header, then an RTP v2 packet.
	inner, _ := hex.DecodeString("90780001000331808cd481d5")
	packet := append([]byte{0x09, 0x05}, make([]byte, 12)...)
	packet = append(packet, inner...)
	got, wrapped, valid := UnwrapGroupForwardingPacket(packet)
	if !wrapped || !valid || !bytes.Equal(got, inner) {
		t.Fatalf("subtype 5 = (%x, %v, %v), want the inner RTP", got, wrapped, valid)
	}
	bad := append([]byte{0x09, 0x05}, make([]byte, 24)...)
	if _, _, valid := UnwrapGroupForwardingPacket(bad); valid {
		t.Fatal("a header that does not land on RTP must be rejected")
	}
}
