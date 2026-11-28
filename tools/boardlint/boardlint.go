// Package boardlint checks the Active section of a team's MISSION_BOARD.md.
//
// It implements tools/boardlint/SPEC.md (OPS-216). Standard library only,
// no network, no file writes.
package boardlint

import (
	"fmt"
	"regexp"
	"strings"
	"time"
)

// Finding is one problem found on the board.
type Finding struct {
	ID      string // the row's ID cell as written (trimmed); "" for a board-level finding
	Rule    string // one of the rule codes below
	Message string // human-readable, free text, never empty
}

// Rule codes.
const (
	RuleNoActiveSection = "NO_ACTIVE_SECTION"
	RuleBadHeader       = "BAD_HEADER"
	RuleBadID           = "BAD_ID"
	RuleDupID           = "DUP_ID"
	RuleBadStatus       = "BAD_STATUS"
	RuleBlockedNoReason = "BLOCKED_NO_REASON"
	RuleBadDate         = "BAD_DATE"
	RuleStale           = "STALE"
)

const (
	activeHeading = "## Active"
	staleAfter    = 7 * 24 * time.Hour
)

var (
	idPattern   = regexp.MustCompile(`^[A-Z]{2,5}-[0-9]{3,4}$`)
	dateLayouts = []string{"2006-01-02 15:04", "2006-01-02"}
	validStatus = map[string]bool{
		"QUEUED":   true,
		"ACTIVE":   true,
		"BLOCKED":  true,
		"REVIEW":   true,
		"COMPLETE": true,
	}
	neededHeaders = []string{"ID", "Status", "Blocker", "Last Touched"}
)

// Lint checks board and returns its findings in board order. It returns a
// non-nil empty slice when there are no findings.
func Lint(board string, now time.Time) []Finding {
	findings := []Finding{}

	section, ok := activeSection(board)
	if !ok {
		return append(findings, Finding{
			ID:      "",
			Rule:    RuleNoActiveSection,
			Message: "no \"## Active\" section found",
		})
	}

	headerIdx := -1
	var header []string
	for i, line := range section {
		if !strings.HasPrefix(line, "|") {
			continue
		}
		cells := splitCells(line)
		if contains(cells, "ID") {
			headerIdx = i
			header = cells
			break
		}
	}

	col := map[string]int{}
	if header != nil {
		for i, name := range header {
			if _, seen := col[name]; !seen {
				col[name] = i
			}
		}
	}
	var missing []string
	for _, name := range neededHeaders {
		if _, ok := col[name]; !ok {
			missing = append(missing, name)
		}
	}
	if header == nil || len(missing) > 0 {
		msg := "Active table header is missing column(s): " + strings.Join(missing, ", ")
		if header == nil {
			msg = "Active section has no table header row with an ID column"
		}
		return append(findings, Finding{ID: "", Rule: RuleBadHeader, Message: msg})
	}

	idCol, statusCol, blockerCol, dateCol := col["ID"], col["Status"], col["Blocker"], col["Last Touched"]
	loc := now.Location()
	seen := map[string]bool{}

	// Skip the header row and the separator line that follows it.
	for _, line := range section[min(headerIdx+2, len(section)):] {
		if !strings.HasPrefix(line, "|") {
			break
		}
		cells := splitCells(line)
		for len(cells) < len(header) {
			cells = append(cells, "")
		}

		id := cells[idCol]
		normID := strings.TrimSpace(strings.ReplaceAll(id, "*", ""))
		status := strings.TrimSpace(strings.ReplaceAll(cells[statusCol], "*", ""))
		blocker := cells[blockerCol]
		touched := cells[dateCol]

		add := func(rule, msg string) {
			findings = append(findings, Finding{ID: id, Rule: rule, Message: msg})
		}

		if !idPattern.MatchString(normID) {
			add(RuleBadID, fmt.Sprintf("ID %q does not match %s", normID, idPattern.String()))
		}
		if seen[normID] {
			add(RuleDupID, fmt.Sprintf("ID %q already appears on an earlier row", normID))
		}
		seen[normID] = true

		if !validStatus[status] {
			add(RuleBadStatus, fmt.Sprintf("status %q is not one of QUEUED, ACTIVE, BLOCKED, REVIEW, COMPLETE", status))
		}
		if status == "COMPLETE" {
			continue
		}
		if status == "BLOCKED" && blocker == "" {
			add(RuleBlockedNoReason, "status is BLOCKED but the Blocker cell is empty")
		}

		t, ok := parseDate(touched, loc)
		if !ok {
			if touched == "" {
				add(RuleBadDate, "Last Touched is empty")
			} else {
				add(RuleBadDate, fmt.Sprintf("Last Touched %q is not \"YYYY-MM-DD HH:MM\" or \"YYYY-MM-DD\"", touched))
			}
			continue
		}
		if age := now.Sub(t); age > staleAfter {
			add(RuleStale, fmt.Sprintf("last touched %s, more than 7 days before %s", t.Format("2006-01-02 15:04"), now.Format("2006-01-02 15:04")))
		}
	}
	return findings
}

// activeSection returns the lines after the "## Active" heading, up to the
// next line starting with "## " or the end of input.
func activeSection(board string) ([]string, bool) {
	lines := strings.Split(board, "\n")
	for i := range lines {
		lines[i] = strings.TrimSuffix(lines[i], "\r")
	}
	start := -1
	for i, line := range lines {
		if strings.TrimRight(line, " ") == activeHeading {
			start = i + 1
			break
		}
	}
	if start < 0 {
		return nil, false
	}
	end := len(lines)
	for i := start; i < len(lines); i++ {
		if strings.HasPrefix(lines[i], "## ") {
			end = i
			break
		}
	}
	return lines[start:end], true
}

// splitCells splits a table row on unescaped pipes. An escaped pipe "\|"
// stays in its cell as written. The leading and trailing empty pieces left
// by the outer pipes are dropped, and every cell is trimmed of spaces.
func splitCells(line string) []string {
	var pieces []string
	var cur strings.Builder
	for i := 0; i < len(line); i++ {
		c := line[i]
		if c == '\\' && i+1 < len(line) && line[i+1] == '|' {
			cur.WriteString(`\|`)
			i++
			continue
		}
		if c == '|' {
			pieces = append(pieces, cur.String())
			cur.Reset()
			continue
		}
		cur.WriteByte(c)
	}
	pieces = append(pieces, cur.String())

	for i := range pieces {
		pieces[i] = strings.TrimSpace(pieces[i])
	}
	if len(pieces) > 0 && pieces[0] == "" {
		pieces = pieces[1:]
	}
	if len(pieces) > 0 && pieces[len(pieces)-1] == "" {
		pieces = pieces[:len(pieces)-1]
	}
	return pieces
}

func parseDate(s string, loc *time.Location) (time.Time, bool) {
	if s == "" {
		return time.Time{}, false
	}
	for _, layout := range dateLayouts {
		if t, err := time.ParseInLocation(layout, s, loc); err == nil {
			return t, true
		}
	}
	return time.Time{}, false
}

func contains(cells []string, want string) bool {
	for _, c := range cells {
		if c == want {
			return true
		}
	}
	return false
}
