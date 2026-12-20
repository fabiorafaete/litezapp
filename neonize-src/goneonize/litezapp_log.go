package main

// LiteZapp: the log files of the DLL, in the same folder as the ones of the program (src/utils/app_log.nim):
// dll.log (status, history and messages to the phone) and dll-calls.log (errors of calls). See docs/logs.md.

import (
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"sync"
	"time"
)

const logSizeLimit = 1 << 20 // after it the file becomes ".old.log", in place of the earlier one

var (
	logMu     sync.Mutex
	logIDs    = map[string]int{}
	logLink   = regexp.MustCompile(`((?:https?|wss)://[^/\s"?#]+)[/?#][^\s"]*`)
	logKey    = regexp.MustCompile(`[0-9A-Za-z]{20,}`)
	logNumber = regexp.MustCompile(`\d{8,}`)
)

// hideSensitive does what log_privacy.nim does in the program: phones, ids and keys become a count that stays the same
// while the program is open, and links keep only the site.
func hideSensitive(text string) string {
	hide := func(value string) string {
		if _, known := logIDs[value]; !known {
			logIDs[value] = len(logIDs) + 1
		}
		return fmt.Sprintf("<dll%d>", logIDs[value])
	}
	text = logLink.ReplaceAllString(text, "$1/...")
	text = logKey.ReplaceAllStringFunc(text, func(key string) string {
		if logHasDigit(key) {
			return hide(key)
		}
		return key
	})
	return logNumber.ReplaceAllStringFunc(text, hide)
}

func logHasDigit(text string) bool {
	for _, c := range text {
		if c >= '0' && c <= '9' {
			return true
		}
	}
	return false
}

func logFolder() string {
	if folder := os.Getenv("LITEZAPP_LOG_FOLDER"); folder != "" {
		return folder
	}
	if exe, err := os.Executable(); err == nil {
		return filepath.Join(filepath.Dir(exe), "log")
	}
	return "log"
}

func writeLog(name, text string) {
	logMu.Lock()
	defer logMu.Unlock()
	folder := logFolder()
	_ = os.MkdirAll(folder, 0o755)
	path := filepath.Join(folder, name+".log")
	if st, err := os.Stat(path); err == nil && st.Size() >= logSizeLimit {
		old := filepath.Join(folder, name+".old.log")
		_ = os.Remove(old)
		_ = os.Rename(path, old)
	}
	f, err := os.OpenFile(path, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o644)
	if err != nil {
		return
	}
	defer f.Close()
	fmt.Fprintf(f, "[%s] %s\n", time.Now().Format("2006-01-02 15:04:05.000"), hideSensitive(text))
}
