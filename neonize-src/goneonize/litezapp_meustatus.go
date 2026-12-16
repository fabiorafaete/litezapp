package main

// LiteZapp — Status próprios e curtida de Status, como no app oficial.
//
// LzEnviarStatus publica (texto, foto, vídeo, voz) ou apaga (revoke) um Status por status@broadcast,
// cifrado só para a lista de privacidade escolhida no LiteZapp (vazia = a privacidade do servidor).
//
// A curtida é uma ReactionMessage cuja chave aponta para o próprio Status (remoteJid = status@broadcast,
// participant = autor, id = id do Status), enviada por status@broadcast e cifrada só para o autor (e os meus
// aparelhos): o autor a vê na lista de quem viu o Status, e nada aparece na conversa particular.
// Emoji vazio tira a curtida. O envio restrito usa SendRequestExtra.BroadcastRecipients (whatsmeow-lz).

/*
   #include <stdlib.h>
   #include <stdbool.h>
   #include <stdint.h>
*/
import "C"

import (
	"context"
	"encoding/json"
	"strings"
	"time"
	"unsafe"

	"go.mau.fi/whatsmeow"
	"go.mau.fi/whatsmeow/proto/waCommon"
	"go.mau.fi/whatsmeow/proto/waE2E"
	"go.mau.fi/whatsmeow/types"
	"google.golang.org/protobuf/proto"
)

// jidLz converte o JID que o LiteZapp usa ("...@c.us") para o do whatsmeow, sem aparelho.
func jidLz(s string) (types.JID, error) {
	j, err := types.ParseJID(strings.TrimSpace(s))
	if err != nil {
		return j, err
	}
	j = j.ToNonAD()
	if j.Server == "c.us" {
		j.Server = types.DefaultUserServer
	}
	return j, nil
}

type retStatusLz struct {
	ID   string `json:"id,omitempty"`
	T    int64  `json:"t,omitempty"`
	Erro string `json:"erro,omitempty"`
}

func jsonStatusLz(r retStatusLz) *C.char {
	b, _ := json.Marshal(r)
	return C.CString(string(b))
}

// LzEnviarStatus envia a mensagem (waE2E.Message serializada) para status@broadcast. `destinatarios` é a
// lista "jid,jid,..." de quem pode ver; vazia = a lista de privacidade do Status no servidor.
// Devolve JSON {"id","t"} ou {"erro"} (quem chama libera a string).
//
//export LzEnviarStatus
func LzEnviarStatus(id *C.char, msgBuf *C.uchar, size C.int, destinatarios *C.char) *C.char {
	cli := getClient(id)
	if cli == nil {
		return jsonStatusLz(retStatusLz{Erro: "client not found for the given uuid"})
	}
	var msg waE2E.Message
	if err := proto.Unmarshal(C.GoBytes(unsafe.Pointer(msgBuf), size), &msg); err != nil {
		return jsonStatusLz(retStatusLz{Erro: "mensagem inválida: " + err.Error()})
	}
	var dest []types.JID
	for _, s := range strings.Split(C.GoString(destinatarios), ",") {
		if strings.TrimSpace(s) == "" {
			continue
		}
		j, err := jidLz(s)
		if err != nil || j.User == "" {
			continue
		}
		dest = append(dest, j)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Minute)
	defer cancel()
	resp, err := cli.SendMessage(ctx, types.StatusBroadcastJID, &msg, whatsmeow.SendRequestExtra{
		BroadcastRecipients: dest,
	})
	if err != nil {
		return jsonStatusLz(retStatusLz{Erro: err.Error()})
	}
	return jsonStatusLz(retStatusLz{ID: resp.ID, T: resp.Timestamp.Unix()})
}

// LzReagirStatus envia (ou tira, com emoji vazio) a reação ao Status `statusID` do `autor`.
// Devolve "" quando deu certo, senão a mensagem de erro (quem chama libera a string).
//
//export LzReagirStatus
func LzReagirStatus(id *C.char, autor *C.char, statusID *C.char, emoji *C.char) *C.char {
	cli := getClient(id)
	if cli == nil {
		return C.CString("client not found for the given uuid")
	}
	autorJID, err := jidLz(C.GoString(autor))
	if err != nil {
		return C.CString("autor inválido: " + err.Error())
	}
	sid := C.GoString(statusID)
	if sid == "" || autorJID.User == "" {
		return C.CString("status ou autor vazio")
	}
	msg := &waE2E.Message{
		ReactionMessage: &waE2E.ReactionMessage{
			Key: &waCommon.MessageKey{
				RemoteJID:   proto.String(types.StatusBroadcastJID.String()),
				FromMe:      proto.Bool(false),
				ID:          proto.String(sid),
				Participant: proto.String(autorJID.String()),
			},
			Text:              proto.String(C.GoString(emoji)),
			SenderTimestampMS: proto.Int64(time.Now().UnixMilli()),
		},
	}
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	_, err = cli.SendMessage(ctx, types.StatusBroadcastJID, msg, whatsmeow.SendRequestExtra{
		BroadcastRecipients: []types.JID{autorJID},
	})
	if err != nil {
		return C.CString(err.Error()) // o LiteZapp registra a falha no log dele
	}
	return C.CString("")
}
