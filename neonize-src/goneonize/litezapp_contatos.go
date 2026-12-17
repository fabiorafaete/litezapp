package main

// LiteZapp: exclusão de contato da agenda do WhatsApp (o SendAppState do Neonize só grava e altera).

import "C"

import (
	"context"
	"strings"
	"time"

	"go.mau.fi/whatsmeow/types"
)

// RemoverContato exclui o contato no servidor. jids: formas da mesma pessoa, separadas por vírgula.
// Devolve nil se deu certo (ou se já não existia); senão, o erro.
//
//export RemoverContato
func RemoverContato(id, jids *C.char) *C.char {
	client, ok := lookupClientC(id)
	if !ok || client == nil {
		return C.CString("client not found for the given uuid")
	}
	var lista []types.JID
	for _, s := range strings.Split(C.GoString(jids), ",") {
		if s == "" {
			continue
		}
		jid, err := types.ParseJID(s)
		if err != nil {
			return C.CString(err.Error())
		}
		lista = append(lista, jid.ToNonAD())
	}
	if len(lista) == 0 {
		return C.CString("nenhum contato informado")
	}
	ctx, cancelar := context.WithTimeout(context.Background(), 40*time.Second)
	defer cancelar()
	if err := client.RemoverContato(ctx, lista); err != nil {
		return C.CString(err.Error())
	}
	return nil
}
