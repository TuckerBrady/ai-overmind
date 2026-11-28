// Command boardlint lints a MISSION_BOARD.md file.
//
// Usage: boardlint [-now "2006-01-02 15:04"] <path>
//
// It prints one line per finding as RULE<TAB>ID<TAB>Message and exits 0 when
// there are no findings, 1 when there are, and 2 on a usage or read error.
package main

import (
	"flag"
	"fmt"
	"io"
	"os"
	"time"

	"github.com/TuckerBrady/ai-overmind/tools/boardlint"
)

const nowLayout = "2006-01-02 15:04"

func main() {
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr))
}

func run(args []string, stdout, stderr io.Writer) int {
	fs := flag.NewFlagSet("boardlint", flag.ContinueOnError)
	fs.SetOutput(stderr)
	nowFlag := fs.String("now", "", "reference time, \"2006-01-02 15:04\" in local time (default: current time)")
	fs.Usage = func() {
		fmt.Fprintln(stderr, "usage: boardlint [-now \"2006-01-02 15:04\"] <path>")
		fs.PrintDefaults()
	}

	// Allow the flag before or after the path.
	var paths []string
	rest := args
	for {
		if err := fs.Parse(rest); err != nil {
			return 2
		}
		rest = fs.Args()
		if len(rest) == 0 {
			break
		}
		paths = append(paths, rest[0])
		rest = rest[1:]
		if len(rest) == 0 {
			break
		}
	}
	if len(paths) != 1 {
		fmt.Fprintln(stderr, "boardlint: expected exactly one path")
		fs.Usage()
		return 2
	}

	now := time.Now()
	if *nowFlag != "" {
		t, err := time.ParseInLocation(nowLayout, *nowFlag, time.Local)
		if err != nil {
			fmt.Fprintf(stderr, "boardlint: invalid -now %q: want \"2006-01-02 15:04\"\n", *nowFlag)
			return 2
		}
		now = t
	}

	data, err := os.ReadFile(paths[0])
	if err != nil {
		fmt.Fprintf(stderr, "boardlint: %v\n", err)
		return 2
	}

	findings := boardlint.Lint(string(data), now)
	for _, f := range findings {
		fmt.Fprintf(stdout, "%s\t%s\t%s\n", f.Rule, f.ID, f.Message)
	}
	if len(findings) > 0 {
		return 1
	}
	return 0
}
