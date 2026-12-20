package main

import (
	"testing"

	"github.com/krypton-byte/neonize/defproto"
	"go.mau.fi/whatsmeow"
	"go.mau.fi/whatsmeow/proto/waE2E"
	"go.mau.fi/whatsmeow/types"
	"google.golang.org/protobuf/proto"
)

func TestExpirationReachesEveryKindOfMessage(t *testing.T) {
	text := &waE2E.Message{Conversation: proto.String("hi")}
	setExpirationLz(text, 86400)
	if text.Conversation != nil || text.GetExtendedTextMessage().GetText() != "hi" ||
		text.GetExtendedTextMessage().GetContextInfo().GetExpiration() != 86400 {
		t.Fatalf("text: %v", text)
	}
	reply := &waE2E.Message{ImageMessage: &waE2E.ImageMessage{ContextInfo: &waE2E.ContextInfo{StanzaID: proto.String("A")}}}
	setExpirationLz(reply, 60)
	if reply.ImageMessage.ContextInfo.GetExpiration() != 60 || reply.ImageMessage.ContextInfo.GetStanzaID() != "A" {
		t.Fatalf("image: %v", reply)
	}
	document := &waE2E.Message{DocumentWithCaptionMessage: &waE2E.FutureProofMessage{
		Message: &waE2E.Message{DocumentMessage: &waE2E.DocumentMessage{}}}}
	setExpirationLz(document, 60)
	if document.DocumentWithCaptionMessage.Message.DocumentMessage.GetContextInfo().GetExpiration() != 60 {
		t.Fatalf("document: %v", document)
	}
	plain := &waE2E.Message{Conversation: proto.String("hi")}
	setExpirationLz(plain, 0)
	if plain.GetConversation() != "hi" {
		t.Fatal("a chat without disappearing messages keeps the message as it is")
	}
	reaction := &waE2E.Message{ReactionMessage: &waE2E.ReactionMessage{Text: proto.String("x")}}
	setExpirationLz(reaction, 60) // no contextInfo: must not fail
}

func TestEventWithoutARequiredFieldStillGoes(t *testing.T) {
	message := &defproto.NewsletterMessage{MessageServerID: proto.Int64(7)} // ViewsCount is required
	if _, err := proto.Marshal(message); err == nil {
		t.Fatal("expected the plain marshal to refuse it")
	}
	raw, err := marshalEventLz(nil, message)
	if err != nil || len(raw) == 0 {
		t.Fatalf("raw=%v err=%v", raw, err)
	}
}

func TestNewMediaAddressReplacesTheOldLink(t *testing.T) {
	image := &waE2E.ImageMessage{URL: proto.String("https://old"), DirectPath: proto.String("/old")}
	setMediaPathLz(image, "/new")
	if image.URL != nil || image.GetDirectPath() != "/new" {
		t.Fatalf("%v", image)
	}
}

func TestMediaInfoNeedsTheSenderInAGroup(t *testing.T) {
	own := types.NewJID("5511999990000", types.DefaultUserServer)
	own.Device = 7
	if mediaInfoLz("120363@g.us", "", "A", false, own) != nil {
		t.Fatal("a group message without its sender cannot be found by the phone")
	}
	info := mediaInfoLz("5511999990000@s.whatsapp.net", "", "A", true, own)
	if info == nil || info.IsGroup || !info.IsFromMe {
		t.Fatalf("%v", info)
	}
	mine := mediaInfoLz("120363@g.us", "", "A", true, own)
	if mine == nil || mine.Sender != own.ToNonAD() {
		t.Fatalf("my own message in a group: %v", mine)
	}
	if !mediaExpiredLz(whatsmeow.ErrMediaDownloadFailedWith403) {
		t.Fatal("403 is also how the server answers an old address")
	}
}
