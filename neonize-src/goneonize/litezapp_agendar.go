package main

// LiteZapp — mensagem agendada pelo servidor do WhatsApp (o mesmo jeito do app oficial e do WinZapp).
//
// A mensagem vai na hora, trancada: o texto é cifrado (AES-GCM, chave aleatória de 32 bytes, IV de 12, sem
// dados extras) e enviado como conditionalRevealMessage (SCHEDULED_MESSAGE) com um revealKeyID (UUID). O nó
// <meta type="scheduled_message" st="hora unix"><key rkid="...">chave</key></meta> vai junto: o servidor
// guarda a chave e libera a mensagem na hora marcada, mesmo com o PC desligado.
// Cancelar = protocolMessage MESSAGE_UNSCHEDULE sobre o id original, com edit="7" (ver getEditAttribute no
// whatsmeow-lz) e <meta type="scheduled_message"><key rkid="..."/></meta>, sem a chave.
// Regras do próprio WhatsApp: de 10 minutos a 14 dias à frente, no máximo 30 pendentes por conversa.

/*
   #include <stdlib.h>
*/
import "C"

import (
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"fmt"
	"strconv"
	"strings"
	"time"

	"github.com/google/uuid"
	"go.mau.fi/whatsmeow"
	waBinary "go.mau.fi/whatsmeow/binary"
	"go.mau.fi/whatsmeow/proto/waCommon"
	"go.mau.fi/whatsmeow/proto/waE2E"
	"google.golang.org/protobuf/proto"
)

const (
	agendarMinimoLz = 10 * time.Minute
	agendarMaximoLz = 14 * 24 * time.Hour
)

func aleatorioLz(n int) ([]byte, error) {
	b := make([]byte, n)
	_, err := rand.Read(b)
	return b, err
}

// mensagemAgendadaLz monta a mensagem trancada; devolve a mensagem e a chave que vai para o servidor.
func mensagemAgendadaLz(texto, rkid string) (*waE2E.Message, []byte, error) {
	segredo, err := aleatorioLz(32)
	if err != nil {
		return nil, nil, err
	}
	interna := &waE2E.Message{
		Conversation:       proto.String(texto),
		MessageContextInfo: &waE2E.MessageContextInfo{MessageSecret: segredo},
	}
	plano, err := proto.Marshal(interna)
	if err != nil {
		return nil, nil, err
	}
	chave, err := aleatorioLz(32)
	if err != nil {
		return nil, nil, err
	}
	iv, err := aleatorioLz(12)
	if err != nil {
		return nil, nil, err
	}
	bloco, err := aes.NewCipher(chave)
	if err != nil {
		return nil, nil, err
	}
	gcm, err := cipher.NewGCM(bloco)
	if err != nil {
		return nil, nil, err
	}
	tipo := waE2E.ConditionalRevealMessage_SCHEDULED_MESSAGE
	return &waE2E.Message{
		MessageContextInfo: &waE2E.MessageContextInfo{MessageSecret: segredo},
		ConditionalRevealMessage: &waE2E.ConditionalRevealMessage{
			EncPayload:                   gcm.Seal(nil, iv, plano, nil),
			EncIV:                        iv,
			ConditionalRevealMessageType: &tipo,
			RevealKeyID:                  proto.String(rkid),
		},
	}, chave, nil
}

func noMetaAgendadaLz(rkid string, quando int64, chave []byte) []waBinary.Node {
	meta := waBinary.Attrs{"type": "scheduled_message"}
	key := waBinary.Node{Tag: "key", Attrs: waBinary.Attrs{"rkid": rkid}}
	if chave != nil {
		meta["st"] = strconv.FormatInt(quando, 10)
		key.Content = chave
	}
	return []waBinary.Node{{Tag: "meta", Attrs: meta, Content: []waBinary.Node{key}}}
}

// LzAgendarMensagem agenda um texto para a hora unix `quando`.
// Devolve "OK\x1f<id da mensagem>\x1f<rkid>" ou "ERR: motivo".
//
//export LzAgendarMensagem
func LzAgendarMensagem(id *C.char, chat *C.char, texto *C.char, quando C.longlong) (ret *C.char) {
	defer func() {
		if r := recover(); r != nil {
			ret = C.CString(fmt.Sprintf("ERR: falha interna na DLL (LzAgendarMensagem: %v)", r))
		}
	}()
	cli := getClient(id)
	if cli == nil {
		return C.CString("ERR: client not found for the given uuid")
	}
	para, err := jidLz(C.GoString(chat))
	if err != nil || para.User == "" {
		return C.CString("ERR: conversa inválida")
	}
	msgTexto := C.GoString(texto)
	if strings.TrimSpace(msgTexto) == "" {
		return C.CString("ERR: mensagem vazia")
	}
	hora := time.Unix(int64(quando), 0)
	falta := time.Until(hora)
	if falta < agendarMinimoLz-time.Minute || falta > agendarMaximoLz {
		return C.CString("ERR: fora do prazo (de 10 minutos a 14 dias)")
	}
	rkid := uuid.NewString()
	msg, chave, err := mensagemAgendadaLz(msgTexto, rkid)
	if err != nil {
		return C.CString("ERR: " + err.Error())
	}
	nos := noMetaAgendadaLz(rkid, int64(quando), chave)
	resp, err := cli.SendMessage(context.Background(), para, msg, whatsmeow.SendRequestExtra{AdditionalNodes: &nos})
	if err != nil {
		return C.CString("ERR: " + err.Error())
	}
	return C.CString("OK\x1f" + resp.ID + "\x1f" + rkid)
}

// LzDesagendarMensagem cancela no servidor a mensagem agendada `msgID` (com o seu `rkid`).
// Devolve "" se deu certo ou "ERR: motivo".
//
//export LzDesagendarMensagem
func LzDesagendarMensagem(id *C.char, chat *C.char, msgID *C.char, rkid *C.char) (ret *C.char) {
	defer func() {
		if r := recover(); r != nil {
			ret = C.CString(fmt.Sprintf("ERR: falha interna na DLL (LzDesagendarMensagem: %v)", r))
		}
	}()
	cli := getClient(id)
	if cli == nil {
		return C.CString("ERR: client not found for the given uuid")
	}
	para, err := jidLz(C.GoString(chat))
	if err != nil || para.User == "" {
		return C.CString("ERR: conversa inválida")
	}
	idMsg := strings.TrimSpace(C.GoString(msgID))
	chaveID := strings.TrimSpace(C.GoString(rkid))
	if idMsg == "" || chaveID == "" {
		return C.CString("ERR: mensagem agendada inválida")
	}
	tipo := waE2E.ProtocolMessage_MESSAGE_UNSCHEDULE
	msg := &waE2E.Message{ProtocolMessage: &waE2E.ProtocolMessage{
		Key: &waCommon.MessageKey{
			RemoteJID: proto.String(para.String()),
			FromMe:    proto.Bool(true),
			ID:        proto.String(idMsg),
		},
		Type: &tipo,
	}}
	nos := noMetaAgendadaLz(chaveID, 0, nil)
	if _, err := cli.SendMessage(context.Background(), para, msg, whatsmeow.SendRequestExtra{AdditionalNodes: &nos}); err != nil {
		return C.CString("ERR: " + err.Error())
	}
	return C.CString("")
}
