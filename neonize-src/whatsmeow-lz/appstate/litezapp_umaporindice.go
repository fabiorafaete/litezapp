package appstate

import "strings"

// umaPorIndice (LiteZapp) keeps only the last mutation of each index, in the order they came. The sum of the
// collection (LTHash) is worked out from what was stored before the patch: a second change of the same index in the
// same patch would add a value that nothing takes away.
func umaPorIndice(mutations []MutationInfo) []MutationInfo {
	last := make(map[string]int, len(mutations))
	for i, m := range mutations {
		last[strings.Join(m.Index, "\x00")] = i
	}
	if len(last) == len(mutations) {
		return mutations
	}
	kept := make([]MutationInfo, 0, len(last))
	for i, m := range mutations {
		if last[strings.Join(m.Index, "\x00")] == i {
			kept = append(kept, m)
		}
	}
	return kept
}
