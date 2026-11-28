//go:build windows

package main

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

// A junction from the seat's .auto-memory folder into another seat's
// folder must not let a remote seat read that seat's HANDOFF.md.
func TestRemoteRefusesAJunctionOutOfTheSeatFolder(t *testing.T) {
	root := copyTree(t, fixtureRoot)
	link := filepath.Join(root, "Sam - QA Tester", ".auto-memory")
	target := filepath.Join(root, "Alex-Bot - The Overmind")
	if out, err := exec.Command("cmd", "/c", "mklink", "/J", link, target).CombinedOutput(); err != nil {
		t.Skipf("mklink /J: %v %s", err, out)
	}
	if _, err := os.Stat(filepath.Join(link, "HANDOFF.md")); err != nil {
		t.Fatal(err)
	}
	rig := startRemote(t, root)
	text, isErr := call(t, remoteClient(t, rig.url, samToken), "handoff", nil)
	if !isErr || !strings.Contains(text, "outside the seat's own folder") {
		t.Fatalf("handoff through a junction: %v %s", isErr, text)
	}
}
