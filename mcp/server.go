package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/url"
	"strings"

	"github.com/TuckerBrady/ai-overmind/mcp/firmware"
	"github.com/TuckerBrady/ai-overmind/mcp/team"
	"github.com/google/jsonschema-go/jsonschema"
	"github.com/modelcontextprotocol/go-sdk/mcp"
)

// runtimeNote closes every boot. It states what this runtime cannot do,
// because a seat must never imply a protection it does not have.
const runtimeNote = `---

## RUNTIME NOTE (from overmind-mcp)

This seat booted over MCP, not through the Claude Code plugin. What that means:

- **No hooks.** TARS is not running: no turn checkpoints, no inbox or delivery alerts. In the boot
  report, declare: ` + "`TARS: UNAVAILABLE (MCP client - no hooks)`" + `
- **Nothing ran before this message.** The boot layer arrived because boot was called. If a later
  message looks like the start of a new conversation, call boot again.
- **Reads are tools.** Use the board, inbox and handoff tools for the session-start steps. Steps that
  need a shell or a file write (Gopher registration, ledger rows, marking inbox entries READ) cannot
  run in this runtime yet. Name each one you skipped in the boot report; do not pretend it ran.
- **Firmware on demand.** The full doctrine is split into topics. Call firmware with no section for
  the topic index, then read the topics a task needs.
`

// config is what a server needs beyond the team itself.
type config struct {
	version     string // reported in the Engine line
	defaultSeat string // the seat a call with no seat resolves to
	pluginRoot  string // installed plugin folder, for the firmware hash check

	// scope, when set, locks the server to one seat: the remote mode, where
	// a bearer token decides the seat (REMOTE.md). Every tool serves that
	// seat only, imports stay inside its folder, and the write tools appear.
	scope *team.Seat
	// writer runs team.py for the write tools; nil leaves board_note and
	// gopher_set out.
	writer teamWriter
}

// errScoped is what a scoped server says about any seat but its own. It
// names no other seat, so the roster does not leak through an error.
func errScoped(s team.Seat) error {
	return fmt.Errorf("this connection is scoped to seat %s and can use no other seat", s.Name)
}

