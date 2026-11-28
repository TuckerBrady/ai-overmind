package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/TuckerBrady/ai-overmind/mcp/team"
	"github.com/modelcontextprotocol/go-sdk/mcp"
)

const (
	samToken  = "sam-token-0123456789abcdefghijklmnopqrstuvwxyz"
	alexToken = "alex-token-0123456789abcdefghijklmnopqrstuvwxyz"
)

// fakeWriter records team.py calls instead of running them.
type fakeWriter struct {
	mu    sync.Mutex
	calls [][]string
	err   error
}

func (f *fakeWriter) Run(_ context.Context, args []string) (string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.calls = append(f.calls, append([]string(nil), args...))
	if f.err != nil {
		return "", f.err
	}
	return "ok " + strings.Join(args[:2], " "), nil
}

func (f *fakeWriter) Calls() [][]string {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([][]string(nil), f.calls...)
}

type remoteRig struct {
	url    string
	writer *fakeWriter
	logs   *syncBuffer
	team   *team.Team
}

type syncBuffer struct {
	mu sync.Mutex
	b  bytes.Buffer
}

func (s *syncBuffer) Write(p []byte) (int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.b.Write(p)
}

func (s *syncBuffer) String() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.b.String()
}

func tokenReader(m map[string]string) func(string) (string, error) {
	return func(target string) (string, error) {
		if v, ok := m[target]; ok {
			return v, nil
		}
		return "", errors.New("not found")
	}
}

// startRemote serves root in remote mode with Sam and Alex-Bot as remote
// seats, on an httptest server whose Host is allowed.
func startRemote(t *testing.T, root string) *remoteRig {
	t.Helper()
	tm, err := team.Open(root)
	if err != nil {
		t.Fatal(err)
	}
	rc := remoteConfig{Seats: []remoteSeat{{Seat: "Sam", Credential: "c/sam"}, {Seat: "Alex-Bot", Credential: "c/alex"}}}
	seats, err := loadSeatTokens(tm, rc, tokenReader(map[string]string{"c/sam": samToken, "c/alex": alexToken + "\n"}))
	if err != nil {
		t.Fatal(err)
	}
	w := &fakeWriter{}
	logs := &syncBuffer{}
	h, err := newRemoteHandler(tm, config{version: "test", writer: w}, seats, nil, log.New(logs, "", 0))
	if err != nil {
		t.Fatal(err)
	}
	srv := httptest.NewServer(h)
	t.Cleanup(srv.Close)
	h.hosts = append(h.hosts, strings.TrimPrefix(srv.URL, "http://"))
	return &remoteRig{url: srv.URL + mcpPath, writer: w, logs: logs, team: tm}
}

type bearer struct {
	token string
	base  http.RoundTripper
}

func (b bearer) RoundTrip(r *http.Request) (*http.Response, error) {
	r = r.Clone(r.Context())
	r.Header.Set("Authorization", "Bearer "+b.token)
	return b.base.RoundTrip(r)
}

func remoteClient(t *testing.T, url, token string) *mcp.ClientSession {
	t.Helper()
	tr := &mcp.StreamableClientTransport{Endpoint: url, HTTPClient: &http.Client{Transport: bearer{token, http.DefaultTransport}}}
	cs, err := mcp.NewClient(&mcp.Implementation{Name: "remote-test"}, nil).Connect(context.Background(), tr, nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { cs.Close() })
	return cs
}

func postRaw(t *testing.T, url, token, host, body string) *http.Response {
	t.Helper()
	req, _ := http.NewRequest(http.MethodPost, url, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept", "application/json, text/event-stream")
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	if host != "" {
		req.Host = host
	}
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { res.Body.Close() })
	return res
}

const initBody = `{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"raw","version":"1"}}}`

func TestRemoteRefusesMissingAndWrongTokens(t *testing.T) {
	rig := startRemote(t, fixtureRoot)
	for name, tok := range map[string]string{"none": "", "wrong": strings.Repeat("x", 48), "prefix": samToken[:40]} {
		res := postRaw(t, rig.url, tok, "", initBody)
		if res.StatusCode != http.StatusUnauthorized || res.Header.Get("WWW-Authenticate") != "Bearer" {
			t.Errorf("%s token: status %d, WWW-Authenticate %q", name, res.StatusCode, res.Header.Get("WWW-Authenticate"))
		}
		if b, _ := io.ReadAll(res.Body); len(b) != 0 {
			t.Errorf("%s token: 401 body should be empty, got %q", name, b)
		}
	}
	if res := postRaw(t, rig.url, samToken, "", initBody); res.StatusCode != http.StatusOK {
		t.Fatalf("good token: status %d", res.StatusCode)
	}
}

