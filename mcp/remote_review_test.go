package main

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/TuckerBrady/ai-overmind/mcp/team"
	"github.com/modelcontextprotocol/go-sdk/mcp"
)

// Tests for the PR #42 review findings.

// Finding 1: the scoped seat is re-resolved on every call.
func TestRemoteRefusesEveryCallOnceTheSeatIsRetired(t *testing.T) {
	root := copyTree(t, fixtureRoot)
	rig := startRemote(t, root)
	cs := remoteClient(t, rig.url, samToken)
	if text, isErr := call(t, cs, "boot", nil); isErr {
		t.Fatalf("boot before retiring: %s", text)
	}
	if err := os.Rename(filepath.Join(root, "Sam - QA Tester"), filepath.Join(root, "_Retired Sam - QA Tester")); err != nil {
		t.Fatal(err)
	}
	for _, c := range []struct {
		tool string
		args map[string]any
	}{
		{"boot", nil}, {"roster", nil}, {"board", nil}, {"inbox", nil}, {"handoff", nil},
		{"board_note", map[string]any{"id": "M-002", "text": "x"}},
		{"gopher_set", map[string]any{"challenge": "a", "response": "b"}},
		{"inbox_mark_read", map[string]any{"header": "x"}},
	} {
		text, isErr := call(t, cs, c.tool, c.args)
		if !isErr || !strings.Contains(text, "no longer on this team") {
			t.Errorf("%s after retiring: %v %s", c.tool, isErr, text)
		}
	}
	if n := len(rig.writer.Calls()); n != 0 {
		t.Fatalf("team.py ran %d times for a retired seat", n)
	}
}

func TestCurrentScopeRefusesARenamedSeat(t *testing.T) {
	root := copyTree(t, fixtureRoot)
	tm, _ := team.Open(root)
	sam, _ := tm.Seat("Sam")
	if _, err := currentScope(tm, sam); err != nil {
		t.Fatal(err)
	}
	boot := filepath.Join(root, sam.Folder, "BOOT.md")
	os.WriteFile(boot, []byte("You are **Samuel**, QA.\n"), 0o644)
	if _, err := currentScope(tm, sam); err == nil {
		t.Fatal("a seat whose name changed is still served")
	}
}

// Finding 2: a scoped seat's own files must resolve inside its folder.
func TestRemoteRefusesLinksOutOfTheSeatFolder(t *testing.T) {
	root := copyTree(t, fixtureRoot)
	samDir := filepath.Join(root, "Sam - QA Tester")
	alexInbox := filepath.Join(root, "Alex-Bot - The Overmind", "INBOX.md")
	before, _ := os.ReadFile(alexInbox)
	if err := os.Symlink(alexInbox, filepath.Join(samDir, "INBOX.md")); err != nil {
		t.Skip("symlinks unavailable:", err)
	}
	if err := os.Symlink(filepath.Join(root, "_Family", "notes.txt"), filepath.Join(samDir, "HANDOFF.md")); err != nil {
		t.Fatal(err)
	}
	rig := startRemote(t, root)
	cs := remoteClient(t, rig.url, samToken)

	for _, tool := range []string{"inbox", "handoff"} {
		text, isErr := call(t, cs, tool, nil)
		if !isErr || !strings.Contains(text, "outside the seat's own folder") {
			t.Errorf("%s through a link out of the seat: %v %s", tool, isErr, text)
		}
	}
	text, isErr := call(t, cs, "inbox_mark_read", map[string]any{"header": "2026-09-20 — From Sam — UNREAD"})
	if !isErr || !strings.Contains(text, "outside the seat's own folder") {
		t.Errorf("inbox_mark_read through a link: %v %s", isErr, text)
	}
	if after, _ := os.ReadFile(alexInbox); string(after) != string(before) {
		t.Fatal("Alex-Bot's inbox was written through Sam's link")
	}
	// The unscoped stdio server still follows links inside the root.
	local := connectTo(t, root, config{version: "x"})
	if text, isErr := call(t, local, "inbox", map[string]any{"seat": "Sam"}); isErr {
		t.Errorf("stdio inbox through an in-root link: %s", text)
	}
}

