package meowcaller

// LiteZapp: group key requests that arrive in a call ack.

import (
	"context"
	"go.mau.fi/whatsmeow/types"
)

// answerPendingAckRekey (LiteZapp) answers a rekey request that came in a call ACK
// before any remote device had a PID, once the committed roster is still at that
// transaction and now has a remote connected device. A newer transaction drops it:
// the server elects a distributor for each transaction.
func (e *engine) answerPendingAckRekey(callID string) {
	e.mu.Lock()
	m := e.calls[callID]
	if m == nil || m.ackRekeyTxID == 0 || m.groupUpdate == nil {
		e.mu.Unlock()
		return
	}
	txID := m.ackRekeyTxID
	if m.groupUpdate.TransactionID != txID {
		if m.groupUpdate.TransactionID > txID {
			m.ackRekeyTxID = 0
		}
		e.mu.Unlock()
		return
	}
	if len(groupRekeyRecipients(*m.groupUpdate, e.ownLID())) == 0 {
		e.mu.Unlock()
		return
	}
	m.ackRekeyTxID = 0
	e.mu.Unlock()
	e.c.log.Info().
		Str("call_id", callID).
		Uint32("transaction_id", txID).
		Msg("LiteZapp: answering group rekey requested in call ack")
	e.answerAckRekey(callID, txID)
}

// answerAckRekey (LiteZapp) runs the fan-out off the caller's goroutine: it waits on
// network round-trips, and the caller may be whatsmeow's node handler. Tests replace it.
func (e *engine) answerAckRekey(callID string, txID uint32) {
	if e.ackRekeyHook != nil {
		e.ackRekeyHook(callID, txID)
		return
	}
	go e.answerGroupRekey(context.Background(), callID, txID)
}

// ownLID (LiteZapp) is this session's LID, empty without a client (tests).
func (e *engine) ownLID() types.JID {
	if e.c == nil || e.c.wa == nil || e.c.wa.Store == nil {
		return e.testOwnLID
	}
	return e.c.wa.Store.GetLID()
}
