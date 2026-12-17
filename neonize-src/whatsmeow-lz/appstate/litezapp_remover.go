package appstate

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"fmt"

	"go.mau.fi/whatsmeow/proto/waServerSync"
	"go.mau.fi/whatsmeow/proto/waSyncAction"
)

// TemItem (LiteZapp) diz se a coleção sincronizada aqui tem este índice, gravado com esta chave.
func (proc *Processor) TemItem(ctx context.Context, name WAPatchName, keyID []byte, index []string) (bool, error) {
	keys, err := proc.getAppStateKey(ctx, keyID)
	if err != nil {
		return false, err
	}
	indexBytes, err := json.Marshal(index)
	if err != nil {
		return false, err
	}
	mac, err := proc.Store.AppState.GetAppStateMutationMAC(ctx, string(name), concatAndHMAC(sha256.New, keys.Index, indexBytes))
	return mac != nil, err
}

// MontarRemocaoContato (LiteZapp) tira contatos da agenda do WhatsApp, como o WhatsApp Web faz ao excluir um
// contato. Só aceita o que existe na coleção (TemItem): um REMOVE sem registro estraga a conferência da agenda.
func MontarRemocaoContato(contatos []Mutation) PatchInfo {
	patch := PatchInfo{Type: WAPatchCriticalUnblockLow}
	for _, c := range contatos {
		patch.Mutations = append(patch.Mutations, MutationInfo{
			Index:     c.Index,
			Version:   2,
			Value:     &waSyncAction.SyncActionValue{ContactAction: &waSyncAction.ContactAction{}},
			Operation: waServerSync.SyncdMutation_REMOVE,
			KeyID:     c.KeyID,
		})
	}
	return patch
}

func (proc *Processor) mutationKey(ctx context.Context, m MutationInfo, latestID []byte, latest ExpandedAppStateKeys) ([]byte, ExpandedAppStateKeys, error) {
	if m.Operation != waServerSync.SyncdMutation_REMOVE || m.KeyID == nil {
		return latestID, latest, nil
	}
	keys, err := proc.getAppStateKey(ctx, m.KeyID)
	if err != nil {
		return nil, keys, fmt.Errorf("failed to get app state key %X of the record to remove: %w", m.KeyID, err)
	}
	return m.KeyID, keys, nil
}