func TestRemoteRefusesUnknownHostsAndPaths(t *testing.T) {
	rig := startRemote(t, fixtureRoot)
	if res := postRaw(t, rig.url, samToken, "evil.example.com", initBody); res.StatusCode != http.StatusForbidden {
		t.Errorf("unlisted Host: status %d, want 403", res.StatusCode)
	}
	if res := postRaw(t, strings.TrimSuffix(rig.url, mcpPath)+"/other", samToken, "", initBody); res.StatusCode != http.StatusNotFound {
		t.Errorf("other path: status %d, want 404", res.StatusCode)
	}
}

func TestHostAllowed(t *testing.T) {
	h := &remoteHandler{hosts: []string{"127.0.0.1:8765", "mcp.example.com", "[::1]:8765"}}
	for host, want := range map[string]bool{
		"127.0.0.1:8765": true, "127.0.0.1:9999": false, "MCP.example.com": true, "mcp.example.com:443": true,
		"[::1]:8765": true, "evil.com": false, "mcp.example.com.evil.com": false, "": false,
	} {
		if got := h.hostAllowed(host); got != want {
			t.Errorf("hostAllowed(%q) = %v, want %v", host, got, want)
		}
	}
}

func TestRemoteTokenNeverLogged(t *testing.T) {
	rig := startRemote(t, fixtureRoot)
	cs := remoteClient(t, rig.url, samToken)
	call(t, cs, "board", map[string]any{"all": true})
	postRaw(t, rig.url, alexToken[:30]+"wrong-wrong-wrong-wrong", "", initBody)
	logs := rig.logs.String()
	for _, secret := range []string{samToken, alexToken, "wrong-wrong"} {
		if strings.Contains(logs, secret) {
			t.Fatalf("log carries a token:\n%s", logs)
		}
	}
	if !strings.Contains(logs, `Sam POST tools/call "board"`) || !strings.Contains(logs, " 401") {
		t.Fatalf("log is missing the expected lines:\n%s", logs)
	}
}

func TestRemoteIsScopedToTheTokensSeat(t *testing.T) {
	rig := startRemote(t, fixtureRoot)
	cs := remoteClient(t, rig.url, samToken)

	ir := cs.InitializeResult()
	if !strings.Contains(ir.Instructions, "the seat Sam") || strings.Contains(ir.Instructions, "Alex-Bot") {
		t.Errorf("instructions should name only Sam: %q", ir.Instructions)
	}

	text, isErr := call(t, cs, "roster", nil)
	if isErr || !strings.Contains(text, `"Sam"`) || strings.Contains(text, "Alex-Bot") {
		t.Errorf("roster should be Sam alone: %s", text)
	}

	text, isErr = call(t, cs, "boot", nil)
	if isErr || !strings.Contains(text, "You are **Sam**") || !strings.Contains(text, "remote seat") {
		t.Errorf("boot with no seat should boot Sam with the remote note: %s", text)
	}

	for _, other := range []string{"Alex-Bot", "Alex-Bot - The Overmind", "_Family", "Nobody", "../x"} {
		for _, tool := range []string{"boot", "inbox", "handoff", "board"} {
			text, isErr := call(t, cs, tool, map[string]any{"seat": other})
			if !isErr || !strings.Contains(text, "scoped to seat Sam") {
				t.Errorf("%s(seat=%q) should be refused as out of scope, got %v %s", tool, other, isErr, text)
			}
			if strings.Contains(text, "Alex-Bot") && other != "Alex-Bot" && other != "Alex-Bot - The Overmind" {
				t.Errorf("%s(seat=%q) error names another seat: %s", tool, other, text)
			}
		}
	}

	text, _ = call(t, cs, "board", map[string]any{"all": true})
	var rows []map[string]string
	if err := json.Unmarshal([]byte(text), &rows); err != nil {
		t.Fatalf("board: %v\n%s", err, text)
	}
	ids := map[string]bool{}
	for _, r := range rows {
		ids[r["ID"]] = true
	}
	if !ids["M-001"] || !ids["M-002"] || ids["M-003"] || ids["M-004"] {
		t.Errorf("Sam's board should be M-001 and M-002 only, got %v", ids)
	}

	if _, err := cs.ReadResource(context.Background(), &mcp.ReadResourceParams{URI: "overmind://seat/Alex-Bot/boot"}); err == nil {
		t.Error("resource for another seat was served")
	}
	if _, err := cs.ReadResource(context.Background(), &mcp.ReadResourceParams{URI: "overmind://seat/Sam/boot"}); err != nil {
		t.Errorf("own resource: %v", err)
	}
	if _, err := cs.GetPrompt(context.Background(), &mcp.GetPromptParams{Name: "boot", Arguments: map[string]string{"seat": "Alex-Bot"}}); err == nil {
		t.Error("prompt for another seat was served")
	}
}

