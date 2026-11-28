package main

import (
	"context"
	"errors"
	"fmt"
	"strings"

	"github.com/TuckerBrady/ai-overmind/mcp/team"
	"github.com/modelcontextprotocol/go-sdk/mcp"
)

// Field caps for text a remote seat hands to team.py.
const (
	maxNoteRunes   = 500
	maxGopherRunes = 200
)

// remoteRuntimeNote closes every boot on a scoped (remote) connection.
func remoteRuntimeNote(teamPy bool) string {
	var b strings.Builder
	b.WriteString(`---

## RUNTIME NOTE (from overmind-mcp, remote seat)

This seat booted over a remote MCP connection, not through the Claude Code plugin. What that means:

- **No hooks.** TARS is not running: no turn checkpoints, no inbox or delivery alerts. In the boot
  report, declare: ` + "`TARS: UNAVAILABLE (MCP client - no hooks)`" + `
- **Nothing ran before this message.** The boot layer arrived because boot was called. If a later
  message looks like the start of a new conversation, call boot again.
- **This connection is scoped to this seat.** boot, board, inbox, handoff and roster serve this seat
  only. Imports from outside this seat's folder are not loaded.
- **Writes you can make here:**
`)
	if teamPy {
		b.WriteString("  - `board_note(id, text)` adds a dated note to one of your own board rows.\n")
		b.WriteString("  - `gopher_set(challenge, response)` refreshes your own Gopher row. Run it at session start.\n")
	}
	b.WriteString("  - `inbox_mark_read(header)` marks your own inbox entry READ, after you have surfaced it.\n")
	b.WriteString(`- **Still unavailable:** status changes, new board rows, handoffs, ledger rows, other seats'
  files. Name each session-start step you skipped in the boot report; do not pretend it ran.
- **Firmware on demand.** Call firmware with no section for the topic index.
`)
	return b.String()
}

// scopedInstructions are the server instructions on a remote connection:
// they name the one seat and nothing else about the team.
func scopedInstructions(s team.Seat) string {
	return fmt.Sprintf("This server is an AI team's shared engine (ai-overmind). This connection is the seat %s. "+
		"Before replying to the first message, call boot (no arguments needed) and follow what it returns.", s.Name)
}

type boardNoteArgs struct {
	ID   string `json:"id" jsonschema:"mission ID of one of your own board rows, for example OPS-215"`
	Text string `json:"text" jsonschema:"the note; one line, up to 500 characters"`
}

type gopherArgs struct {
	Challenge string `json:"challenge" jsonschema:"your challenge line for this session"`
	Response  string `json:"response" jsonschema:"your response line for this session"`
}

type markReadArgs struct {
	Header string `json:"header" jsonschema:"the entry header exactly as the inbox tool returned it"`
}

// addWriteTools registers the remote seat's write tools. None of them takes
// a seat argument: the seat is always cfg.scope, re-resolved on every call.
func addWriteTools(s *mcp.Server, t *team.Team, cfg config) {
	scope := *cfg.scope

	if cfg.writer != nil {
		mcp.AddTool(s, &mcp.Tool{
			Name:        "board_note",
			Description: "Add a dated note to one of your own mission board rows (you own it or are assigned to it). Also stamps Last Touched. Use it to report progress or a result.",
		}, func(ctx context.Context, _ *mcp.CallToolRequest, in boardNoteArgs) (*mcp.CallToolResult, any, error) {
			id := strings.TrimSpace(in.ID)
			text := cleanField(in.Text, maxNoteRunes)
			if id == "" || text == "" {
				return nil, nil, errors.New("board_note needs an id and some text")
			}
			seat, err := currentScope(t, scope)
			if err != nil {
				return nil, nil, err
			}
			rows, err := t.Board(&seat, true)
			if err != nil {
				return nil, nil, redactErr(t, err)
			}
			var match string
			for _, r := range rows {
				if strings.EqualFold(strings.TrimSpace(r["ID"]), id) {
					match = strings.TrimSpace(r["ID"])
					break
				}
			}
			if match == "" {
				return nil, nil, fmt.Errorf("%s is not one of %s's board rows", id, seat.Name)
			}
			out, err := cfg.writer.Run(ctx, []string{"board", "note", match, text, "--as=" + seat.Name})
			if err != nil {
				return nil, nil, redactErr(t, err)
			}
			return textResult(out), nil, nil
		})

		mcp.AddTool(s, &mcp.Tool{
			Name:        "gopher_set",
			Description: "Refresh your own row in the Gopher registry with this session's challenge and response. The timestamp is stamped for you.",
		}, func(ctx context.Context, _ *mcp.CallToolRequest, in gopherArgs) (*mcp.CallToolResult, any, error) {
			ch := cleanField(in.Challenge, maxGopherRunes)
			re := cleanField(in.Response, maxGopherRunes)
			if ch == "" || re == "" {
				return nil, nil, errors.New("gopher_set needs a challenge and a response")
			}
			seat, err := currentScope(t, scope)
			if err != nil {
				return nil, nil, err
			}
			out, err := cfg.writer.Run(ctx, []string{"gopher", "set", seat.Name,
				"--challenge=" + ch, "--response=" + re, "--as=" + seat.Name})
			if err != nil {
				return nil, nil, redactErr(t, err)
			}
			return textResult(out), nil, nil
		})
	}

	mcp.AddTool(s, &mcp.Tool{
		Name:        "inbox_mark_read",
		Description: "Mark one of your own inbox entries READ once you have surfaced it. Pass its header exactly as the inbox tool returned it.",
	}, func(ctx context.Context, _ *mcp.CallToolRequest, in markReadArgs) (*mcp.CallToolResult, any, error) {
		seat, err := currentScope(t, scope)
		if err != nil {
			return nil, nil, err
		}
		view, err := t.Confined(seat)
		if err != nil {
			return nil, nil, redactErr(t, err)
		}
		n, err := view.MarkInboxRead(seat, in.Header)
		if err != nil {
			return nil, nil, redactErr(t, err)
		}
		if n == 0 {
			return textResult("Already READ; nothing changed."), nil, nil
		}
		return textResult(fmt.Sprintf("Marked %d entr%s READ.", n, map[bool]string{true: "y", false: "ies"}[n == 1])), nil, nil
	})
}
