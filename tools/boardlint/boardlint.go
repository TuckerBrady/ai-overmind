// Package boardlint checks the Active section of a MISSION_BOARD.md.
package boardlint

import (
	"regexp"
	"strings"
	"time"
)

// Finding is one problem found on the board.
type Finding struct {
	ID      string
	Rule    string
	Message string
}

var idRe = regexp.MustCompile(`^[A-Z]{2,5}-[0-9]{3,4}$`)

var validStatus = map[string]bool{
	"QUEUED": true, "ACTIVE": true, "BLOCKED": true, "REVIEW": true, "COMPLETE": true,
}

func splitCells(line string) []string {
	var cells []string
	var cur strings.Builder
	for i := 0; i < len(line); i++ {
		c := line[i]
		if c == '\' && i+1 < len(line) && line[i+1] == '|' {
			cur.WriteByte('|')
			i++
			continue
		}
		if c == '|' {
			cells = append(cells, cur.String())
			cur.Reset()
			continue
		}
		cur.WriteByte(c)
	}
	cells = append(cells, cur.String())
	// drop leading and trailing pieces from the outer pipes
	if len(cells) > 0 {
		cells = cells[1:]
	}
	if len(cells) > 0 {
		cells = cells[:len(cells)-1]
	}
	for i := range cells {
		cells[i] = strings.TrimSpace(cells[i])
	}
	return cells
}

func clean(s string) string {
	return strings.TrimSpace(strings.ReplaceAll(s, "*", ""))
}

// Lint checks the board text and returns findings, never nil.
func Lint(board string, now time.Time) []Finding {
	out := []Finding{}
	lines := strings.Split(board, "\n")
	for i := range lines {
		lines[i] = strings.TrimRight(lines[i], " \t\r")
	}

	start := -1
	for i, l := range lines {
		if l == "## Active" {
			start = i + 1
			break
		}
	}
	if start < 0 {
		return append(out, Finding{"", "NO_ACTIVE_SECTION", "no '## Active' section found"})
	}
	end := len(lines)
	for i := start; i < len(lines); i++ {
		if strings.HasPrefix(lines[i], "## ") {
			end = i
			break
		}
	}
	section := lines[start:end]

	hdr := -1
	var hcells []string
	for i, l := range section {
		if !strings.HasPrefix(l, "|") {
			continue
		}
		cells := splitCells(l)
		for _, c := range cells {
			if c == "ID" {
				hdr = i
				hcells = cells
				break
			}
		}
		if hdr >= 0 {
			break
		}
	}
	col := map[string]int{}
	for _, n := range []string{"ID", "Status", "Blocker", "Last Touched"} {
		col[n] = -1
		for i, c := range hcells {
			if c == n {
				col[n] = i
				break
			}
		}
	}
	if hdr < 0 || col["ID"] < 0 || col["Status"] < 0 || col["Blocker"] < 0 || col["Last Touched"] < 0 {
		return append(out, Finding{"", "BAD_HEADER", "header row is missing a required column (ID, Status, Blocker, Last Touched)"})
	}

	seen := map[string]bool{}
	for i := hdr + 2; i < len(section); i++ {
		l := section[i]
		if !strings.HasPrefix(l, "|") {
			break
		}
		cells := splitCells(l)
		for len(cells) < len(hcells) {
			cells = append(cells, "")
		}
		rawID := cells[col["ID"]]
		id := clean(rawID)
		status := clean(cells[col["Status"]])
		blocker := cells[col["Blocker"]]
		touched := cells[col["Last Touched"]]
		add := func(rule, msg string) { out = append(out, Finding{rawID, rule, msg}) }

		if !idRe.MatchString(id) {
			add("BAD_ID", "ID '"+id+"' does not match ^[A-Z]{2,5}-[0-9]{3,4}$")
		}
		if seen[id] {
			add("DUP_ID", "ID '"+id+"' appears more than once")
		}
		seen[id] = true
		if !validStatus[status] {
			add("BAD_STATUS", "status '"+status+"' is not one of QUEUED, ACTIVE, BLOCKED, REVIEW, COMPLETE")
		}
		if status == "BLOCKED" && blocker == "" {
			add("BLOCKED_NO_REASON", "status is BLOCKED but the Blocker cell is empty")
		}
		if status != "COMPLETE" {
			t, err := time.ParseInLocation("2006-01-02 15:04", touched, now.Location())
			if err != nil {
				t, err = time.ParseInLocation("2006-01-02", touched, now.Location())
			}
			if err != nil {
				add("BAD_DATE", "Last Touched '"+touched+"' is empty or not a valid date")
			} else if now.Sub(t) > 7*24*time.Hour {
				add("STALE", "Last Touched "+touched+" is more than 7 days old")
			}
		}
	}
	return out
}
