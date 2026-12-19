package main

import (
	"crypto/aes"
	"crypto/cipher"
	"testing"
	"time"

	"github.com/krypton-byte/neonize/defproto"
	"github.com/krypton-byte/neonize/utils"
	"go.mau.fi/whatsmeow/proto/waE2E"
	"go.mau.fi/whatsmeow/types"
	"go.mau.fi/whatsmeow/types/events"
	"google.golang.org/protobuf/proto"
	"google.golang.org/protobuf/types/known/wrapperspb"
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

func TestAvisoAgendada(t *testing.T) {
	bytes, err := proto.Marshal(avisoAgendadaLz(&events.LzAgendadaPublicada{RevealKeyID: "R1", Erro: "status X"}))
	if err != nil || string(bytes) != "\x0a\x0bR1\x1fstatus X" { // o mesmo texto do teste do lado Nim
		t.Fatalf("aviso errado: %q %v", bytes, err)
	}
}

func eventoTrancadoLz(t *testing.T, texto string) (evento, chave []byte) {
	t.Helper()
	msg, chave, err := mensagemAgendadaLz(texto, "rkid-1")
	if err != nil {
		t.Fatal(err)
	}
	evento, err = proto.Marshal(utils.EncodeEventTypesMessage(&events.Message{
		Info: types.MessageInfo{
			MessageSource: types.MessageSource{
				Chat:   types.NewJID("5511900000000", types.DefaultUserServer),
				Sender: types.NewJID("5511900000000", types.DefaultUserServer),
			},
			ID: "M1", PushName: "Ana", Timestamp: time.Unix(1000, 0),
		},
		Message: msg, RawMessage: msg,
	}))
	if err != nil {
		t.Fatal(err)
	}
	return evento, chave
}

func TestAbrirAgendadaRecebida(t *testing.T) {
	evento, chave := eventoTrancadoLz(t, "chegou na hora")
	aberto, err := abrirAgendadaLz(evento, chave, time.Unix(1800000000, 0))
	if err != nil {
		t.Fatal(err)
	}
	var m defproto.Message
	if err := proto.Unmarshal(aberto, &m); err != nil {
		t.Fatal(err)
	}
	if m.GetMessage().GetConversation() != "chegou na hora" || m.GetMessage().GetConditionalRevealMessage() != nil {
		t.Fatalf("mensagem errada: %v", m.GetMessage())
	}
	if m.GetInfo().GetID() != "M1" || m.GetInfo().GetPushname() != "Ana" || m.GetInfo().GetTimestamp() != 1800000000000 {
		t.Fatalf("dados errados: %v", m.GetInfo())
	}
	if len(m.GetMessage().GetMessageContextInfo().GetMessageSecret()) != 32 {
		t.Fatal("o segredo da mensagem se perdeu")
	}
}

func TestAbrirAgendadaRecusa(t *testing.T) {
	evento, chave := eventoTrancadoLz(t, "x")
	aberto, err := abrirAgendadaLz(evento, chave, time.Unix(1, 0))
	if err != nil {
		t.Fatal(err)
	}
	casos := []struct {
		nome          string
		evento, chave []byte
	}{
		{"chave de outra mensagem", evento, make([]byte, 32)},
		{"chave curta", evento, chave[:16]},
		{"mensagem que não é agendada", aberto, chave},
		{"evento inválido", []byte{0xff}, chave},
		{"evento vazio", nil, chave},
	}
	for _, c := range casos {
		t.Run(c.nome, func(t *testing.T) {
			if _, err := abrirAgendadaLz(c.evento, c.chave, time.Unix(1, 0)); err == nil {
				t.Fatal("deveria recusar")
			}
		})
	}
}

func TestAvisoRevelada(t *testing.T) {
	m := avisoReveladaLz(&events.LzAgendadaRevelada{RevealKeyID: "R1", RevealKey: []byte{1, 2, 3}, Quando: time.Unix(7, 0)})
	if got := m.(*wrapperspb.StringValue).GetValue(); got != "R1\x1fAQID\x1f7" {
		t.Fatalf("aviso errado: %q", got)
	}
}
