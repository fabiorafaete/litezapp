package main

import (
	"strings"
	"testing"
	"time"

	"github.com/purpshell/meowcaller"
	waBinary "go.mau.fi/whatsmeow/binary"
	"go.mau.fi/whatsmeow/types"
)

func TestTextoSalaEspera(t *testing.T) {
	s := meowcaller.WaitingRoomState{
		IsAdmin: true,
		Users: []meowcaller.WaitingRoomUser{
			{JID: types.NewJID("111", types.HiddenUserServer), PN: types.NewJID("5511999", types.DefaultUserServer), State: "waiting_room_joined"},
			{JID: types.NewJID("222", types.HiddenUserServer), State: "a,b;c"},
		},
	}
	got := textoSalaEspera("sem-sessao", s)
	want := "1,0;111@lid,5511999@s.whatsapp.net,waiting_room_joined,;222@lid,,a b c,"
	if got != want {
		t.Fatalf("textoSalaEspera = %q, want %q", got, want)
	}
	if got := textoSalaEspera("sem-sessao", meowcaller.WaitingRoomState{InWaitingRoom: true}); got != "0,1" {
		t.Fatalf("sala vazia = %q, want %q", got, "0,1")
	}
}

func TestRosterTextoMaoLevantada(t *testing.T) {
	s := meowcaller.GroupCallState{Participants: []meowcaller.GroupCallParticipant{
		{JID: types.NewJID("111", types.HiddenUserServer), State: "connected", HandRaised: true},
		{JID: types.NewJID("222", types.HiddenUserServer), State: "connected"},
	}}
	got := rosterTexto("sem-sessao", s)
	want := "111@lid,,connected,1,,0;222@lid,,connected,0,,0"
	if got != want {
		t.Fatalf("rosterTexto = %q, want %q", got, want)
	}
}

func TestTextoPreviaGrupo(t *testing.T) {
	g := &types.GroupInfo{
		JID:              types.NewJID("120363", types.GroupServer),
		OwnerPN:          types.NewJID("5511999", types.DefaultUserServer),
		ParticipantCount: 42,
		GroupCreated:     time.Unix(1700000000, 0),
	}
	g.Name = "Turma\x1fdo bairro"
	g.Topic = "Avisos"
	g.IsJoinApprovalRequired = true
	got := textoPreviaGrupo(g)
	want := strings.Join([]string{"120363@g.us", "Turma do bairro", "Avisos", "42", "", "5511999@s.whatsapp.net",
		"1", "0", "", "1700000000"}, "\x1f")
	if got != want {
		t.Fatalf("textoPreviaGrupo = %q, want %q", got, want)
	}
}

func TestTextoPreviaChamada(t *testing.T) {
	p := meowcaller.CallLinkPreview{Video: true, ApprovalRequired: true,
		Creator: types.NewJID("111", types.HiddenUserServer)}
	if got, want := textoPreviaChamada(p), "1\x1f1\x1f0\x1f111@lid\x1f"; got != want {
		t.Fatalf("textoPreviaChamada = %q, want %q", got, want)
	}
}

func TestLinkChamadaOficial(t *testing.T) {
	if got := urlLinkChamada("AbC123", false); got != "https://call.whatsapp.com/voice/AbC123" {
		t.Fatalf("voz = %q", got)
	}
	if got := urlLinkChamada("AbC123", true); got != "https://call.whatsapp.com/video/AbC123" {
		t.Fatalf("vídeo = %q", got)
	}
	for _, in := range []string{"https://call.whatsapp.com/voice/AbC123", "https://call.whatsapp.com/audio/AbC123/",
		" https://call.whatsapp.com/video/AbC123?x=1 ", "AbC123"} {
		if got := tokenLinkChamada(in); got != "AbC123" {
			t.Fatalf("tokenLinkChamada(%q) = %q", in, got)
		}
	}
}

