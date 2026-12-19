package main

// LiteZapp — links do WhatsApp abertos dentro do programa: prévia do convite de grupo
// (chat.whatsapp.com/CODIGO), entrada no grupo e prévia do link de chamada (call.whatsapp.com/voice|video/TOKEN),
// para mostrar "Entrar no grupo" ou "Entrar na chamada" antes de entrar, como no WhatsApp.
//
// Devolvem texto com os campos separados por \x1f (o mesmo SEP_CAMPO do Nim) ou "ERR: ...".

/*
   #include <stdlib.h>
   #include <stdbool.h>
*/
import "C"

import (
	"context"
	"strconv"
	"strings"
	"time"

	meowcaller "github.com/purpshell/meowcaller"
	"go.mau.fi/whatsmeow/types"
)

const sepCampo = "\x1f"

var limparCampo = strings.NewReplacer(sepCampo, " ")

func jidTexto(j types.JID) string {
	if j.IsEmpty() {
		return ""
	}
	return j.ToNonAD().String()
}

// textoPreviaGrupo: jid, nome, descrição, membros, dono, telefone do dono, pede aprovação, é comunidade,
// comunidade a que pertence, criado em (unix).
func textoPreviaGrupo(g *types.GroupInfo) string {
	criado := ""
	if !g.GroupCreated.IsZero() {
		criado = strconv.FormatInt(g.GroupCreated.Unix(), 10)
	}
	membros := g.ParticipantCount
	if membros == 0 {
		membros = len(g.Participants)
	}
	return strings.Join([]string{
		jidTexto(g.JID), limparCampo.Replace(g.Name), limparCampo.Replace(g.Topic), strconv.Itoa(membros),
		jidTexto(g.OwnerJID), jidTexto(g.OwnerPN), boolFlag(g.IsJoinApprovalRequired), boolFlag(g.IsParent),
		jidTexto(g.LinkedParentJID), criado,
	}, sepCampo)
}

// textoPreviaChamada: vídeo, pede aprovação, você é o criador (host), criador, telefone do criador.
func textoPreviaChamada(p meowcaller.CallLinkPreview) string {
	return strings.Join([]string{
		boolFlag(p.Video), boolFlag(p.ApprovalRequired), boolFlag(p.IsAdmin),
		jidTexto(p.Creator), jidTexto(p.CreatorPhoneNumber),
	}, sepCampo)
}

// GroupLinkPreview: dados do grupo pelo código ou link do convite, sem entrar (textoPreviaGrupo).
//
//export GroupLinkPreview
func GroupLinkPreview(id *C.char, code *C.char) (ret *C.char) {
	defer conterPanico("GroupLinkPreview", &ret) // LiteZapp (C2)
	cli := clientFor(C.GoString(id))
	if cli == nil {
		return C.CString("ERR: cliente nao encontrado")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	info, err := cli.GetGroupInfoFromLink(ctx, strings.TrimSpace(C.GoString(code)))
	if err != nil {
		return C.CString("ERR: " + err.Error())
	}
	if info == nil {
		return C.CString("ERR: grupo nao encontrado")
	}
	return C.CString(textoPreviaGrupo(info))
}

// GroupLinkJoin entra no grupo pelo convite (ou, se o grupo pede aprovação, manda o pedido aos admins).
// Devolve o jid do grupo ou "ERR: ...".
//
//export GroupLinkJoin
func GroupLinkJoin(id *C.char, code *C.char) (ret *C.char) {
	defer conterPanico("GroupLinkJoin", &ret) // LiteZapp (C2)
	cli := clientFor(C.GoString(id))
	if cli == nil {
		return C.CString("ERR: cliente nao encontrado")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	jid, err := cli.JoinGroupWithLink(ctx, strings.TrimSpace(C.GoString(code)))
	if err != nil {
		return C.CString("ERR: " + err.Error())
	}
	return C.CString(jidTexto(jid))
}

// CallLinkPreview: quem criou o link de chamada, se é de vídeo e se pede aprovação, sem entrar
// (textoPreviaChamada). Não abre dispositivo de som.
//
//export CallLinkPreview
func CallLinkPreview(id *C.char, link *C.char, video C.bool) (ret *C.char) {
	defer conterPanico("CallLinkPreview", &ret) // LiteZapp (C2)
	cc := lookupCallClient(C.GoString(id))
	if cc == nil {
		return C.CString("ERR: modulo de chamada nao inicializado para esta sessao")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	p, err := cc.PreviewCallLink(ctx, tokenLinkChamada(C.GoString(link)), meowcaller.CallLinkOptions{Video: bool(video)})
	if err != nil {
		return C.CString("ERR: " + err.Error())
	}
	return C.CString(textoPreviaChamada(p))
}
