package events

import "time"

// LzAgendadaPublicada (LiteZapp): o servidor chegou à hora de uma mensagem que esta conta agendou.
// Erro vazio = publicada; senão, o motivo da recusa.
type LzAgendadaPublicada struct {
	RevealKeyID string
	Erro        string
}

// LzAgendadaRevelada (LiteZapp): a chave de uma mensagem que outra pessoa agendou para esta conta. A mensagem
// chegou antes, trancada (conditionalRevealMessage com o mesmo RevealKeyID); também pode chegar depois da chave.
type LzAgendadaRevelada struct {
	RevealKeyID string
	RevealKey   []byte
	Quando      time.Time
}