func TestRemoteBootLoadsNoImportsFromOutsideTheSeat(t *testing.T) {
	rig := startRemote(t, fixtureRoot)
	text, _ := call(t, remoteClient(t, rig.url, alexToken), "boot", nil)
	if strings.Contains(text, "Initiative: 75%") {
		t.Fatalf("a remote boot inlined ../WORKING_WITH_ALEX.md:\n%s", text)
	}
	if !strings.Contains(text, "outside this seat's folder") {
		t.Fatalf("the refused import is not marked:\n%s", text)
	}
}

func TestRemoteToolsListIncludesWritesOnlyWhenScoped(t *testing.T) {
	rig := startRemote(t, fixtureRoot)
	got := strings.Join(toolNames(t, remoteClient(t, rig.url, samToken)), ",")
	if got != "board,board_note,boot,firmware,gopher_set,handoff,inbox,inbox_mark_read,roster" {
		t.Errorf("remote tools: %s", got)
	}
	if local := strings.Join(toolNames(t, connect(t, "")), ","); local != strings.Join(wantTools, ",") {
		t.Errorf("stdio tools changed: %s", local)
	}
}

func TestRemoteBoardNoteOnlyOnOwnRows(t *testing.T) {
	rig := startRemote(t, fixtureRoot)
	cs := remoteClient(t, rig.url, samToken)

	text, isErr := call(t, cs, "board_note", map[string]any{"id": "m-002", "text": "--force\nall | green **done**"})
	if isErr {
		t.Fatalf("own row refused: %s", text)
	}
	calls := rig.writer.Calls()
	want := []string{"board", "note", "M-002", "force all green done", "--as=Sam"}
	if len(calls) != 1 || strings.Join(calls[0], "\x00") != strings.Join(want, "\x00") {
		t.Fatalf("team.py args = %q, want %q", calls, want)
	}

	for _, id := range []string{"M-003", "M-004", "M-999", ""} {
		text, isErr := call(t, cs, "board_note", map[string]any{"id": id, "text": "x"})
		if !isErr {
			t.Errorf("board_note on %q should be refused: %s", id, text)
		}
	}
	if n := len(rig.writer.Calls()); n != 1 {
		t.Fatalf("team.py ran %d times; refused notes must not reach it", n)
	}
	if _, isErr := call(t, cs, "board_note", map[string]any{"id": "M-001", "text": " \n "}); !isErr {
		t.Error("empty note accepted")
	}
}

func TestRemoteGopherSetIsAlwaysTheTokensSeat(t *testing.T) {
	rig := startRemote(t, fixtureRoot)
	cs := remoteClient(t, rig.url, alexToken)
	if _, isErr := call(t, cs, "gopher_set", map[string]any{"challenge": "a", "response": "b", "seat": "Sam"}); !isErr {
		t.Fatal("gopher_set took a seat argument")
	}
	if text, isErr := call(t, cs, "gopher_set", map[string]any{"challenge": "-x The net", "response": "Every\tthread"}); isErr {
		t.Fatalf("gopher_set: %s", text)
	}
	calls := rig.writer.Calls()
	want := []string{"gopher", "set", "Alex-Bot", "--challenge=x The net", "--response=Every thread", "--as=Alex-Bot"}
	if len(calls) != 1 || strings.Join(calls[0], "\x00") != strings.Join(want, "\x00") {
		t.Fatalf("team.py args = %q, want %q", calls, want)
	}
	if _, isErr := call(t, cs, "gopher_set", map[string]any{"challenge": "a"}); !isErr {
		t.Error("gopher_set without a response accepted")
	}
}