func TestNomesDaChamada(t *testing.T) {
	nomesNaChamada.Delete("901@lid")
	nomesNaChamada.Delete("902@lid")
	no := &waBinary.Node{Tag: "call", Content: []waBinary.Node{{
		Tag: "waiting_room_update", Content: []waBinary.Node{
			{Tag: "user", Attrs: waBinary.Attrs{"jid": types.NewJID("901", types.HiddenUserServer), "name": " Ana,\n; Souza "}},
			{Tag: "participant", Attrs: waBinary.Attrs{"jid": "902:3@lid"}, Content: []waBinary.Node{{Tag: "push_name", Content: []byte("Beto")}}},
			{Tag: "participant", Attrs: waBinary.Attrs{"jid": "903@lid"}},
		},
	}}}
	guardarNomesDaChamada(no)
	if got := nomeProprioDe("sem-sessao", types.NewJID("901", types.HiddenUserServer)); got != "Ana Souza" {
		t.Fatalf("nome do atributo = %q", got)
	}
	if got := nomeProprioDe("sem-sessao", types.JID{}, types.NewJID("902", types.HiddenUserServer)); got != "Beto" {
		t.Fatalf("nome do nó filho = %q", got)
	}
	if got := nomeProprioDe("sem-sessao", types.NewJID("903", types.HiddenUserServer)); got != "" {
		t.Fatalf("sem nome = %q", got)
	}
	guardarNomesDaChamada(&waBinary.Node{Tag: "user", Attrs: waBinary.Attrs{"jid": "904@lid", "account_kind": "guest", "push_name": "Visitante"}})
	if !ehConvidado(types.NewJID("904", types.HiddenUserServer)) || ehConvidado(types.NewJID("901", types.HiddenUserServer)) {
		t.Fatal("convidado (account_kind=guest)")
	}
	if !ehEu("1@lid", "", "1@lid", "") || ehEu("", "", "1@lid", "") {
		t.Fatal("ehEu")
	}
}

func TestEcoDaMinhaMao(t *testing.T) {
	if ecoDaMinhaMao(0, true) || ecoDaMinhaMao(0, false) {
		t.Fatal("sem pedido daqui, vale o que o servidor diz")
	}
	if ecoDaMinhaMao(2, true) || ecoDaMinhaMao(1, false) {
		t.Fatal("a confirmação do pedido passa")
	}
	if !ecoDaMinhaMao(1, true) || !ecoDaMinhaMao(2, false) {
		t.Fatal("eco atrasado do estado anterior é ignorado")
	}
}

func TestRespostaModeracao(t *testing.T) {
	guardarPedidosModeracao("u", "CID", "111@lid", "remove", []string{"A1"})
	guardarPedidosModeracao("u", "CID", "111@lid", "mute", []string{"M1", "M2"})
	p, aceito, ok := respostaModeracao(&waBinary.Node{Tag: "ack", Attrs: waBinary.Attrs{"id": "A1", "class": "call", "type": "remove_user"}})
	if !ok || !aceito || p.acao != "remove" || p.quem != "111@lid" || p.callID != "CID" {
		t.Fatalf("ack aceito: %+v %v %v", p, aceito, ok)
	}
	if _, _, ok = respostaModeracao(&waBinary.Node{Tag: "ack", Attrs: waBinary.Attrs{"id": "A1"}}); ok {
		t.Fatal("o mesmo ack duas vezes")
	}
	_, aceito, ok = respostaModeracao(&waBinary.Node{Tag: "ack", Attrs: waBinary.Attrs{"id": "M2", "error": "403"}})
	if !ok || aceito {
		t.Fatal("erro no atributo")
	}
	_, aceito, ok = respostaModeracao(&waBinary.Node{Tag: "ack", Attrs: waBinary.Attrs{"id": "M1"},
		Content: []waBinary.Node{{Tag: "error", Attrs: waBinary.Attrs{"code": "403"}}}})
	if !ok || aceito {
		t.Fatal("erro num filho")
	}
	if _, _, ok = respostaModeracao(&waBinary.Node{Tag: "ack", Attrs: waBinary.Attrs{"id": "outro"}}); ok {
		t.Fatal("ack que não é nosso")
	}
}
