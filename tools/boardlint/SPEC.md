# boardlint — SPEC (OPS-216 race, locked 2026-11-28 by T-Bot)

A standalone Go checker for a team's `MISSION_BOARD.md`, so any seat (including remote seats with
no Python) can run the board doctor. Standard library only. No network. No file writes.

The key words MUST, MUST NOT and SHOULD are as in RFC 2119.

## Layout

- `tools/boardlint/go.mod`: module `github.com/TuckerBrady/ai-overmind/tools/boardlint`, `go 1.22`.
- `tools/boardlint/boardlint.go`: package `boardlint` (the library).
- `tools/boardlint/cmd/boardlint/main.go`: the CLI.
- `tools/boardlint/boardlint_test.go`: provided by T-Bot. MUST NOT be edited by the builder.
  The builder MAY add tests in a separate file.

## Library API (exact)

```go
type Finding struct {
    ID      string // the row's ID cell as written (trimmed); "" for a board-level finding
    Rule    string // one of the rule codes below
    Message string // human-readable, free text, MUST NOT be empty
}

func Lint(board string, now time.Time) []Finding
```

`Lint` MUST return a non-nil empty slice when there are no findings.

## Parsing

1. The **Active section** starts at the line `## Active` (exact, after trimming trailing spaces)
   and ends at the next line starting with `## ` or at end of input. Only rows inside it are
   checked. If there is no Active section, `Lint` returns one finding: Rule `NO_ACTIVE_SECTION`,
   ID `""`.
2. The first table row in the section whose cells include `ID` is the **header row**. Columns are
   found by header name, not position. Needed headers: `ID`, `Status`, `Blocker`, `Last Touched`.
   If any is missing, return one finding: Rule `BAD_HEADER`, ID `""`, and nothing else.
3. The line after the header row is the separator (`|---|...`) and is skipped. Every following
   line that starts with `|` is a **row**, until the first line that does not start with `|`
   (a blank line or prose ends the table).
4. Cells are split on `|`, except an escaped pipe `\|` belongs to the cell. The leading and
   trailing empty pieces from the outer pipes are dropped. Each cell is trimmed of spaces.
5. A row with fewer cells than the header is padded with empty cells.
6. **Status value:** remove every `*` from the Status cell, then trim. Compare case-sensitively.

## Rules (checked per row, in this order)

| Code | Fires when |
|---|---|
| `BAD_ID` | The ID cell does not match `^[A-Z]{2,5}-[0-9]{3,4}$` (after removing `*` and trimming). |
| `DUP_ID` | The ID (after removing `*` and trimming) already appeared on an earlier row. Fires on each later occurrence, not the first. |
| `BAD_STATUS` | The status value is not exactly one of `QUEUED`, `ACTIVE`, `BLOCKED`, `REVIEW`, `COMPLETE`. |
| `BLOCKED_NO_REASON` | Status is `BLOCKED` and the Blocker cell is empty. |
| `BAD_DATE` | Status is not `COMPLETE` and Last Touched is empty or does not parse as `2006-01-02 15:04` or `2006-01-02` (local time of `now`'s location). |
| `STALE` | Status is not `COMPLETE`, the date parses, and `now` minus Last Touched is strictly more than 7 × 24 hours. |

A row MAY produce several findings; they appear in the table order above. Rows are reported in
board order. COMPLETE rows are checked by `BAD_ID`, `DUP_ID` and `BAD_STATUS` only.

## CLI

`boardlint [-now "2006-01-02 15:04"] <path>`

- Reads the file, calls `Lint` (with `-now` parsed in local time, default `time.Now()`).
- Prints one line per finding: `RULE<TAB>ID<TAB>Message`.
- Exit code 0 when there are no findings, 1 when there are, 2 on a usage or read error
  (message on stderr).

## Done means

- `cd tools/boardlint && go vet ./... && go test ./...` passes.
- No dependency outside the standard library. No edits outside `tools/boardlint/`.
- A pull request into `master` titled `feat(OPS-216): boardlint <builder>` and left open. Never merge.