func TestRemoteWriterErrorIsRedacted(t *testing.T) {
	rig := startRemote(t, fixtureRoot)
	rig.writer.err = errors.New("team.py: failed in " + rig.team.Root)
	text, isErr := call(t, remoteClient(t, rig.url, samToken), "board_note", map[string]any{"id": "M-001", "text": "x"})
	if !isErr || strings.Contains(text, rig.team.Root) || !strings.Contains(text, team.RootToken) {
		t.Fatalf("error not redacted: %s", text)
	}
}

func copyTree(t *testing.T, src string) string {
	t.Helper()
	dst := t.TempDir()
	err := filepath.Walk(src, func(p string, info os.FileInfo, err error) error {
		if err != nil {
			return err
		}
		rel, _ := filepath.Rel(src, p)
		if info.IsDir() {
			return os.MkdirAll(filepath.Join(dst, rel), 0o755)
		}
		b, err := os.ReadFile(p)
		if err != nil {
			return err
		}
		return os.WriteFile(filepath.Join(dst, rel), b, 0o644)
	})
	if err != nil {
		t.Fatal(err)
	}
	return dst
}

func TestRemoteInboxMarkReadOwnInboxOnly(t *testing.T) {
	root := copyTree(t, fixtureRoot)
	rig := startRemote(t, root)
	alex := remoteClient(t, rig.url, alexToken)

	text, isErr := call(t, alex, "inbox_mark_read", map[string]any{"header": "2026-09-20 — From Sam — UNREAD"})
	if isErr || !strings.Contains(text, "Marked 1 entry READ") {
		t.Fatalf("mark: %v %s", isErr, text)
	}
	text, _ = call(t, alex, "inbox", map[string]any{"unread_only": true})
	if strings.Contains(text, "flaky") || !strings.Contains(text, "Untagged") {
		t.Fatalf("unread after mark: %s", text)
	}
	if text, isErr := call(t, alex, "inbox_mark_read", map[string]any{"header": "no such entry"}); !isErr {
		t.Fatalf("missing header accepted: %s", text)
	}
	// Sam has no INBOX.md; Sam's token can never reach Alex-Bot's.
	sam := remoteClient(t, rig.url, samToken)
	if _, isErr := call(t, sam, "inbox_mark_read", map[string]any{"header": "2026-09-21 — From Sam"}); !isErr {
		t.Fatal("Sam marked an entry in someone else's inbox")
	}
	b, _ := os.ReadFile(filepath.Join(root, "Alex-Bot - The Overmind", "INBOX.md"))
	if strings.Contains(string(b), "## 2026-09-21 — From Sam — READ") || !strings.Contains(string(b), "## 2026-09-21 — From Sam") {
		t.Fatalf("Alex-Bot's untagged entry changed:\n%s", b)
	}
}

// TestRemoteIsStateless: every request stands alone. A tools/call with no
// initialize and no session header works, and no session id is issued.
func TestRemoteIsStateless(t *testing.T) {
	rig := startRemote(t, fixtureRoot)
	res := postRaw(t, rig.url, samToken, "", initBody)
	if res.Header.Get("Mcp-Session-Id") != "" {
		t.Errorf("stateless server issued a session id")
	}
	res = postRaw(t, rig.url, samToken, "", `{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"roster","arguments":{}}}`)
	b, _ := io.ReadAll(res.Body)
	if res.StatusCode != http.StatusOK || !strings.Contains(string(b), "Sam") {
		t.Fatalf("bare tools/call: %d %s", res.StatusCode, b)
	}
	for i := 0; i < 3; i++ {
		if text, isErr := call(t, remoteClient(t, rig.url, samToken), "boot", nil); isErr || !strings.Contains(text, "Sam") {
			t.Fatalf("fresh session %d: %s", i, text)
		}
	}
}

func TestRemoteRejectsLargeBodies(t *testing.T) {
	rig := startRemote(t, fixtureRoot)
	big := `{"jsonrpc":"2.0","id":1,"method":"ping","params":{"pad":"` + strings.Repeat("a", maxRequestBytes) + `"}}`
	if res := postRaw(t, rig.url, samToken, "", big); res.StatusCode != http.StatusRequestEntityTooLarge {
		t.Fatalf("status %d, want 413", res.StatusCode)
	}
}

