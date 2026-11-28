package boardlint

// Builder tests (OPS-216, grok). Extra edge cases from SPEC.md.

import (
	"reflect"
	"testing"
	"time"
)

func TestNoActiveSectionEmptyInput(t *testing.T) {
	got := rules(Lint("", now))
	if !reflect.DeepEqual(got, []pair{{"NO_ACTIVE_SECTION", ""}}) {
		t.Fatalf("got %v", got)
	}
}

func TestActiveHeadingTrailingSpacesAndEOF(t *testing.T) {
	b := "## Active   \n" + header + "| OPS-001 | a | T | T | DONE | S |  | 2026-11-27 |"
	got := rules(Lint(b, now))
	if !reflect.DeepEqual(got, []pair{{"BAD_STATUS", "OPS-001"}}) {
		t.Fatalf("got %v", got)
	}
}

func TestActiveHeadingNotPrefixMatch(t *testing.T) {
	got := rules(Lint("## Active missions\n"+header, now))
	if !reflect.DeepEqual(got, []pair{{"NO_ACTIVE_SECTION", ""}}) {
		t.Fatalf("got %v", got)
	}
}

func TestNoHeaderRowIsBadHeader(t *testing.T) {
	got := rules(Lint("## Active\n\nnothing here\n", now))
	if !reflect.DeepEqual(got, []pair{{"BAD_HEADER", ""}}) {
		t.Fatalf("got %v", got)
	}
}

func TestColumnsByNameAndPadding(t *testing.T) {
	b := "## Active\n| Last Touched | Blocker | Status | ID |\n|---|---|---|---|\n| 2026-11-27 |  | BLOCKED | OPS-001 |\n| 2026-11-27 | x |\n"
	got := rules(Lint(b, now))
	want := []pair{{"BLOCKED_NO_REASON", "OPS-001"}, {"BAD_ID", ""}, {"BAD_STATUS", ""}}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("got %v want %v", got, want)
	}
}

func TestEscapedPipeStaysInCell(t *testing.T) {
	b := board("| OPS-001 | a \\| b | T | T | BLOCKED | S | needs \\| x | 2026-11-27 |")
	got := rules(Lint(b, now))
	if len(got) != 0 {
		t.Fatalf("got %v", got)
	}
}

func TestTableEndsAtBlankOrProse(t *testing.T) {
	b := "## Active\n" + header + "| OPS-001 | a | T | T | ACTIVE | S |  | 2026-11-27 |\nprose\n| OPS-002 | a | T | T | WRONG | S |  | x |\n"
	if got := Lint(b, now); len(got) != 0 {
		t.Fatalf("got %v", rules(got))
	}
}

func TestBoldIDKeepsCellAsWritten(t *testing.T) {
	got := Lint(board(
		"| **OPS-001** | a | T | T | ACTIVE | S |  | 2026-11-27 |",
		"| OPS-001 | a | T | T | ACTIVE | S |  | 2026-11-27 |",
	), now)
	if len(got) != 1 || got[0].Rule != "DUP_ID" || got[0].ID != "OPS-001" {
		t.Fatalf("got %#v", got)
	}
	got = Lint(board("| **ops-1** | a | T | T | ACTIVE | S |  | 2026-11-27 |"), now)
	if len(got) != 1 || got[0].Rule != "BAD_ID" || got[0].ID != "**ops-1**" {
		t.Fatalf("got %#v", got)
	}
}

func TestStatusCaseSensitive(t *testing.T) {
	got := rules(Lint(board("| OPS-001 | a | T | T | active | S |  | 2026-11-27 |"), now))
	if !reflect.DeepEqual(got, []pair{{"BAD_STATUS", "OPS-001"}}) {
		t.Fatalf("got %v", got)
	}
}

func TestCompleteChecksOnlyIDAndStatus(t *testing.T) {
	got := rules(Lint(board(
		"| OPS-001 | a | T | T | ACTIVE | S |  | 2026-11-27 |",
		"| OPS-001 | a | T | T | COMPLETE | S |  |  |",
	), now))
	if !reflect.DeepEqual(got, []pair{{"DUP_ID", "OPS-001"}}) {
		t.Fatalf("got %v", got)
	}
}

func TestBadStatusStillChecksDates(t *testing.T) {
	got := rules(Lint(board("| OPS-001 | a | T | T | DONE | S |  |  |"), now))
	if !reflect.DeepEqual(got, []pair{{"BAD_STATUS", "OPS-001"}, {"BAD_DATE", "OPS-001"}}) {
		t.Fatalf("got %v", got)
	}
}

func TestDateUsesNowLocation(t *testing.T) {
	loc := time.FixedZone("X", -7*3600)
	n := time.Date(2026, 11, 28, 12, 0, 0, 0, loc)
	b := board("| OPS-001 | a | T | T | ACTIVE | S |  | 2026-11-21 12:00 |")
	if got := Lint(b, n); len(got) != 0 {
		t.Fatalf("got %v", rules(got))
	}
	b = board("| OPS-001 | a | T | T | ACTIVE | S |  | 2026-11-21 11:59 |")
	if got := rules(Lint(b, n)); !reflect.DeepEqual(got, []pair{{"STALE", "OPS-001"}}) {
		t.Fatalf("got %v", got)
	}
}

func TestDateOnlyIsMidnight(t *testing.T) {
	// 2026-11-21 00:00 is 7 days 12 hours before now: stale.
	got := rules(Lint(board("| OPS-001 | a | T | T | REVIEW | S |  | 2026-11-21 |"), now))
	if !reflect.DeepEqual(got, []pair{{"STALE", "OPS-001"}}) {
		t.Fatalf("got %v", got)
	}
}

func TestCRLF(t *testing.T) {
	b := "## Active\r\n| ID | Status | Blocker | Last Touched |\r\n|---|---|---|---|\r\n| OPS-001 | ACTIVE |  | 2026-11-27 |\r\n"
	if got := Lint(b, now); len(got) != 0 {
		t.Fatalf("got %v", rules(got))
	}
}

func TestMessagesNonEmpty(t *testing.T) {
	for _, f := range Lint(board("| x | a | T | T | BLOCKED | S |  | 2025-01-01 |", "| x | a | T | T | NO | S |  | bad |"), now) {
		if f.Message == "" {
			t.Fatalf("empty message: %#v", f)
		}
	}
}
