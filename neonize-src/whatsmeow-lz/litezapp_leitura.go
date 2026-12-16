package whatsmeow

import (
	"context"
	"fmt"
	"time"

	"go.mau.fi/whatsmeow/appstate"
)

// LerAppState (LiteZapp) lê a cópia completa de uma coleção no servidor, com o mesmo pedido da sincronização do
// WhatsApp Web, sem mexer no que já está sincronizado. Com itens e erro juntos, a leitura foi parcial.
func (cli *Client) LerAppState(ctx context.Context, name appstate.WAPatchName) ([]appstate.Mutation, error) {
	cli.appStateSyncLock.Lock()
	defer cli.appStateSyncLock.Unlock()
	if until := cli.appStateBackoff[name]; time.Now().Before(until) {
		return nil, fmt.Errorf("%w: %s até %s", ErrAppStateRateLimited, name, until.Format(time.RFC3339))
	}
	var l appstate.Leitura
	var versao uint64
	for primeira, mais := true, true; mais; primeira = false {
		lista, err := cli.fetchAppStatePatches(ctx, name, versao, primeira)
		if err != nil {
			return nil, err
		}
		antes := versao
		if lista.Snapshot != nil {
			versao = lista.Snapshot.GetVersion().GetVersion()
		}
		for _, p := range lista.Patches {
			versao = p.GetVersion().GetVersion()
		}
		l.Aplicar(ctx, cli.appStateProc, lista)
		mais = lista.HasMorePatches && versao > antes
	}
	return l.Itens(), l.Erro
}
