package team

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestReadHeader(t *testing.T) {
	cases := map[string]string{
		"2026-09-20 — From Sam — UNREAD":   "2026-09-20 — From Sam — READ",
		"2026-09-20 — From Sam — [UNREAD]": "2026-09-20 — From Sam — [READ]",
		"2026-09-20 - From Sam - UNREAD x": "2026-09-20 - From Sam - READ x",
		"2026-09-21 — From Sam":            "2026-09-21 — From Sam — READ",
		"2026-09-21 — From Sam — READ":     "2026-09-21 — From Sam — READ",
		"2026-09-21 — (READ the spec)":     "2026-09-21 — (READ the spec) — READ",
		"2026-09-21 — READ-ONLY audit":     "2026-09-21 — READ-ONLY audit — READ",
	}
	for in, want := range cases {
		got := readHeader(in)
		if got != want {
			t.Errorf("readHeader(%q) = %q, want %q", in, got, want)
		}
		if !EntryRead(got) {
			t.Errorf("readHeader(%q) = %q, which EntryRead does not call READ", in, got)
		}
	}
}

func tempInboxTeam(t *testing.T, inbox string) (*Team, Seat, string) {
	t.Helper()
	root := t.TempDir()
	dir := filepath.Join(root, "Sam - QA")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "BOOT.md"), []byte("You are **Sam**, QA.\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(dir, "INBOX.md")
	if err := os.WriteFile(path, []byte(inbox), 0o644); err != nil {
		t.Fatal(err)
	}
	tm, err := Open(root)
	if err != nil {
		t.Fatal(err)
	}
	s, err := tm.Seat("Sam")
	if err != nil {
		t.Fatal(err)
	}
	return tm, s, path
}

func TestMarkInboxReadChangesOnlyTheMatchingHeader(t *testing.T) {
	inbox := "# INBOX\r\n\r\n## 2026-09-20 — From Alex — UNREAD\r\nBody one.\r\n\r\n" +
		"```\r\n## 2026-09-20 — From Alex — UNREAD\r\n```\r\n\r\n" +
		"## 2026-09-21 — From Alex\r\nBody two.\r\n"
	tm, s, path := tempInboxTeam(t, inbox)

	n, err := tm.MarkInboxRead(s, " 2026-09-20 — From Alex — UNREAD ")
	if err != nil || n != 1 {
		t.Fatalf("MarkInboxRead = %d, %v; want 1, nil", n, err)
	}
	got, _ := os.ReadFile(path)
	want := strings.Replace(inbox, "## 2026-09-20 — From Alex — UNREAD\r\nBody", "## 2026-09-20 — From Alex — READ\r\nBody", 1)
	if string(got) != want {
		t.Fatalf("inbox after mark:\n%q\nwant:\n%q", got, want)
	}

	n, err = tm.MarkInboxRead(s, "2026-09-21 — From Alex")
	if err != nil || n != 1 {
		t.Fatalf("untagged: %d, %v", n, err)
	}
	entries, err := tm.Inbox(s, true)
	if err != nil {
		t.Fatal(err)
	}
	if len(entries) != 0 {
		t.Fatalf("unread after marking both: %+v", entries)
	}
	got, _ = os.ReadFile(path)
	if !strings.Contains(string(got), "```\r\n## 2026-09-20 — From Alex — UNREAD\r\n```") {
		t.Fatalf("fenced template was changed:\n%s", got)
	}
}

func TestMarkInboxReadAlreadyReadAndMissing(t *testing.T) {
	tm, s, _ := tempInboxTeam(t, "## 2026-09-01 — From Alex — READ\nOld.\n")
	if n, err := tm.MarkInboxRead(s, "2026-09-01 — From Alex — READ"); err != nil || n != 0 {
		t.Fatalf("already read: %d, %v", n, err)
	}
	if _, err := tm.MarkInboxRead(s, "2026-01-01 — nobody"); !errors.Is(err, ErrNoSuchEntry) {
		t.Fatalf("missing header: %v", err)
	}
	if _, err := tm.MarkInboxRead(s, "  "); err == nil {
		t.Fatal("empty header accepted")
	}
}

func TestMarkInboxReadRefusesAnInboxLinkedOutsideTheRoot(t *testing.T) {
	tm, s, path := tempInboxTeam(t, "")
	outside := filepath.Join(t.TempDir(), "elsewhere.md")
	if err := os.WriteFile(outside, []byte("## x — UNREAD\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	os.Remove(path)
	if err := os.Symlink(outside, path); err != nil {
		t.Skip("symlinks unavailable:", err)
	}
	if _, err := tm.MarkInboxRead(s, "x — UNREAD"); !errors.Is(err, ErrOutsideRoot) {
		t.Fatalf("want ErrOutsideRoot, got %v", err)
	}
	if b, _ := os.ReadFile(outside); string(b) != "## x — UNREAD\n" {
		t.Fatal("file outside the root was written")
	}
}

func TestBootWithinRefusesImportsOutsideTheSeat(t *testing.T) {
	root := t.TempDir()
	dir := filepath.Join(root, "Rook - Remote")
	os.MkdirAll(dir, 0o755)
	os.WriteFile(filepath.Join(root, "SHARED.md"), []byte("shared secret text\n"), 0o644)
	os.WriteFile(filepath.Join(dir, "LOCAL.md"), []byte("local rules\n"), 0o644)
	os.WriteFile(filepath.Join(dir, "BOOT.md"), []byte("You are **Rook**.\n@LOCAL.md\n@../SHARED.md\n"), 0o644)
	tm, err := Open(root)
	if err != nil {
		t.Fatal(err)
	}
	s, _ := tm.Seat("Rook")

	full, err := tm.Boot(s)
	if err != nil || !strings.Contains(full, "shared secret text") {
		t.Fatalf("Boot should still inline root imports: %v\n%s", err, full)
	}
	in, err := tm.BootWithin(s)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(in, "local rules") {
		t.Errorf("seat-local import missing:\n%s", in)
	}
	if strings.Contains(in, "shared secret text") || !strings.Contains(in, "outside this seat's folder") {
		t.Errorf("import outside the seat leaked or was not marked:\n%s", in)
	}
}

func TestFileStaysInsideTheRoot(t *testing.T) {
	tm, _, _ := tempInboxTeam(t, "")
	os.MkdirAll(filepath.Join(tm.Root, "_Team"), 0o755)
	os.WriteFile(filepath.Join(tm.Root, "_Team", "team.py"), []byte("print(1)\n"), 0o644)
	if p, err := tm.File("_Team", "team.py"); err != nil || filepath.Base(p) != "team.py" {
		t.Fatalf("File = %q, %v", p, err)
	}
	if _, err := tm.File("..", "x"); err == nil {
		t.Fatal("File accepted a path outside the root")
	}
}
