// Command boardlint checks a MISSION_BOARD.md.
package main

import (
	"flag"
	"fmt"
	"os"
	"time"

	"github.com/TuckerBrady/ai-overmind/tools/boardlint"
)

func main() {
	fs := flag.NewFlagSet("boardlint", flag.ContinueOnError)
	nowStr := fs.String("now", "", "override current time, format 2006-01-02 15:04")
	if err := fs.Parse(os.Args[1:]); err != nil {
		os.Exit(2)
	}
	if fs.NArg() != 1 {
		fmt.Fprintln(os.Stderr, "usage: boardlint [-now \"2006-01-02 15:04\"] <path>")
		os.Exit(2)
	}
	now := time.Now()
	if *nowStr != "" {
		t, err := time.ParseInLocation("2006-01-02 15:04", *nowStr, time.Local)
		if err != nil {
			fmt.Fprintln(os.Stderr, "boardlint: bad -now value:", err)
			os.Exit(2)
		}
		now = t
	}
	data, err := os.ReadFile(fs.Arg(0))
	if err != nil {
		fmt.Fprintln(os.Stderr, "boardlint:", err)
		os.Exit(2)
	}
	findings := boardlint.Lint(string(data), now)
	for _, f := range findings {
		fmt.Printf("%s\t%s\t%s\n", f.Rule, f.ID, f.Message)
	}
	if len(findings) > 0 {
		os.Exit(1)
	}
}
