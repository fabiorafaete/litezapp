package appstate

import (
	"bytes"
	"context"
	"errors"
	"fmt"

	"go.mau.fi/whatsmeow/proto/waServerSync"
)

// verifySnapshot (LiteZapp) checks the sum of a whole collection and returns the records that count.
//
// The name of a record is hashed with the key of the day. After the key changes, the server may keep the old and the
// new record of the same chat side by side: adding up both gives a sum that nobody signed. When the plain sum fails,
// this adds up one record per name. Nothing is accepted without the signature of the collection.
func (proc *Processor) verifySnapshot(
	ctx context.Context,
	name WAPatchName,
	ss *waServerSync.SyncdSnapshot,
	state HashState,
	records []*waServerSync.SyncdMutation,
) ([]*waServerSync.SyncdMutation, HashState, error) {
	noPrevious := func([]byte, int) ([]byte, error) { return nil, nil }
	empty := state
	if _, err := state.updateHash(records, noPrevious); err != nil {
		return nil, state, fmt.Errorf("failed to update state hash: %w", err)
	}
	_, failure := proc.validateSnapshotMAC(ctx, name, state, ss.GetKeyID().GetID(), ss.GetMac())
	if failure == nil || !errors.Is(failure, ErrMismatchingLTHash) {
		return records, state, failure
	}

	type entry struct {
		position, keyID int
		when            int64
		currentKey      bool
	}
	keys := map[string]int{}
	entries := make([]entry, len(records))
	byName := map[string][]int{}
	for i, record := range records {
		_, _, _, action, _, err := proc.decodeMutation(ctx, record, i, true)
		if err != nil {
			return nil, state, fmt.Errorf("%w (and a record failed: %v)", failure, err)
		}
		keyID := record.GetRecord().GetKeyID().GetID()
		if _, seen := keys[string(keyID)]; !seen {
			keys[string(keyID)] = len(keys)
		}
		entries[i] = entry{i, keys[string(keyID)], action.GetValue().GetTimestamp(), bytes.Equal(keyID, ss.GetKeyID().GetID())}
		byName[string(action.GetIndex())] = append(byName[string(action.GetIndex())], i)
	}
	// Only numbers: the names of the records have phone numbers.
	failure = fmt.Errorf("%w (%d records, %d names, %d keys)", failure, len(records), len(byName), len(keys))
	if len(byName) == len(records) {
		return nil, state, failure
	}
	newer := []func(a, b entry) bool{ // is b the current one, and not a?
		func(a, b entry) bool { return b.when >= a.when },
		func(a, b entry) bool { return b.currentKey || !a.currentKey },
		func(a, b entry) bool { return true },
		func(a, b entry) bool { return false },
	}
	for _, isNewer := range newer {
		keep := make([]bool, len(records))
		for _, positions := range byName {
			best := entries[positions[0]]
			for _, p := range positions[1:] {
				if isNewer(best, entries[p]) {
					best = entries[p]
				}
			}
			keep[best.position] = true
		}
		var kept []*waServerSync.SyncdMutation
		for i, record := range records {
			if keep[i] {
				kept = append(kept, record)
			}
		}
		candidate := empty
		if _, err := candidate.updateHash(kept, noPrevious); err != nil {
			return nil, state, err
		}
		if _, err := proc.validateSnapshotMAC(ctx, name, candidate, ss.GetKeyID().GetID(), ss.GetMac()); err == nil {
			return kept, candidate, nil
		}
	}
	return nil, state, failure
}
