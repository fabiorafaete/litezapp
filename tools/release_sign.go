// Signs the list of files of a release, in the minisign format that LiteZapp checks before updating itself.
//
//	go run tools/release_sign.go keygen release.key      creates the key and prints the public one
//	go run tools/release_sign.go sign dist/SHA256SUMS    signs with the key in RELEASE_SIGNING_KEY
//
// Only the standard library of Go is used, so no downloaded program ever touches the private key.
package main

import (
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"fmt"
	"os"
	"strings"
)

const keyIDSize = 8

func main() {
	if len(os.Args) != 3 {
		fail("usage: release_sign keygen <new key file> | sign <file>")
	}
	switch os.Args[1] {
	case "keygen":
		keygen(os.Args[2])
	case "sign":
		sign(os.Args[2])
	default:
		fail("unknown command: " + os.Args[1])
	}
}

func fail(text string) {
	fmt.Fprintln(os.Stderr, text)
	os.Exit(1)
}

func check(err error) {
	if err != nil {
		fail(err.Error())
	}
}

func keygen(path string) {
	secret := make([]byte, keyIDSize+ed25519.SeedSize)
	_, err := rand.Read(secret)
	check(err)
	// O_EXCL: never overwrites an existing key, because installed copies only trust that one.
	file, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
	check(err)
	_, err = file.WriteString(base64.StdEncoding.EncodeToString(secret) + "\n")
	check(err)
	check(file.Close())
	fmt.Println("Private key saved in", path)
	fmt.Println("Public key, for CHAVE_PUBLICA_MINISIGN:")
	fmt.Println(publicKey(secret))
}

func publicKey(secret []byte) string {
	public := ed25519.NewKeyFromSeed(secret[keyIDSize:]).Public().(ed25519.PublicKey)
	return base64.StdEncoding.EncodeToString(append(append([]byte("Ed"), secret[:keyIDSize]...), public...))
}

func sign(path string) {
	secret, err := base64.StdEncoding.DecodeString(strings.TrimSpace(os.Getenv("RELEASE_SIGNING_KEY")))
	if err != nil || len(secret) != keyIDSize+ed25519.SeedSize {
		fail("RELEASE_SIGNING_KEY is missing or is not a key made by keygen")
	}
	// The app must have the matching public key, or every copy would refuse the update.
	source, err := os.ReadFile("src/updater/app_update/minisign.nim")
	check(err)
	if !bytes.Contains(source, []byte(`"`+publicKey(secret)+`"`)) {
		fail("CHAVE_PUBLICA_MINISIGN, in src/updater/app_update/minisign.nim, is not the public key of RELEASE_SIGNING_KEY")
	}
	data, err := os.ReadFile(path)
	check(err)
	key := ed25519.NewKeyFromSeed(secret[keyIDSize:])
	signature := ed25519.Sign(key, data)
	comment := "LiteZapp release"
	global := ed25519.Sign(key, append(append([]byte{}, signature...), comment...))
	text := "untrusted comment: LiteZapp release\n" +
		base64.StdEncoding.EncodeToString(append(append([]byte("Ed"), secret[:keyIDSize]...), signature...)) + "\n" +
		"trusted comment: " + comment + "\n" +
		base64.StdEncoding.EncodeToString(global) + "\n"
	check(os.WriteFile(path+".minisig", []byte(text), 0o644))
	fmt.Println("Signed:", path+".minisig")
}
