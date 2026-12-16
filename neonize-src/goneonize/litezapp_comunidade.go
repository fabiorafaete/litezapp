package main

// LiteZapp — comunidades: grupos da comunidade, entrar (ou pedir para entrar) num deles e sair da comunidade.
//
// LzGruposDaComunidade devolve texto simples (sem protobuf): um grupo por registro, separados por \x1e;
// campos separados por \x1f: jid, nome, 1 se é o grupo de avisos. Erro: "ERRO\x1f<mensagem>".
//
// LzEntrarGrupoComunidade manda o mesmo pedido do app oficial ao tocar num grupo da comunidade:
// <iq xmlns="w:g2" type="set" to="<comunidade>"><join_linked_group jid="<grupo>"/></iq>. Grupo aberto: entra.
// Grupo que exige aprovação: a resposta (ou o erro) traz o pedido de aprovação; aí o pedido vai ao grupo,
// <membership_approval_request parent_group_jid="<comunidade>"/>, e um admin decide. Devolve "entrou",
// "pedido" ou "ERRO\x1f<mensagem>"; o nó de resposta vai junto, depois de \x1f, para o log do LiteZapp.
//
// LzSairComunidade: <leave><linked_groups parent_group_jid="<comunidade>"/></leave> (sai da comunidade e de
// todos os grupos dela). Devolve "" ou o erro.

/*
   #include <stdlib.h>
*/
import "C"

import (
	"context"
	"strings"
	"time"

	"go.mau.fi/whatsmeow"
	waBinary "go.mau.fi/whatsmeow/binary"
	"go.mau.fi/whatsmeow/types"
)

func iqGrupoLz(cli *whatsmeow.Client, tipo string, para types.JID, conteudo waBinary.Node) (*waBinary.Node, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	return cli.DangerousInternals().SendIQ(ctx, whatsmeow.DangerousInfoQuery{
		Namespace: "w:g2",
		Type:      whatsmeow.DangerousInfoQueryType(tipo),
		To:        para,
		Content:   []waBinary.Node{conteudo},
	})
}

func limparCampoLz(s string) string {
	return strings.NewReplacer("\x1e", " ", "\x1f", " ").Replace(s)
}

//export LzGruposDaComunidade
func LzGruposDaComunidade(id *C.char, comunidade *C.char) *C.char {
	cli := getClient(id)
	if cli == nil {
		return C.CString("ERRO\x1fclient not found for the given uuid")
	}
	com, err := jidLz(C.GoString(comunidade))
	if err != nil || com.User == "" {
		return C.CString("ERRO\x1fcomunidade inválida")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	grupos, err := cli.GetSubGroups(ctx, com)
	if err != nil {
		return C.CString("ERRO\x1f" + limparCampoLz(err.Error()))
	}
	var regs []string
	for _, g := range grupos {
		if g == nil {
			continue
		}
		avisos := "0"
		if g.IsDefaultSubGroup {
			avisos = "1"
		}
		regs = append(regs, g.JID.String()+"\x1f"+limparCampoLz(g.Name)+"\x1f"+avisos)
	}
	return C.CString(strings.Join(regs, "\x1e"))
}

func pedeAprovacaoLz(n *waBinary.Node, err error) bool {
	if n != nil {
		if _, ok := n.GetOptionalChildByTag("membership_approval_request"); ok {
			return true
		}
	}
	if err != nil {
		s := strings.ToLower(err.Error())
		return strings.Contains(s, "approval") || strings.Contains(s, "403") || strings.Contains(s, "not-authorized")
	}
	return false
}

//export LzEntrarGrupoComunidade
func LzEntrarGrupoComunidade(id *C.char, comunidade *C.char, grupo *C.char) *C.char {
	cli := getClient(id)
	if cli == nil {
		return C.CString("ERRO\x1fclient not found for the given uuid")
	}
	com, err1 := jidLz(C.GoString(comunidade))
	gr, err2 := jidLz(C.GoString(grupo))
	if err1 != nil || err2 != nil || com.User == "" || gr.User == "" {
		return C.CString("ERRO\x1fcomunidade ou grupo inválido")
	}
	resp, err := iqGrupoLz(cli, "set", com, waBinary.Node{
		Tag:   "join_linked_group",
		Attrs: waBinary.Attrs{"jid": gr},
	})
	bruto := ""
	if resp != nil {
		bruto = limparCampoLz(resp.String())
	}
	if err == nil && !pedeAprovacaoLz(resp, nil) {
		return C.CString("entrou\x1f" + bruto)
	}
	if !pedeAprovacaoLz(resp, err) {
		return C.CString("ERRO\x1f" + limparCampoLz(err.Error()) + " " + bruto)
	}
	// O grupo exige aprovação de um admin: manda o pedido de participação.
	resp2, err := iqGrupoLz(cli, "set", gr, waBinary.Node{
		Tag:   "membership_approval_request",
		Attrs: waBinary.Attrs{"parent_group_jid": com},
	})
	if resp2 != nil {
		bruto += " | " + limparCampoLz(resp2.String())
	}
	if err != nil {
		return C.CString("ERRO\x1f" + limparCampoLz(err.Error()) + " " + bruto)
	}
	return C.CString("pedido\x1f" + bruto)
}

//export LzSairComunidade
func LzSairComunidade(id *C.char, comunidade *C.char) *C.char {
	cli := getClient(id)
	if cli == nil {
		return C.CString("client not found for the given uuid")
	}
	com, err := jidLz(C.GoString(comunidade))
	if err != nil || com.User == "" {
		return C.CString("comunidade inválida")
	}
	_, err = iqGrupoLz(cli, "set", types.GroupServerJID, waBinary.Node{
		Tag: "leave",
		Content: []waBinary.Node{{
			Tag:   "linked_groups",
			Attrs: waBinary.Attrs{"parent_group_jid": com},
		}},
	})
	if err != nil {
		return C.CString(err.Error())
	}
	return C.CString("")
}
