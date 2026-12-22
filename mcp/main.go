// Command overmind-mcp serves an ai-overmind team root over the Model Context
// Protocol on stdio, so any MCP client can boot a seat and read the team's
// shared state without the Claude Code plugin.
//
//	overmind-mcp --root "C:\path\to\AI Team" [--seat Overmind] [--plugin-root DIR]
//
// With --http it serves remote seats instead: Streamable HTTP, one bearer
// token per seat, each connection scoped to its token's seat (REMOTE.md).
//
//	overmind-mcp --root DIR --http 127.0.0.1:8765 --remote remote.json
//	overmind-mcp --issue-token nolan-mcp/Rook [--seat Rook]
package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"os"
	"os/signal"

	"github.com/TuckerBrady/ai-overmind/mcp/team"
	"github.com/modelcontextprotocol/go-sdk/mcp"
)

// version is set at build time with -ldflags "-X main.version=...".
var version = "dev"

func main() {
	// stdout carries the protocol; every diagnostic goes to stderr.
	log.SetOutput(os.Stderr)
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt)
	defer stop()
	if err := run(ctx, os.Args[1:], os.Stdout, &mcp.StdioTransport{}); err != nil {
		log.Fatal(err)
	}
}

// run parses the flags, opens the team and serves it on tr until the client
// disconnects, or, in remote mode, over HTTP until ctx is done.
func run(ctx context.Context, args []string, out io.Writer, tr mcp.Transport) error {
	fs := flag.NewFlagSet("overmind-mcp", flag.ContinueOnError)
	fs.SetOutput(os.Stderr)
	root := fs.String("root", os.Getenv("OVERMIND_ROOT"), "team root folder (default $OVERMIND_ROOT)")
	seat := fs.String("seat", os.Getenv("OVERMIND_SEAT"), "default seat for this client (default $OVERMIND_SEAT); with --issue-token, the credential's user name")
	pluginRoot := fs.String("plugin-root", os.Getenv("OVERMIND_PLUGIN_ROOT"),
		"installed ai-overmind plugin folder; boot warns when its firmware differs from this server's (default $OVERMIND_PLUGIN_ROOT)")
	showVersion := fs.Bool("version", false, "print the version and exit")
	httpAddr := fs.String("http", "", "serve remote seats over Streamable HTTP on this loopback address, for example 127.0.0.1:8765 (needs --remote)")
	remotePath := fs.String("remote", "", "remote seats config: the seats, where each token lives, allowed hosts (see REMOTE.md)")
	issue := fs.String("issue-token", "", "make a bearer token, store it in Windows Credential Manager under this target name, print it once, and exit")
	if err := fs.Parse(args); err != nil {
		if errors.Is(err, flag.ErrHelp) {
			return nil
		}
		return err
	}
	if *showVersion {
		fmt.Fprintln(out, "overmind-mcp", version)
		return nil
	}
	if *issue != "" {
		return issueToken(out, *issue, *seat)
	}
	if (*httpAddr == "") != (*remotePath == "") {
		return errors.New("--http and --remote go together: remote mode always needs its seats and their tokens")
	}

	t, err := team.Open(*root)
	if err != nil {
		return err
	}
	if *httpAddr != "" {
		// --seat is ignored here: each token's seat comes from --remote.
		cfg := config{version: version, pluginRoot: *pluginRoot}
		return serveRemote(ctx, t, cfg, *httpAddr, *remotePath, log.New(os.Stderr, "", 0))
	}
	if *seat != "" {
		if _, err := t.Seat(*seat); err != nil {
			return err
		}
	}
	s, err := newServer(t, config{version: version, defaultSeat: *seat, pluginRoot: *pluginRoot})
	if err != nil {
		return err
	}
	return s.Run(ctx, tr)
}
