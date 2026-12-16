package main

import (
	"crypto/aes"
	"crypto/cipher"
	"testing"

	"go.mau.fi/whatsmeow/proto/waE2E"
	"google.golang.org/protobuf/proto"
)

func TestMensagemAgendadaAbreComAChave(t *testing.T) {
	msg, chave, err := mensagemAgendadaLz("oi, tudo bem?", "rkid-1")
	if err != nil {
		t.Fatal(err)
	}
	r := msg.GetConditionalRevealMessage()
	if r.GetRevealKeyID() != "rkid-1" || r.GetConditionalRevealMessageType() != waE2E.ConditionalRevealMessage_SCHEDULED_MESSAGE {
		t.Fatalf("cabeçalho errado: %v", r)
	}
	if len(chave) != 32 || len(r.GetEncIV()) != 12 {
		t.Fatalf("tamanhos errados: chave %d, iv %d", len(chave), len(r.GetEncIV()))
	}
	bloco, _ := aes.NewCipher(chave)
	gcm, _ := cipher.NewGCM(bloco)
	plano, err := gcm.Open(nil, r.GetEncIV(), r.GetEncPayload(), nil)
	if err != nil {
		t.Fatal(err)
	}
	var interna waE2E.Message
	if err := proto.Unmarshal(plano, &interna); err != nil {
		t.Fatal(err)
	}
	if interna.GetConversation() != "oi, tudo bem?" {
		t.Fatalf("texto errado: %q", interna.GetConversation())
	}
	if string(interna.GetMessageContextInfo().GetMessageSecret()) != string(msg.GetMessageContextInfo().GetMessageSecret()) {
		t.Fatal("o segredo de dentro e o de fora deveriam ser iguais")
	}
}

func TestNoMetaAgendada(t *testing.T) {
	nos := noMetaAgendadaLz("abc", 1800000000, []byte{1, 2})
	if nos[0].Attrs["st"] != "1800000000" || nos[0].Attrs["type"] != "scheduled_message" {
		t.Fatalf("meta errado: %v", nos[0].Attrs)
	}
	cancelar := noMetaAgendadaLz("abc", 0, nil)
	if _, tem := cancelar[0].Attrs["st"]; tem {
		t.Fatal("cancelar não leva hora")
	}
}
