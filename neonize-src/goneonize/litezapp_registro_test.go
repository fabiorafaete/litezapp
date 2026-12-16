package main

import (
	"testing"

	"go.mau.fi/whatsmeow/proto/waSyncAction"
	"google.golang.org/protobuf/proto"
)

func TestTextoRegistro(t *testing.T) {
	igual := func(s string) string { return s }
	r := &waSyncAction.CallLogRecord{
		CallID: proto.String("C1"), StartTime: proto.Int64(1_765_000_000_000), Duration: proto.Int64(65),
		IsIncoming: proto.Bool(true), CallCreatorJID: proto.String("55@s.whatsapp.net"),
		CallResult: waSyncAction.CallLogRecord_CONNECTED.Enum(),
		Participants: []*waSyncAction.CallLogRecord_ParticipantInfo{
			{UserJID: proto.String("55@s.whatsapp.net")}, {UserJID: proto.String("66@s.whatsapp.net")}},
	}
	peer, detalhe, motivo := textoRegistro(r, "", igual)
	if motivo != "" || peer != "55@s.whatsapp.net" ||
		detalhe != "1765000000,65,1,CONNECTED,,55@s.whatsapp.net;55@s.whatsapp.net;66@s.whatsapp.net" {
		t.Fatalf("%q %q %q", motivo, peer, detalhe)
	}
	// O celular manda recebidas sem marcar "recebida" nem listar participantes: quem ligou basta.
	so := &waSyncAction.CallLogRecord{CallID: proto.String("C2"), StartTime: proto.Int64(1_765_000_000),
		CallCreatorJID: proto.String("55@s.whatsapp.net"), CallResult: waSyncAction.CallLogRecord_MISSED.Enum()}
	if peer, detalhe, motivo = textoRegistro(so, "", igual); motivo != "" || peer != "55@s.whatsapp.net" ||
		detalhe != "1765000000,0,1,MISSED,,55@s.whatsapp.net" {
		t.Fatalf("%q %q %q", motivo, peer, detalhe)
	}
	so.CallCreatorJID = nil
	if _, _, motivo = textoRegistro(so, "", igual); motivo != "sem pessoa: callID callResult startTime" {
		t.Fatal(motivo)
	}
	r.CallResult = waSyncAction.CallLogRecord_UPCOMING.Enum()
	if _, _, motivo = textoRegistro(r, "", igual); motivo != "agendada" {
		t.Fatal("ligação agendada não é registro: " + motivo)
	}
	// Grupo do WhatsApp: pelo índice ou pelo registro, ainda como "em andamento" e sem quem ligou na lista.
	r.CallResult, r.CallCreatorJID = waSyncAction.CallLogRecord_ONGOING.Enum(), proto.String("77@s.whatsapp.net")
	_, detalhe, motivo = textoRegistro(r, "1-2@g.us", igual)
	if motivo != "" || detalhe != "1765000000,65,1,ONGOING,1-2@g.us,77@s.whatsapp.net;55@s.whatsapp.net;66@s.whatsapp.net;77@s.whatsapp.net" {
		t.Fatalf("%q %q", motivo, detalhe)
	}
	// Duas pessoas com quem ligou num @lid sem telefone conhecido: continua de duas pessoas.
	r.Participants, r.CallCreatorJID = r.Participants[:1], proto.String("9@lid")
	if _, detalhe, _ = textoRegistro(r, "", igual); detalhe != "1765000000,65,1,ONGOING,,9@lid;55@s.whatsapp.net" {
		t.Fatalf("%q", detalhe)
	}
	if _, _, motivo = textoRegistro(&waSyncAction.CallLogRecord{}, "", igual); motivo != "sem id" {
		t.Fatal("registro vazio aceito")
	}
}
