package appstate

import (
	"context"
	"errors"

	"go.mau.fi/whatsmeow/proto/waServerSync"
)

// Leitura (LiteZapp) decifra uma coleção inteira sem gravar versão nem MACs: a sincronização normal não percebe.
// O MAC de cada item é conferido; o que não decifra é pulado e o primeiro erro fica em Erro.
type Leitura struct {
	itens map[string]Mutation
	ordem []string
	Erro  error
}

// Aplicar soma um lote do servidor, na ordem recebida.
func (l *Leitura) Aplicar(ctx context.Context, proc *Processor, lista *PatchList) {
	if l.itens == nil {
		l.itens = map[string]Mutation{}
	}
	for i, rec := range lista.Snapshot.GetRecords() {
		l.item(ctx, proc, i, &waServerSync.SyncdMutation{Operation: waServerSync.SyncdMutation_SET.Enum(), Record: rec})
	}
	for _, p := range lista.Patches {
		for i, m := range p.GetMutations() {
			l.item(ctx, proc, i, m)
		}
	}
}

func (l *Leitura) item(ctx context.Context, proc *Processor, i int, m *waServerSync.SyncdMutation) {
	if len(m.GetRecord().GetValue().GetBlob()) < 48 { // IV (16) + MAC (32)
		l.falhou(errors.New("item da sincronização incompleto"))
		return
	}
	indexMAC, _, index, acao, _, err := proc.decodeMutation(ctx, m, i, true)
	if err != nil {
		l.falhou(err)
		return
	}
	k := string(indexMAC)
	if m.GetOperation() == waServerSync.SyncdMutation_REMOVE {
		delete(l.itens, k)
		return
	}
	if _, ja := l.itens[k]; !ja {
		l.ordem = append(l.ordem, k)
	}
	l.itens[k] = Mutation{KeyID: m.GetRecord().GetKeyID().GetID(), Operation: m.GetOperation(), Action: acao.GetValue(),
		Version: acao.GetVersion(), Index: index}
}

func (l *Leitura) falhou(err error) {
	if l.Erro == nil {
		l.Erro = err
	}
}

// Itens devolve o que vale agora na coleção.
func (l *Leitura) Itens() []Mutation {
	out := make([]Mutation, 0, len(l.itens))
	for _, k := range l.ordem {
		if m, ok := l.itens[k]; ok {
			out = append(out, m)
			delete(l.itens, k)
		}
	}
	return out
}
