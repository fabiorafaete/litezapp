package main

// LiteZapp: sending with an id chosen by the program, and media asked again from the phone.
//
// SendMessage of Neonize makes a new id for each call, so a second try after a lost answer delivers the message twice.
// With the same id, the other side shows it only once.

/*
   #include <stdlib.h>
   #include <stdbool.h>
   #include "header/cstruct.h"
*/
import "C"

import (
	"context"
	"errors"
	"sync"
	"time"

	"github.com/krypton-byte/neonize/defproto"
	"github.com/krypton-byte/neonize/utils"
	"go.mau.fi/whatsmeow"
	"go.mau.fi/whatsmeow/proto/waE2E"
	"go.mau.fi/whatsmeow/proto/waMmsRetry"
	"go.mau.fi/whatsmeow/types"
	"go.mau.fi/whatsmeow/types/events"
	"google.golang.org/protobuf/proto"
	"google.golang.org/protobuf/reflect/protoreflect"
)

// setExpirationLz marks a message as disappearing after the seconds of its chat. Without this, the message stays
// forever on the phones of the others, and the official apps show that it does not follow the chat.
func setExpirationLz(message *waE2E.Message, seconds uint32) {
	if seconds == 0 {
		return
	}
	if message.Conversation != nil {
		message.ExtendedTextMessage = &waE2E.ExtendedTextMessage{Text: message.Conversation}
		message.Conversation = nil
	}
	if inner := message.GetDocumentWithCaptionMessage().GetMessage(); inner != nil {
		setExpirationLz(inner, seconds)
		return
	}
	message.ProtoReflect().Range(func(field protoreflect.FieldDescriptor, value protoreflect.Value) bool {
		if field.Kind() != protoreflect.MessageKind || field.IsList() || field.IsMap() {
			return true
		}
		contextField := field.Message().Fields().ByName("contextInfo")
		if contextField == nil || contextField.Kind() != protoreflect.MessageKind {
			return true
		}
		info, ok := value.Message().Mutable(contextField).Message().Interface().(*waE2E.ContextInfo)
		if ok {
			info.Expiration = proto.Uint32(seconds)
		}
		return true
	})
}

// LzSendMessage is SendMessage with the id of the message ("" = a new one) and the seconds of the disappearing
// messages of the chat (0 = off).
//
//export LzSendMessage
func LzSendMessage(id *C.char, jidByte *C.uchar, jidSize C.int, messageByte *C.uchar, messageSize C.int, messageID *C.char, expiration C.uint) *C.struct_BytesReturn {
	result := defproto.SendMessageReturnFunction{}
	fail := func(text string) *C.struct_BytesReturn {
		result.Error = proto.String(text)
		return ProtoReturnV3(&result)
	}
	client := getClient(id)
	if client == nil {
		return fail("client not found for the given uuid")
	}
	var jid defproto.JID
	if err := proto.Unmarshal(getByteByAddr(jidByte, jidSize), &jid); err != nil {
		return fail(err.Error())
	}
	var message waE2E.Message
	if err := proto.Unmarshal(getByteByAddr(messageByte, messageSize), &message); err != nil {
		return fail(err.Error())
	}
	setExpirationLz(&message, uint32(expiration))
	to := utils.DecodeJidProto(&jid)
	extra := whatsmeow.SendRequestExtra{ID: types.MessageID(C.GoString(messageID))}
	extra.AdditionalNodes = GenerateWABinary(context.Background(), to, &message)
	response, err := client.SendMessage(context.Background(), to, &message, extra)
	if err != nil {
		return fail(err.Error())
	}
	result.SendResponse = utils.EncodeSendResponse(response)
	return ProtoReturnV3(&result)
}

// --- Media the server no longer has: the phone sends it again, when it still has the file. ---

const mediaRetryWaitLz = 40 * time.Second

var mediaRetriesLz sync.Map // id of the message -> chan *events.MediaRetry

func mediaRetryArrivedLz(event *events.MediaRetry) {
	if waiting, ok := mediaRetriesLz.Load(string(event.MessageID)); ok {
		select {
		case waiting.(chan *events.MediaRetry) <- event:
		default:
		}
	}
}

func mediaExpiredLz(err error) bool {
	return errors.Is(err, whatsmeow.ErrMediaDownloadFailedWith403) ||
		errors.Is(err, whatsmeow.ErrMediaDownloadFailedWith404) ||
		errors.Is(err, whatsmeow.ErrMediaDownloadFailedWith410)
}

// pathFromRetryLz reads the answer of the phone: where the file is now.
func pathFromRetryLz(event *events.MediaRetry, mediaKey []byte) (string, error) {
	data, err := whatsmeow.DecryptMediaRetryNotification(event, mediaKey)
	if err != nil {
		return "", err
	}
	if data.GetResult() != waMmsRetry.MediaRetryNotification_SUCCESS || data.GetDirectPath() == "" {
		return "", errors.New("the phone does not have the media either: " + data.GetResult().String())
	}
	return data.GetDirectPath(), nil
}

func askPhoneForMediaLz(ctx context.Context, client *whatsmeow.Client, info *types.MessageInfo, mediaKey []byte) (string, error) {
	answer := make(chan *events.MediaRetry, 1)
	mediaRetriesLz.Store(string(info.ID), answer)
	defer mediaRetriesLz.Delete(string(info.ID))
	if err := client.SendMediaRetryReceipt(ctx, info, mediaKey); err != nil {
		return "", err
	}
	select {
	case event := <-answer:
		return pathFromRetryLz(event, mediaKey)
	case <-ctx.Done():
		return "", ctx.Err()
	case <-time.After(mediaRetryWaitLz):
		return "", errors.New("the phone did not answer about the media")
	}
}

// setMediaPathLz changes the address, and drops the old link, which would be used first.
func setMediaPathLz(media whatsmeow.DownloadableMessage, path string) {
	message, ok := media.(proto.Message)
	if !ok {
		return
	}
	fields := message.ProtoReflect().Descriptor().Fields()
	if field := fields.ByName("directPath"); field != nil {
		message.ProtoReflect().Set(field, protoreflect.ValueOfString(path))
	}
	for _, name := range []protoreflect.Name{"URL", "url"} {
		if field := fields.ByName(name); field != nil {
			message.ProtoReflect().Clear(field)
		}
	}
}

// mediaInfoLz: where the message is, for the phone to find it. own is the account itself, the sender of its messages.
func mediaInfoLz(chat, sender, messageID string, fromMe bool, own types.JID) *types.MessageInfo {
	chatJID, err := types.ParseJID(chat)
	if err != nil || chatJID.User == "" || messageID == "" {
		return nil
	}
	info := &types.MessageInfo{ID: types.MessageID(messageID)}
	info.Chat = chatJID
	info.IsFromMe = fromMe
	info.IsGroup = chatJID.Server == types.GroupServer
	if sender != "" {
		info.Sender, _ = types.ParseJID(sender)
	} else if fromMe {
		info.Sender = own.ToNonAD()
	}
	if info.IsGroup && info.Sender.IsEmpty() {
		return nil
	}
	return info
}

// ownJIDLz is the account of a client, empty when it is not connected to one.
func ownJIDLz(id *C.char) types.JID {
	client := getClient(id)
	if client == nil || client.Store == nil || client.Store.ID == nil {
		return types.EmptyJID
	}
	return *client.Store.ID
}

// marshalEventLz writes an event even when a required field is missing: the rest of it is still worth having.
func marshalEventLz(buffer []byte, message proto.Message) ([]byte, error) {
	return proto.MarshalOptions{AllowPartial: true}.MarshalAppend(buffer, message)
}
