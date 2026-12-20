package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestHideSensitive(t *testing.T) {
	logIDs = map[string]int{}
	for in, want := range map[string]string{
		"status=404 in 12 ms":        "status=404 in 12 ms",
		"abcdefghijklmnopqrstuvwxyz": "abcdefghijklmnopqrstuvwxyz",
	} {
		if got := hideSensitive(in); got != want {
			t.Errorf("%q became %q", in, got)
		}
	}
	got := hideSensitive("5551999990000@s.whatsapp.net 5551999990000:3@lid id=3EB0C767D097E9B7A1F2 https://mmg.whatsapp.net/v/t62?oh=1")
	if want := "<dll2>@s.whatsapp.net <dll2>:3@lid id=<dll1> https://mmg.whatsapp.net/..."; got != want {
		t.Errorf("got %q", got)
	}
}

func TestWriteLog(t *testing.T) {
	folder := t.TempDir()
	t.Setenv("LITEZAPP_LOG_FOLDER", folder)
	_ = os.WriteFile(filepath.Join(folder, "dll.log"), make([]byte, logSizeLimit), 0o644)
	diagStatus("sent to %s", "5551999990000@lid")
	text, err := os.ReadFile(filepath.Join(folder, "dll.log"))
	if err != nil || strings.Contains(string(text), "5551999990000") || !strings.Contains(string(text), "sent to <dll") {
		t.Errorf("log: %q %v", text, err)
	}
	if st, err := os.Stat(filepath.Join(folder, "dll.old.log")); err != nil || st.Size() != logSizeLimit {
		t.Errorf("the full file was not kept: %v", err)
	}
}