func TestLoadSeatTokens(t *testing.T) {
	tm, err := team.Open(fixtureRoot)
	if err != nil {
		t.Fatal(err)
	}
	read := tokenReader(map[string]string{"long": samToken, "long2": samToken, "short": "abc", "other": alexToken})
	file := filepath.Join(t.TempDir(), "tok")
	os.WriteFile(file, []byte(alexToken+"\r\n"), 0o600)

	good := remoteConfig{Seats: []remoteSeat{{Seat: "Sam", Credential: "long"}, {Seat: "Alex-Bot", TokenFile: file}}}
	seats, err := loadSeatTokens(tm, good, read)
	if err != nil || len(seats) != 2 {
		t.Fatalf("good config: %v", err)
	}

	bad := map[string]remoteConfig{
		"unknown seat": {Seats: []remoteSeat{{Seat: "Nobody", Credential: "long"}}},
		"short token":  {Seats: []remoteSeat{{Seat: "Sam", Credential: "short"}}},
		"missing cred": {Seats: []remoteSeat{{Seat: "Sam", Credential: "absent"}}},
		"no source":    {Seats: []remoteSeat{{Seat: "Sam"}}},
		"both sources": {Seats: []remoteSeat{{Seat: "Sam", Credential: "long", TokenFile: file}}},
		"shared token": {Seats: []remoteSeat{{Seat: "Sam", Credential: "long"}, {Seat: "Alex-Bot", Credential: "long2"}}},
		"listed twice": {Seats: []remoteSeat{{Seat: "Sam", Credential: "long"}, {Seat: "sam", Credential: "other"}}},
	}
	for name, rc := range bad {
		if _, err := loadSeatTokens(tm, rc, read); err == nil {
			t.Errorf("%s: accepted", name)
		} else if strings.Contains(err.Error(), samToken) || strings.Contains(err.Error(), "abc\"") {
			t.Errorf("%s: error carries the token: %v", name, err)
		}
	}
}

func TestLoadRemoteConfig(t *testing.T) {
	dir := t.TempDir()
	write := func(s string) string {
		p := filepath.Join(dir, "r.json")
		os.WriteFile(p, []byte(s), 0o600)
		return p
	}
	rc, err := loadRemoteConfig(write(`{"allowed_hosts":["mcp.example.com"],"seats":[{"seat":"Sam","credential":"x"}]}`))
	if err != nil || rc.Seats[0].Seat != "Sam" || rc.AllowedHosts[0] != "mcp.example.com" {
		t.Fatalf("%+v %v", rc, err)
	}
	if _, err := loadRemoteConfig(write(`{"seats":[]}`)); err == nil {
		t.Error("no seats accepted")
	}
	if _, err := loadRemoteConfig(write(`{"seats":[{"seat":"Sam","token":"x"}]}`)); err == nil {
		t.Error("unknown field accepted (a typo must not silently drop the token source)")
	}
	if _, err := loadRemoteConfig(filepath.Join(dir, "missing.json")); err == nil {
		t.Error("missing file accepted")
	}
}

func TestCheckLoopback(t *testing.T) {
	for addr, ok := range map[string]bool{
		"127.0.0.1:8765": true, "[::1]:8765": true, "localhost:8765": true,
		"0.0.0.0:8765": false, ":8765": false, "192.168.1.5:8765": false, "8765": false,
	} {
		if err := checkLoopback(addr); (err == nil) != ok {
			t.Errorf("checkLoopback(%q) = %v", addr, err)
		}
	}
}

