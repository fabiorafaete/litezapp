package main

// LiteZapp: uma ligação de duas pessoas feita ou recebida aqui entra no registro de ligações do WhatsApp (coleção
// "regular"), no mesmo formato que o celular grava, para aparecer no celular e nos outros aparelhos, como faz o
// WhatsApp oficial. Só acrescenta: nunca apaga nem muda o que o celular gravou (whatsmeow RegistrarLigacao).

/*
#include <stdbool.h>
*/
import "C"

import (
	"context"
	"strings"
	"time"

	"go.mau.fi/whatsmeow"
	"go.mau.fi/whatsmeow/proto/waSyncAction"
)

// CallLogRegister grava a ligação em segundo plano. NULL = pedido aceito; o resultado vem no evento
// "calllog_registro" (detail "ok", "ok padrao" ou "erro: ..."). "ERR: ..." = nem chegou a pedir.
//
//export CallLogRegister
func CallLogRegister(id, callID, peer *C.char, inicio, duracao C.longlong, recebida, video C.bool,
	resultado *C.char) (ret *C.char) {
	defer conterPanico("CallLogRegister", &ret)
	uuid := C.GoString(id)
	wa, ok := lookupClientC(id)
	if !ok || wa == nil {
		return C.CString("ERR: client not found for the given uuid")
	}
	res, valido := waSyncAction.CallLogRecord_CallResult_value[strings.TrimSpace(C.GoString(resultado))]
	if !valido {
		return C.CString("ERR: resultado invalido")
	}
	l := whatsmeow.LigacaoDaqui{
		ID: strings.TrimSpace(C.GoString(callID)), Peer: strings.TrimSpace(C.GoString(peer)),
		Inicio: int64(inicio), Duracao: max(int64(duracao), 0), Recebida: bool(recebida), Video: bool(video),
		Result: waSyncAction.CallLogRecord_CallResult(res),
	}
	if l.ID == "" || l.Peer == "" || l.Inicio <= 0 {
		return C.CString("ERR: ligacao sem id, pessoa ou inicio")
	}
	go func() {
		defer conterPanico("CallLogRegister (envio)", nil)
		ctx, cancel := context.WithTimeout(wa.BackgroundEventCtx, 2*time.Minute)
		defer cancel()
		padrao, err := wa.RegistrarLigacao(ctx, l)
		detalhe := "ok"
		if err != nil {
			detalhe = "erro: " + err.Error()
		} else if padrao {
			detalhe = "ok padrao"
		}
		emitCallEvent(uuid, "calllog_registro", l.ID, "", l.Video, false, detalhe)
	}()
	return nil
}