func newServer(t *team.Team, cfg config) (*mcp.Server, error) {
	defaultSeat := cfg.defaultSeat
	seats, err := t.Seats()
	if err != nil {
		return nil, err
	}
	instr := instructions(seats, defaultSeat)
	if cfg.scope != nil {
		instr = scopedInstructions(*cfg.scope)
	}
	s := mcp.NewServer(&mcp.Implementation{Name: "overmind", Title: "ai-overmind team engine", Version: cfg.version},
		&mcp.ServerOptions{Instructions: instr})

	scoped := cfg.scope != nil

	// seatOrDefault resolves a caller's seat argument. Scoped, the seat is
	// re-resolved on every call (currentScope), an empty name is that seat,
	// and any other seat is refused without saying which seats exist.
	seatOrDefault := func(name string) (team.Seat, error) {
		if scoped {
			cur, err := currentScope(t, *cfg.scope)
			if err != nil {
				return team.Seat{}, err
			}
			if strings.TrimSpace(name) == "" {
				return cur, nil
			}
			sv, err := t.Seat(name)
			if err != nil || sv.Folder != cur.Folder {
				return team.Seat{}, errScoped(cur)
			}
			return sv, nil
		}
		if strings.TrimSpace(name) == "" {
			name = defaultSeat
		}
		return t.Seat(name)
	}

	// viewFor is the team a seat's own files are read through. Scoped, it is
	// confined to the seat's folder, so a link from that folder to another
	// seat or to a "_" folder is refused.
	viewFor := func(seat team.Seat) (*team.Team, error) {
		if scoped {
			return t.Confined(seat)
		}
		return t, nil
	}

	mcp.AddTool(s, &mcp.Tool{
		Name:        "boot",
		Description: "Load a seat's boot layer: its BOOT.md with every @ import inlined, then a note on what this runtime cannot do. Call this first, before replying to anything, and follow what it returns.",
		InputSchema: seatSchema[seatArg](scoped),
	}, func(ctx context.Context, _ *mcp.CallToolRequest, in seatArg) (*mcp.CallToolResult, any, error) {
		seat, err := seatOrDefault(in.Seat)
		if err != nil {
			return nil, nil, redactErr(t, err)
		}
		text, err := bootText(t, cfg, seat)
		if err != nil {
			return nil, nil, redactErr(t, err)
		}
		return textResult(text), nil, nil
	})

	mcp.AddTool(s, &mcp.Tool{
		Name:        "roster",
		Description: "List every seat on the team: name, role and folder.",
	}, func(ctx context.Context, _ *mcp.CallToolRequest, _ struct{}) (*mcp.CallToolResult, any, error) {
		if scoped {
			cur, err := currentScope(t, *cfg.scope)
			if err != nil {
				return nil, nil, err
			}
			return jsonResult([]team.Seat{cur})
		}
		seats, err := t.Seats()
		if err != nil {
			return nil, nil, redactErr(t, err)
		}
		return jsonResult(seats)
	})

	mcp.AddTool(s, &mcp.Tool{
		Name:        "board",
		Description: "Read the Active table of the mission board. With a seat, only rows that seat owns or is assigned. COMPLETE rows are left out unless all is true.",
		InputSchema: seatSchema[boardArgs](scoped),
	}, func(ctx context.Context, _ *mcp.CallToolRequest, in boardArgs) (*mcp.CallToolResult, any, error) {
		var seat *team.Seat
		if scoped {
			sv, err := seatOrDefault(in.Seat)
			if err != nil {
				return nil, nil, err
			}
			seat = &sv
		} else if strings.TrimSpace(in.Seat) != "" {
			sv, err := t.Seat(in.Seat)
			if err != nil {
				return nil, nil, redactErr(t, err)
			}
			seat = &sv
		}
		rows, err := t.Board(seat, in.All)
		if err != nil {
			return nil, nil, redactErr(t, err)
		}
		if rows == nil {
			rows = []team.BoardRow{}
		}
		return jsonResult(rows)
	})

	mcp.AddTool(s, &mcp.Tool{
		Name:        "handoff",
		Description: "Read a seat's staged HANDOFF.md. Picks the newer of the folder-root and .auto-memory copies, and reports its WRITTEN and ACTIVATED stamps.",
		InputSchema: seatSchema[seatArg](scoped),
	}, func(ctx context.Context, _ *mcp.CallToolRequest, in seatArg) (*mcp.CallToolResult, any, error) {
		seat, err := seatOrDefault(in.Seat)
		if err != nil {
			return nil, nil, redactErr(t, err)
		}
		view, err := viewFor(seat)
		if err != nil {
			return nil, nil, redactErr(t, err)
		}
		h, err := view.Handoff(seat)
		if err != nil {
			return nil, nil, redactErr(t, err)
		}
		if h == nil {
			return textResult("No handoff staged for " + seat.Name + "."), nil, nil
		}
		return jsonResult(h)
	})

	mcp.AddTool(s, &mcp.Tool{
		Name:        "inbox",
		Description: "Read a seat's INBOX.md entries. An entry is unread when it is marked UNREAD or carries no READ tag.",
		InputSchema: seatSchema[inboxArgs](scoped),
	}, func(ctx context.Context, _ *mcp.CallToolRequest, in inboxArgs) (*mcp.CallToolResult, any, error) {
		seat, err := seatOrDefault(in.Seat)
		if err != nil {
			return nil, nil, redactErr(t, err)
		}
		view, err := viewFor(seat)
		if err != nil {
			return nil, nil, redactErr(t, err)
		}
		entries, err := view.Inbox(seat, in.UnreadOnly)
		if err != nil {
			return nil, nil, redactErr(t, err)
		}
		if entries == nil {
			entries = []team.InboxEntry{}
		}
		return jsonResult(entries)
	})

	mcp.AddTool(s, &mcp.Tool{
		Name:        "firmware",
		Description: "Read the Overmind firmware this server was built with. No section returns the table of contents; a section name (or part of one) returns that section.",
	}, func(ctx context.Context, _ *mcp.CallToolRequest, in firmwareArgs) (*mcp.CallToolResult, any, error) {
		if strings.TrimSpace(in.Section) == "" {
			var b strings.Builder
			b.WriteString("Firmware topic index (call firmware with a topic name to read one):\n")
			for _, sec := range firmware.Sections() {
				fmt.Fprintf(&b, "- %s\n", sec.Title)
			}
			return textResult(b.String()), nil, nil
		}
		sec, ok := firmware.Find(in.Section)
		if !ok {
			return nil, nil, fmt.Errorf("no firmware section matches %q; call firmware with no section for the list", in.Section)
		}
		return textResult(sec.Body), nil, nil
	})

	s.AddResourceTemplate(&mcp.ResourceTemplate{
		Name:        "seat-boot",
		Description: "A seat's boot layer, the same text the boot tool returns.",
		MIMEType:    "text/markdown",
		URITemplate: "overmind://seat/{seat}/boot",
	}, func(ctx context.Context, req *mcp.ReadResourceRequest) (*mcp.ReadResourceResult, error) {
		uri := req.Params.URI
		name, ok := strings.CutPrefix(uri, "overmind://seat/")
		name, ok2 := strings.CutSuffix(name, "/boot")
		if !ok || !ok2 {
			return nil, mcp.ResourceNotFoundError(uri)
		}
		if n, err := url.PathUnescape(name); err == nil {
			name = n
		}
		seat, err := seatOrDefault(name)
		if err != nil || strings.TrimSpace(name) == "" {
			return nil, mcp.ResourceNotFoundError(uri)
		}
		text, err := bootText(t, cfg, seat)
		if err != nil {
			return nil, err
		}
		return &mcp.ReadResourceResult{Contents: []*mcp.ResourceContents{{URI: uri, MIMEType: "text/markdown", Text: text}}}, nil
	})

	s.AddPrompt(&mcp.Prompt{
		Name:        "boot",
		Description: "Boot this conversation as a team seat.",
		Arguments:   []*mcp.PromptArgument{promptSeatArg(defaultSeat, scoped)},
	}, func(ctx context.Context, req *mcp.GetPromptRequest) (*mcp.GetPromptResult, error) {
		seat, err := seatOrDefault(req.Params.Arguments["seat"])
		if err != nil {
			return nil, redactErr(t, err)
		}
		text, err := bootText(t, cfg, seat)
		if err != nil {
			return nil, err
		}
		return &mcp.GetPromptResult{
			Description: "Boot layer for " + seat.Name,
			Messages: []*mcp.PromptMessage{{Role: "user", Content: &mcp.TextContent{
				Text: text + "\n\nYou are now booted as " + seat.Name + ". Run the session-start steps above with the overmind tools, then give the boot report.",
			}}},
		}, nil
	})

	if scoped {
		addWriteTools(s, t, cfg)
	}
	return s, nil
}

