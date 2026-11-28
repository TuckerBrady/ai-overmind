//go:build windows

package main

import (
	"bytes"
	"os"
	"strings"
	"testing"
)

// TestCredentialRoundTrip writes, reads and deletes a throwaway credential
// in the real Windows Credential Manager, so it only runs when asked:
// OVERMIND_TEST_CREDMAN=1 go test -run Credential .
func TestCredentialRoundTrip(t *testing.T) {
	if os.Getenv("OVERMIND_TEST_CREDMAN") != "1" {
		t.Skip("set OVERMIND_TEST_CREDMAN=1 to touch the real Credential Manager")
	}
	const target = "overmind-mcp-test/roundtrip"
	t.Cleanup(func() { deleteCredential(target) })

	var out bytes.Buffer
	if err := issueToken(&out, target, "test"); err != nil {
		t.Fatal(err)
	}
	lines := strings.Split(strings.TrimSpace(out.String()), "\n")
	printed := lines[len(lines)-1]
	got, err := readCredential(target)
	if err != nil {
		t.Fatal(err)
	}
	if got != printed || len(got) < minTokenLen {
		t.Fatalf("read %q, printed %q", got, printed)
	}
	if err := deleteCredential(target); err != nil {
		t.Fatal(err)
	}
	if _, err := readCredential(target); err == nil || !strings.Contains(err.Error(), "no generic credential") {
		t.Fatalf("after delete: %v", err)
	}
}

func TestReadCredentialMissing(t *testing.T) {
	if _, err := readCredential("overmind-mcp-test/never-created-7f3a"); err == nil {
		t.Fatal("missing credential read without error")
	}
}

func TestEncodeBlobRoundTrips(t *testing.T) {
	if got := decodeBlob(encodeBlob("abc-XYZ_09")); got != "abc-XYZ_09" {
		t.Fatalf("got %q", got)
	}
}