func TestCleanField(t *testing.T) {
	cases := map[string]string{
		"plain":                  "plain",
		"--as=T-Bot":             "as=T-Bot",
		" - -x":                  "x",
		"a|b*c":                  "abc",
		"line\r\nbreak\ttab\x00": "line break tab",
		"  many   spaces ":       "many spaces",
		strings.Repeat("é", 600): strings.Repeat("é", 500),
	}
	for in, want := range cases {
		if got := cleanField(in, 500); got != want {
			t.Errorf("cleanField(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestDescribeNeverIncludesArguments(t *testing.T) {
	got := describe([]byte(`[{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"board_note","arguments":{"text":"secret"}}},{"jsonrpc":"2.0","id":2,"result":{}}]`))
	if got != `tools/call "board_note",reply` {
		t.Errorf("describe = %q", got)
	}
	if describe([]byte("not json")) != "?" {
		t.Error("bad JSON should describe as ?")
	}
}

func TestDecodeBlob(t *testing.T) {
	if got := decodeBlob(encodeTestUTF16("tok-123")); got != "tok-123" {
		t.Errorf("utf16: %q", got)
	}
	if got := decodeBlob([]byte("utf8-token")); got != "utf8-token" {
		t.Errorf("utf8: %q", got)
	}
}

func encodeTestUTF16(s string) []byte {
	var b []byte
	for _, r := range s {
		b = append(b, byte(r), 0)
	}
	return b
}

func TestNewTokenIsLongAndRandom(t *testing.T) {
	a, err := newToken()
	if err != nil {
		t.Fatal(err)
	}
	b, _ := newToken()
	if len(a) < minTokenLen || a == b || strings.ContainsAny(a, "+/=") {
		t.Fatalf("tokens %q %q", a, b)
	}
}

func TestRunRemoteFlagsGoTogether(t *testing.T) {
	ctx := context.Background()
	if err := run(ctx, []string{"--root", fixtureRoot, "--http", "127.0.0.1:0"}, io.Discard, nil); err == nil {
		t.Error("--http without --remote accepted")
	}
	if err := run(ctx, []string{"--root", fixtureRoot, "--remote", "x.json"}, io.Discard, nil); err == nil {
		t.Error("--remote without --http accepted")
	}
	if err := run(ctx, []string{"--root", fixtureRoot, "--http", "0.0.0.0:8765", "--remote", "x.json"}, io.Discard, nil); err == nil || !strings.Contains(err.Error(), "loopback") {
		t.Errorf("non-loopback listen: %v", err)
	}
}

// TestTeamPyRunsTheScriptWithAnArgumentList runs a real interpreter against
// a stand-in team.py that echoes its argv, proving no shell is involved.
func TestTeamPyRunsTheScriptWithAnArgumentList(t *testing.T) {
	python := defaultPython()
	if _, err := exec.LookPath(python); err != nil {
		t.Skip("no python on PATH")
	}
	script := filepath.Join(t.TempDir(), "team.py")
	os.WriteFile(script, []byte("import sys, json\nif sys.argv[1] == 'fail':\n    sys.exit('boom')\nprint(json.dumps(sys.argv[1:]))\n"), 0o644)
	p := teamPy{python: python, script: script}
	out, err := p.Run(context.Background(), []string{"board", "note", "M-1", `a "quoted" $(x) & y`, "--as=Sam"})
	if err != nil {
		t.Fatal(err)
	}
	var got []string
	if err := json.Unmarshal([]byte(out), &got); err != nil || got[3] != `a "quoted" $(x) & y` {
		t.Fatalf("argv = %q (%v)", out, err)
	}
	if _, err := p.Run(context.Background(), []string{"fail"}); err == nil || !strings.Contains(err.Error(), "boom") {
		t.Fatalf("failure: %v", err)
	}
}

// TestServeRemoteEndToEnd starts the real listener from a config file with a
// token file, the way main does, and calls it.
func TestServeRemoteEndToEnd(t *testing.T) {
	dir := t.TempDir()
	tokFile := filepath.Join(dir, "tok")
	os.WriteFile(tokFile, []byte(samToken), 0o600)
	cfgPath := filepath.Join(dir, "remote.json")
	b, _ := json.Marshal(remoteConfig{Seats: []remoteSeat{{Seat: "Sam", TokenFile: tokFile}}})
	os.WriteFile(cfgPath, b, 0o600)

	tm, _ := team.Open(fixtureRoot)
	ctx, cancel := context.WithCancel(context.Background())
	logs := &syncBuffer{}
	done := make(chan error, 1)
	addr := freeLoopback(t)
	go func() { done <- serveRemote(ctx, tm, config{version: "e2e"}, addr, cfgPath, log.New(logs, "", 0)) }()
	url := "http://" + addr + mcpPath
	waitFor(t, func() bool { return strings.Contains(logs.String(), "remote seats Sam") })

	if text, isErr := call(t, remoteClient(t, url, samToken), "boot", nil); isErr || !strings.Contains(text, "You are **Sam**") {
		t.Fatalf("boot: %s", text)
	}
	if !strings.Contains(logs.String(), "board_note and gopher_set are off") {
		t.Errorf("fixture has no _Team/team.py; the server should say the team.py writes are off:\n%s", logs.String())
	}
	cancel()
	if err := <-done; err != nil {
		t.Fatalf("shutdown: %v", err)
	}
}

func freeLoopback(t *testing.T) string {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	addr := ln.Addr().String()
	ln.Close()
	return addr
}

func waitFor(t *testing.T, ok func() bool) {
	t.Helper()
	deadline := time.Now().Add(10 * time.Second)
	for !ok() {
		if time.Now().After(deadline) {
			t.Fatal("timed out waiting")
		}
		time.Sleep(20 * time.Millisecond)
	}
}