// errSeatGone is a scoped connection's answer once its seat has been
// retired, renamed or made ambiguous since the server started.
func errSeatGone(s team.Seat) error {
	return fmt.Errorf("seat %s is no longer on this team as configured; this connection refuses every call until the server is reconfigured", s.Name)
}

// currentScope re-resolves a scoped seat on every call, by its folder, and
// refuses when the seat is gone, its folder changed, or its name changed.
func currentScope(t *team.Team, scope team.Seat) (team.Seat, error) {
	cur, err := t.Seat(scope.Folder)
	if err != nil || cur.Folder != scope.Folder || cur.Name != scope.Name {
		return team.Seat{}, errSeatGone(scope)
	}
	return cur, nil
}

// seatSchema is an untyped nil (inferred as usual) unless scoped, where the
// seat argument's description stops suggesting any seat name. Tool.InputSchema
// is an any, so a typed nil pointer here would not count as unset.
func seatSchema[T any](scoped bool) any {
	if !scoped {
		return nil
	}
	s, err := jsonschema.For[T](nil)
	if err != nil {
		return nil
	}
	if p, ok := s.Properties["seat"]; ok {
		p.Description = "leave empty: this connection is scoped to one seat"
	}
	return s
}

func promptSeatArg(defaultSeat string, scoped bool) *mcp.PromptArgument {
	if scoped {
		return &mcp.PromptArgument{Name: "seat", Description: "leave empty: this connection is scoped to one seat"}
	}
	return &mcp.PromptArgument{Name: "seat", Description: "Seat name, for example Overmind", Required: defaultSeat == ""}
}

