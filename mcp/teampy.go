package main

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"os/exec"
	"strings"
	"time"
	"unicode"
)

// teamWriter runs one team.py command. Its arguments are passed as an
// argument list, never through a shell.
type teamWriter interface {
	Run(ctx context.Context, args []string) (string, error)
}

// teamPyTimeout is longer than team.py's own 30 s SQLite busy timeout, so
// the deadline can never fire between its view write and its commit while
// it is only waiting for the lock.
const teamPyTimeout = 45 * time.Second

// teamPy runs <python> <script> args... with a timeout.
type teamPy struct {
	python  string
	script  string
	timeout time.Duration
}

func (p teamPy) Run(ctx context.Context, args []string) (string, error) {
	timeout := p.timeout
	if timeout == 0 {
		timeout = teamPyTimeout
	}
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	cmd := exec.CommandContext(ctx, p.python, append([]string{p.script}, args...)...)
	var out, errOut bytes.Buffer
	cmd.Stdout, cmd.Stderr = &out, &errOut
	err := cmd.Run()
	text := strings.TrimSpace(out.String())
	if err != nil {
		msg := strings.TrimSpace(errOut.String())
		if msg == "" {
			msg = text
		}
		if errors.Is(ctx.Err(), context.DeadlineExceeded) {
			return "", fmt.Errorf("team.py timed out after %s", timeout)
		}
		if msg == "" {
			msg = err.Error()
		}
		return "", fmt.Errorf("team.py: %s", lastLines(msg, 5))
	}
	return text, nil
}

func lastLines(s string, n int) string {
	lines := strings.Split(s, "\n")
	if len(lines) > n {
		lines = lines[len(lines)-n:]
	}
	return strings.Join(lines, "\n")
}

// cleanField makes caller text safe to hand to team.py as one argument and
// to land in a Markdown table cell: control characters and newlines become
// spaces, | and * are removed, runs of spaces collapse, leading dashes are
// trimmed (so it can never parse as a flag), and it is cut to max runes.
func cleanField(s string, max int) string {
	var b strings.Builder
	for _, r := range s {
		switch {
		case r == '|' || r == '*':
			continue
		case unicode.IsControl(r) || unicode.IsSpace(r):
			b.WriteRune(' ')
		default:
			b.WriteRune(r)
		}
	}
	out := strings.Join(strings.Fields(b.String()), " ")
	out = strings.TrimSpace(strings.TrimLeft(out, "- "))
	if r := []rune(out); len(r) > max {
		out = strings.TrimSpace(string(r[:max]))
	}
	return out
}
