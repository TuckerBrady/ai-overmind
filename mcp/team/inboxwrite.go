package team

import (
	"bytes"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
)

// inboxMu serialises MarkInboxRead within this process. Other writers (seats
// editing INBOX.md by hand) are caught by the re-read before the rename.
var inboxMu sync.Mutex

// ErrNoSuchEntry is returned when no inbox entry has the given header.
var ErrNoSuchEntry = errors.New("no inbox entry with that header")

// MarkInboxRead marks every entry of the seat's INBOX.md whose header
// (the text after "## ", trimmed, exactly as Inbox returns it) equals header
// as READ. It returns how many entries changed; an entry already READ is
// left alone and not counted. Entry detection is Inbox's own: "## " lines
// outside code fences. The file is rewritten through a temp file and a
// rename, and only the matching header lines change.
func (t *Team) MarkInboxRead(s Seat, header string) (int, error) {
	header = strings.TrimSpace(header)
	if header == "" {
		return 0, errors.New("empty header")
	}
	inboxMu.Lock()
	defer inboxMu.Unlock()
	real, err := t.resolve(t.seatFile(s, "INBOX.md"))
	if err != nil {
		return 0, err
	}
	for attempt := 0; attempt < 3; attempt++ {
		orig, err := os.ReadFile(real)
		if err != nil {
			return 0, t.redactErr(err)
		}
		if len(orig) > MaxFileBytes {
			return 0, fmt.Errorf("INBOX.md is over %d bytes; not rewritten", MaxFileBytes)
		}
		out, found, changed := markRead(orig, header)
		if found == 0 {
			return 0, fmt.Errorf("%w: %q", ErrNoSuchEntry, header)
		}
		if changed == 0 {
			return 0, nil
		}
		ok, err := t.replaceIfUnchanged(real, orig, out)
		if err != nil {
			return 0, err
		}
		if ok {
			return changed, nil
		}
	}
	return 0, errors.New("INBOX.md kept changing while it was being marked; try again")
}

// replaceIfUnchanged writes out beside path and renames it over path, unless
// path no longer holds orig, in which case it reports false.
func (t *Team) replaceIfUnchanged(path string, orig, out []byte) (bool, error) {
	info, err := os.Stat(path)
	if err != nil {
		return false, t.redactErr(err)
	}
	tmp, err := os.CreateTemp(filepath.Dir(path), ".INBOX.md.*.tmp")
	if err != nil {
		return false, t.redactErr(err)
	}
	tmpName := tmp.Name()
	defer os.Remove(tmpName)
	if _, err := tmp.Write(out); err != nil {
		tmp.Close()
		return false, t.redactErr(err)
	}
	if err := tmp.Close(); err != nil {
		return false, t.redactErr(err)
	}
	_ = os.Chmod(tmpName, info.Mode().Perm())
	now, err := os.ReadFile(path)
	if err != nil {
		return false, t.redactErr(err)
	}
	if !bytes.Equal(now, orig) {
		return false, nil
	}
	if err := os.Rename(tmpName, path); err != nil {
		return false, t.redactErr(err)
	}
	return true, nil
}

// markRead rewrites the matching header lines of an inbox. found counts
// matching entries, changed those that were not READ yet. Line endings are
// kept as they were.
func markRead(src []byte, header string) (out []byte, found, changed int) {
	lines := bytes.SplitAfter(src, []byte("\n"))
	inFence := false
	for i, raw := range lines {
		line := string(raw)
		body := strings.TrimRight(line, "\r\n")
		ending := line[len(body):]
		if strings.HasPrefix(strings.TrimSpace(body), "```") {
			inFence = !inFence
		}
		if inFence || !strings.HasPrefix(body, "## ") {
			continue
		}
		h := strings.TrimSpace(body[3:])
		if h != header {
			continue
		}
		found++
		if EntryRead(h) {
			continue
		}
		lines[i] = []byte("## " + readHeader(h) + ending)
		changed++
	}
	return bytes.Join(lines, nil), found, changed
}

// readHeader turns an unread header into a READ one under amendment A-8:
// the first segment whose first token is UNREAD has that token changed to
// READ (brackets kept); a header with no status token gets " — READ".
func readHeader(h string) string {
	starts := []int{0}
	for _, m := range headerSegments.FindAllStringIndex(h, -1) {
		starts = append(starts, m[1])
	}
	for _, st := range starts {
		seg := h[st:]
		lead := len(seg) - len(strings.TrimLeft(seg, " \t"))
		fields := strings.Fields(seg)
		if len(fields) == 0 {
			continue
		}
		tok := fields[0]
		switch strings.Trim(tok, "[]") {
		case "READ":
			return h
		case "UNREAD":
			at := st + lead + strings.Index(tok, "UNREAD")
			return h[:at] + "READ" + h[at+len("UNREAD"):]
		}
	}
	return h + " — READ"
}