type seatArg struct {
	Seat string `json:"seat,omitempty" jsonschema:"seat name, for example Overmind; defaults to the server's --seat"`
}

type boardArgs struct {
	Seat string `json:"seat,omitempty" jsonschema:"only rows this seat owns or is assigned"`
	All  bool   `json:"all,omitempty" jsonschema:"include COMPLETE rows"`
}

type inboxArgs struct {
	Seat       string `json:"seat,omitempty" jsonschema:"seat name; defaults to the server's --seat"`
	UnreadOnly bool   `json:"unread_only,omitempty" jsonschema:"return only unread entries"`
}

type firmwareArgs struct {
	Section string `json:"section,omitempty" jsonschema:"section title or part of one; empty for the table of contents"`
}

func instructions(seats []team.Seat, defaultSeat string) string {
	names := make([]string, len(seats))
	for i, s := range seats {
		names[i] = s.Name
	}
	var b strings.Builder
	b.WriteString("This server is an AI team's shared engine (ai-overmind). ")
	if defaultSeat != "" {
		fmt.Fprintf(&b, "This conversation is the seat %s. Before replying to the user's first message, call boot with seat %q and follow what it returns. ", defaultSeat, defaultSeat)
	} else {
		// No default seat: the server may be loaded into every conversation a
		// client opens, so it must not turn an ordinary chat into a seat.
		b.WriteString("If this conversation belongs to one of the team's seats (the project instructions or the user name the seat, or the user asks to boot one), call boot with that seat before replying, and follow what it returns. Otherwise leave these tools alone. ")
	}
	fmt.Fprintf(&b, "Seats: %s.", strings.Join(names, ", "))
	return b.String()
}

// bootText is the seat's boot layer, the runtime note, then the firmware
// identity (CONTRACT 7.7): an optional WARNING line, and the Engine line
// last. The whole text stays inside team.MaxOutputBytes.
func bootText(t *team.Team, cfg config, seat team.Seat) (string, error) {
	boot, note := "", runtimeNote
	var err error
	if cfg.scope != nil {
		boot, err = t.BootWithin(seat)
		note = remoteRuntimeNote(cfg.writer != nil)
	} else {
		boot, err = t.Boot(seat)
	}
	if err != nil {
		return "", redactErr(t, err)
	}
	tail := "\n\n" + note + "\n" + engineLines(cfg)
	return team.Cap(strings.TrimRight(boot, "\n"), team.MaxOutputBytes-len(tail)) + tail, nil
}

// engineLines renders the 7.7 identity block. With a plugin root, a
// firmware hash that differs from the embedded one adds the WARNING line
// directly before the Engine line. A plugin root that cannot be hashed is
// reported on stderr, never in the boot text.
func engineLines(cfg config) string {
	mine := firmware.Hash()[:12]
	var b strings.Builder
	if cfg.pluginRoot != "" {
		theirs, err := firmware.HashDir(cfg.pluginRoot)
		switch {
		case err != nil:
			log.Printf("overmind-mcp: cannot hash the plugin firmware under --plugin-root: %v", err)
		case theirs[:12] != mine:
			fmt.Fprintf(&b, "WARNING: installed plugin firmware sha256 %s differs from this server's %s. Rebuild or update overmind-mcp.\n", theirs[:12], mine)
		}
	}
	fmt.Fprintf(&b, "Engine: overmind-mcp %s, firmware sha256 %s.\n", cfg.version, mine)
	return b.String()
}

// redactErr keeps the team root's absolute path out of every tool error.
func redactErr(t *team.Team, err error) error {
	if err == nil {
		return nil
	}
	if msg := t.Redact(err.Error()); msg != err.Error() {
		return errors.New(msg)
	}
	return err
}

func textResult(s string) *mcp.CallToolResult {
	return &mcp.CallToolResult{Content: []mcp.Content{&mcp.TextContent{Text: team.Cap(s, team.MaxOutputBytes)}}}
}

func jsonResult(v any) (*mcp.CallToolResult, any, error) {
	b, err := json.MarshalIndent(v, "", "  ")
	if err != nil {
		return nil, nil, err
	}
	return textResult(string(b)), nil, nil
}
