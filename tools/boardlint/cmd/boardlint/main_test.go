package main

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func write(t *testing.T, s string) string {
	t.Helper()
	p := filepath.Join(t.TempDir(), "MISSION_BOARD.md")
	if err := os.WriteFile(p, []byte(s), 0o600); err != nil {
		t.Fatal(err)
	}
	return p
}

const hdr = "## Active\n| ID | Status | Blocker | Last Touched |\n|---|---|---|---|\n"

func TestRunClean(t *testing.T) {
	var out, errb bytes.Buffer
	p := write(t, hdr+"| OPS-001 | ACTIVE |  | 2026-11-27 |\n")
	if code := run([]string{"-now", "2026-11-28 12:00", p}, &out, &errb); code != 0 {
		t.Fatalf("code %d stderr %q", code, errb.String())
	}
	if out.Len() != 0 {
		t.Fatalf("stdout %q", out.String())
	}
}

func TestRunFindings(t *testing.T) {
	var out, errb bytes.Buffer
	p := write(t, hdr+"| OPS-001 | ACTIVE |  | 2026-11-01 |\n| OPS-001 | DONE |  | 2026-11-27 |\n")
	if code := run([]string{"-now", "2026-11-28 12:00", p}, &out, &errb); code != 1 {
		t.Fatalf("code %d", code)
	}
	lines := strings.Split(strings.TrimSuffix(out.String(), "\n"), "\n")
	want := []string{"STALE\tOPS-001\t", "DUP_ID\tOPS-001\t", "BAD_STATUS\tOPS-001\t"}
	if len(lines) != len(want) {
		t.Fatalf("got %q", lines)
	}
	for i := range want {
		if !strings.HasPrefix(lines[i], want[i]) || len(strings.Split(lines[i], "\t")) != 3 {
			t.Fatalf("line %d: %q", i, lines[i])
		}
	}
}

func TestRunBoardLevelFinding(t *testing.T) {
	var out, errb bytes.Buffer
	p := write(t, "# nothing\n")
	if code := run([]string{p}, &out, &errb); code != 1 {
		t.Fatalf("code %d", code)
	}
	if !strings.HasPrefix(out.String(), "NO_ACTIVE_SECTION\t\t") {
		t.Fatalf("stdout %q", out.String())
	}
}

func TestRunUsageErrors(t *testing.T) {
	p := write(t, hdr)
	for _, args := range [][]string{
		{},
		{p, p},
		{"-now", "yesterday", p},
		{"-bogus", p},
		{filepath.Join(t.TempDir(), "missing.md")},
	} {
		var out, errb bytes.Buffer
		if code := run(args, &out, &errb); code != 2 {
			t.Fatalf("args %q: code %d", args, code)
		}
		if errb.Len() == 0 || out.Len() != 0 {
			t.Fatalf("args %q: stdout %q stderr %q", args, out.String(), errb.String())
		}
	}
}