func TestRemoteRefusesASeatFolderThatIsALink(t *testing.T) {
	root := copyTree(t, fixtureRoot)
	real := filepath.Join(root, "_Family")
	os.WriteFile(filepath.Join(real, "BOOT.md"), []byte("You are **Eve**.\n"), 0o644)
	if err := os.Symlink(real, filepath.Join(root, "Eve - Linked")); err != nil {
		t.Skip("symlinks unavailable:", err)
	}
	tm, _ := team.Open(root)
	eve, err := tm.Seat("Eve")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := tm.Confined(eve); err == nil {
		t.Fatal("a seat folder that links to _Family was confined to it")
	}
	if _, err := tm.BootWithin(eve); err == nil {
		t.Fatal("a remote boot read through a linked seat folder")
	}
}

// Finding 5: a batch-file interpreter is refused.
func TestLoadRemoteConfigRefusesBatchPython(t *testing.T) {
	for _, py := range []string{`C:\tools\python.bat`, "py.CMD"} {
		p := filepath.Join(t.TempDir(), "r.json")
		b, _ := json.Marshal(map[string]any{"python": py, "seats": []map[string]string{{"seat": "Sam", "credential": "x"}}})
		os.WriteFile(p, b, 0o600)
		if _, err := loadRemoteConfig(p); err == nil || !strings.Contains(err.Error(), "batch file") {
			t.Errorf("python %q: %v", py, err)
		}
	}
}

// Finding 4.
func TestTeamPyTimeoutOutlastsTheBusyTimeout(t *testing.T) {
	if teamPyTimeout.Seconds() < 40 {
		t.Fatalf("teamPyTimeout %s must outlast team.py's 30 s busy timeout", teamPyTimeout)
	}
}

// Finding 6: caller text in the log is quoted.
func TestDescribeQuotesCallerText(t *testing.T) {
	got := describe([]byte(`{"method":"tools/call","params":{"name":"x\n2026-01-01T00:00:00Z Rook POST forged"}}`))
	if strings.Contains(got, "\n") || !strings.Contains(got, `"x\n2026`) {
		t.Errorf("tool name not quoted: %q", got)
	}
	if got := describe([]byte(`{"method":"evil\nline"}`)); strings.Contains(got, "\n") {
		t.Errorf("method not quoted: %q", got)
	}
}

// Finding 7: a scoped connection suggests no seat names.
func TestScopedDescriptionsNameNoOtherSeat(t *testing.T) {
	rig := startRemote(t, fixtureRoot)
	cs := remoteClient(t, rig.url, samToken)
	tools, err := cs.ListTools(context.Background(), nil)
	if err != nil {
		t.Fatal(err)
	}
	b, _ := json.Marshal(tools)
	if strings.Contains(string(b), "T-Bot") || strings.Contains(string(b), "server's --seat") {
		t.Errorf("scoped tool schemas suggest seats: %s", b)
	}
	if !strings.Contains(string(b), "scoped to one seat") {
		t.Errorf("scoped seat description missing: %s", b)
	}
	prompts, err := cs.ListPrompts(context.Background(), &mcp.ListPromptsParams{})
	if err != nil {
		t.Fatal(err)
	}
	b, _ = json.Marshal(prompts)
	if strings.Contains(string(b), "for example Overmind") || strings.Contains(string(b), `"required":true`) {
		t.Errorf("scoped prompt: %s", b)
	}
	// stdio keeps its old text.
	tl, _ := connect(t, "").ListTools(context.Background(), nil)
	b, _ = json.Marshal(tl)
	if !strings.Contains(string(b), "for example Overmind") {
		t.Errorf("stdio schemas changed: %s", b)
	}
}
