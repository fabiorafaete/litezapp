package main

import (
	"bytes"
	"compress/gzip"
	"testing"

	"go.mau.fi/whatsmeow/proto/waAICommon"
	"go.mau.fi/whatsmeow/proto/waE2E"
	"go.mau.fi/whatsmeow/types/events"
)

func TestLitezappNormalizeBotMessageUnifiedResponseGzip(t *testing.T) {
	var buf bytes.Buffer
	gw := gzip.NewWriter(&buf)
	_, _ = gw.Write([]byte(`{"blocks":[{"text":"Olá! Como posso ajudar?"}]}`))
	_ = gw.Close()

	evt := &events.Message{
		Message: &waE2E.Message{
			RichResponseMessage: &waE2E.AIRichResponseMessage{
				UnifiedResponse: &waAICommon.AIRichResponseUnifiedResponse{
					GzipData: buf.Bytes(),
				},
			},
		},
	}
	litezappNormalizeBotMessage(evt)
	subs := evt.Message.GetRichResponseMessage().GetSubmessages()
	if len(subs) != 1 || subs[0].GetMessageText() != "Olá! Como posso ajudar?" {
		t.Fatalf("unexpected submessages: %+v", subs)
	}
}

func TestLitezappNormalizeBotMessagePreservesLinksAndEdits(t *testing.T) {
	payload := []byte(`{"blocks":[{"text":"Veja o site:"},{"title":"LiteZapp","url":"https://example.com/litezapp"}]}`)
	evt := &events.Message{
		Message: &waE2E.Message{
			ProtocolMessage: &waE2E.ProtocolMessage{
				EditedMessage: &waE2E.Message{
					RichResponseMessage: &waE2E.AIRichResponseMessage{
						UnifiedResponse: &waAICommon.AIRichResponseUnifiedResponse{
							Data: payload,
						},
					},
				},
			},
		},
	}
	litezappNormalizeBotMessage(evt)
	subs := evt.Message.GetProtocolMessage().GetEditedMessage().GetRichResponseMessage().GetSubmessages()
	want := "Veja o site:\nLiteZapp\nhttps://example.com/litezapp"
	if len(subs) != 1 || subs[0].GetMessageText() != want {
		t.Fatalf("got %q, want %q", subs[0].GetMessageText(), want)
	}
}
