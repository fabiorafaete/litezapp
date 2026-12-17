package whatsmeow

import (
	"context"
	"errors"
	"fmt"
	"slices"

	"go.mau.fi/whatsmeow/appstate"
	"go.mau.fi/whatsmeow/types"
)

// ErrContatoNaoSincronizado: o contato está no servidor, mas a agenda sincronizada aqui ainda não o conhece.
var ErrContatoNaoSincronizado = errors.New("a agenda ainda não terminou de sincronizar")

// RemoverContato (LiteZapp) exclui da agenda do WhatsApp (servidor e aparelhos ligados) os registros destes JIDs,
// que são formas da mesma pessoa (número, número sem o nono dígito, LID). Sem nenhum registro, não há o que fazer.
func (cli *Client) RemoverContato(ctx context.Context, jids []types.JID) error {
	if cli == nil {
		return ErrClientIsNil
	}
	const colecao = appstate.WAPatchCriticalUnblockLow
	keyID, err := cli.Store.AppStateKeys.GetLatestAppStateSyncKeyID(ctx)
	if err != nil {
		return fmt.Errorf("failed to get latest app state key ID: %w", err)
	} else if keyID == nil {
		return ErrContatoNaoSincronizado
	}
	var alvos []appstate.Mutation
	for _, jid := range jids {
		m := appstate.Mutation{KeyID: keyID, Index: []string{appstate.IndexContact, jid.String()}}
		tem, err := cli.appStateProc.TemItem(ctx, colecao, m.KeyID, m.Index)
		if err != nil {
			return err
		} else if tem {
			alvos = append(alvos, m)
		}
	}
	if len(alvos) == 0 {
		// Gravado com uma chave antiga: o servidor diz qual.
		itens, err := cli.LerAppState(ctx, colecao)
		for _, m := range itens {
			if !contatoEntre(m.Index, jids) {
				continue
			}
			if tem, errItem := cli.appStateProc.TemItem(ctx, colecao, m.KeyID, m.Index); errItem != nil {
				return errItem
			} else if !tem {
				return ErrContatoNaoSincronizado
			}
			alvos = append(alvos, m)
		}
		if len(alvos) == 0 {
			return err
		}
	}
	return cli.SendAppState(ctx, appstate.MontarRemocaoContato(alvos))
}

func contatoEntre(index []string, jids []types.JID) bool {
	return len(index) == 2 && index[0] == appstate.IndexContact &&
		slices.ContainsFunc(jids, func(j types.JID) bool { return j.String() == index[1] })
}
