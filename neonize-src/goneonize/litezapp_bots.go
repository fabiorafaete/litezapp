package main

import "C"
import (
	"bytes"
	"compress/gzip"
	"context"
	"encoding/json"
	"io"
	"strings"
	"time"

	"go.mau.fi/whatsmeow/appstate"
	"go.mau.fi/whatsmeow/proto/waAICommonDeprecated"
	"go.mau.fi/whatsmeow/proto/waE2E"
	"go.mau.fi/whatsmeow/types"
	"go.mau.fi/whatsmeow/types/events"
	"google.golang.org/protobuf/proto"
)

//export LzHasMuseSecret
func LzHasMuseSecret(id *C.char) C.int {
	client, ok := lookupClient(C.GoString(id))
	if !ok || client == nil || client.Store == nil || client.Store.ChatSettings == nil {
		return 0
	}
	rootID, err := client.Store.ChatSettings.GetWASARootSecretID(context.Background(), types.MuseJID)
	if err != nil || rootID == "" {
		return 0
	}
	return 1
}

//export LzPrepareMuse
func LzPrepareMuse(id *C.char) *C.char {
	client, ok := lookupClient(C.GoString(id))
	if !ok || client == nil || client.Store == nil || client.Store.ChatSettings == nil {
		return C.CString("client not available")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
	defer cancel()

	hasSecret := func() bool {
		rootID, err := client.Store.ChatSettings.GetWASARootSecretID(ctx, types.MuseJID)
		return err == nil && rootID != ""
	}
	if hasSecret() {
		return C.CString("")
	}

	for _, patch := range []appstate.WAPatchName{appstate.WAPatchRegularLow, appstate.WAPatchRegular} {
		_ = client.FetchAppState(ctx, patch, false, false)
		if hasSecret() {
			return C.CString("")
		}
	}

	// Send REQUEST_WELCOME_MESSAGE so the bot/primary device can initialize the session.
	welcomeMsg := &waE2E.Message{
		ProtocolMessage: &waE2E.ProtocolMessage{
			Type: waE2E.ProtocolMessage_REQUEST_WELCOME_MESSAGE.Enum(),
			RequestWelcomeMessageMetadata: &waE2E.RequestWelcomeMessageMetadata{
				LocalChatState: waE2E.RequestWelcomeMessageMetadata_EMPTY.Enum(),
				WelcomeTrigger: waE2E.RequestWelcomeMessageMetadata_CHAT_OPEN.Enum(),
			},
		},
	}
	_, _ = client.SendMessage(ctx, types.MuseJID, welcomeMsg)
	for i := 0; i < 4; i++ {
		if hasSecret() {
			return C.CString("")
		}
		time.Sleep(250 * time.Millisecond)
		_ = client.FetchAppState(ctx, appstate.WAPatchRegularLow, false, false)
	}
	if hasSecret() {
		return C.CString("")
	}
	return C.CString("no active WASA root secret")
}

var litezappUnifiedTextKeys = map[string]bool{
	"text": true, "markdown": true, "content": true, "body": true, "message": true,
	"title": true, "subtitle": true, "snippet": true, "description": true,
	"label": true, "display_text": true, "displaytext": true,
	"url": true, "link": true, "href": true, "uri": true,
	"tap_link_url": true, "taplinkurl": true, "source_url": true, "sourceurl": true,
}

func litezappCollectOrderedJSON(dec *json.Decoder, parentKey string, out *[]string, seen map[string]bool) error {
	tok, err := dec.Token()
	if err != nil {
		return err
	}
	switch t := tok.(type) {
	case json.Delim:
		if t == '{' {
			for dec.More() {
				kt, err := dec.Token()
				if err != nil {
					return err
				}
				key, _ := kt.(string)
				if err := litezappCollectOrderedJSON(dec, key, out, seen); err != nil {
					return err
				}
			}
			_, err = dec.Token() // '}'
			return err
		}
		if t == '[' {
			for dec.More() {
				if err := litezappCollectOrderedJSON(dec, parentKey, out, seen); err != nil {
					return err
				}
			}
			_, err = dec.Token() // ']'
			return err
		}
	case string:
		s := strings.TrimSpace(t)
		if s == "" {
			return nil
		}
		k := strings.ToLower(parentKey)
		isURL := strings.HasPrefix(s, "http://") || strings.HasPrefix(s, "https://")
		if (litezappUnifiedTextKeys[k] || isURL) && !seen[s] {
			seen[s] = true
			*out = append(*out, s)
		}
	}
	return nil
}

func litezappUnifiedResponseText(data, gzipData []byte) string {
	raw := data
	if len(raw) == 0 && len(gzipData) > 0 {
		r, err := gzip.NewReader(bytes.NewReader(gzipData))
		if err == nil {
			if b, err := io.ReadAll(r); err == nil {
				raw = b
			}
			_ = r.Close()
		}
	}
	if len(raw) == 0 {
		return ""
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	var parts []string
	seen := make(map[string]bool)
	if err := litezappCollectOrderedJSON(dec, "", &parts, seen); err == nil && len(parts) > 0 {
		return strings.Join(parts, "\n")
	}
	// Fallback if JSON was a map without matching keys
	return strings.TrimSpace(string(raw))
}

func litezappSubmessagesHaveText(subs []*waAICommonDeprecated.AIRichResponseSubMessage) bool {
	for _, s := range subs {
		if strings.TrimSpace(s.GetMessageText()) != "" || s.GetCodeMetadata() != nil || s.GetTableMetadata() != nil {
			return true
		}
	}
	return false
}

func litezappNormalizeRichMessage(msg *waE2E.Message) *waE2E.Message {
	if msg == nil {
		return nil
	}
	if inner := msg.GetBotTaskMessage().GetMessage(); inner != nil {
		msg = inner
	}
	rich := msg.GetRichResponseMessage()
	if rich == nil || litezappSubmessagesHaveText(rich.GetSubmessages()) {
		return msg
	}
	u := rich.GetUnifiedResponse()
	if u == nil {
		return msg
	}
	text := litezappUnifiedResponseText(u.GetData(), u.GetGzipData())
	if text == "" {
		return msg
	}
	subType := waAICommonDeprecated.AIRichResponseSubMessageType_AI_RICH_RESPONSE_TEXT
	rich.Submessages = append(rich.Submessages, &waAICommonDeprecated.AIRichResponseSubMessage{
		MessageType: &subType,
		MessageText: proto.String(text),
	})
	return msg
}

func litezappNormalizeBotMessage(v *events.Message) {
	if v == nil || v.Message == nil {
		return
	}
	v.Message = litezappNormalizeRichMessage(v.Message)
	if pm := v.Message.GetProtocolMessage(); pm != nil && pm.GetEditedMessage() != nil {
		pm.EditedMessage = litezappNormalizeRichMessage(pm.GetEditedMessage())
	}
	if em := v.Message.GetEditedMessage(); em != nil && em.GetMessage() != nil {
		em.Message = litezappNormalizeRichMessage(em.Message)
	}
}
