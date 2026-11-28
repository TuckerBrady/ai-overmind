package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"strconv"
	"strings"
	"time"

	"github.com/TuckerBrady/ai-overmind/mcp/team"
	"github.com/modelcontextprotocol/go-sdk/mcp"
)

// Remote mode (REMOTE.md): Streamable HTTP, stateless, one bearer token per
// seat, every request served by a server scoped to that token's seat.

const (
	minTokenLen     = 32
	maxRequestBytes = 1 << 20
	mcpPath         = "/mcp"
)

// remoteConfig is the --remote file.
type remoteConfig struct {
	AllowedHosts []string     `json:"allowed_hosts"`
	Python       string       `json:"python"`
	Seats        []remoteSeat `json:"seats"`
}

type remoteSeat struct {
	Seat       string `json:"seat"`
	Credential string `json:"credential"` // Windows Credential Manager target
	TokenFile  string `json:"token_file"` // fallback for macOS, Linux and tests
}

// seatToken is one remote seat with the SHA-256 of its token. The token
// itself is not kept.
type seatToken struct {
	seat team.Seat
	hash [sha256.Size]byte
}

func loadRemoteConfig(path string) (remoteConfig, error) {
	var rc remoteConfig
	b, err := os.ReadFile(path)
	if err != nil {
		return rc, err
	}
	dec := json.NewDecoder(bytes.NewReader(b))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&rc); err != nil {
		return rc, fmt.Errorf("%s: %w", path, err)
	}
	if len(rc.Seats) == 0 {
		return rc, fmt.Errorf("%s lists no seats", path)
	}
	// A batch file would run through cmd.exe, whose argument parsing does
	// not match the quoting exec uses, so caller text could escape it.
	switch strings.ToLower(filepath.Ext(rc.Python)) {
	case ".bat", ".cmd":
		return rc, fmt.Errorf("%s: python %q is a batch file; point it at the interpreter itself (python.exe)", path, rc.Python)
	}
	return rc, nil
}

// loadSeatTokens resolves every configured seat and reads its token. read
// is readCredential in production.
func loadSeatTokens(t *team.Team, rc remoteConfig, read func(string) (string, error)) ([]seatToken, error) {
	var out []seatToken
	seen := map[[sha256.Size]byte]string{}
	folders := map[string]bool{}
	for _, rs := range rc.Seats {
		seat, err := t.Seat(rs.Seat)
		if err != nil {
			return nil, redactErr(t, err)
		}
		if folders[seat.Folder] {
			return nil, fmt.Errorf("seat %s is listed twice", seat.Name)
		}
		folders[seat.Folder] = true
		var tok string
		switch {
		case rs.Credential != "" && rs.TokenFile != "":
			return nil, fmt.Errorf("seat %s: give credential or token_file, not both", seat.Name)
		case rs.Credential != "":
			tok, err = read(rs.Credential)
		case rs.TokenFile != "":
			var b []byte
			b, err = os.ReadFile(rs.TokenFile)
			tok = string(b)
		default:
			return nil, fmt.Errorf("seat %s: no credential or token_file", seat.Name)
		}
		if err != nil {
			return nil, fmt.Errorf("seat %s token: %w", seat.Name, err)
		}
		tok = strings.TrimSpace(tok)
		if len(tok) < minTokenLen {
			return nil, fmt.Errorf("seat %s: token is shorter than %d characters", seat.Name, minTokenLen)
		}
		h := sha256.Sum256([]byte(tok))
		if other, dup := seen[h]; dup {
			return nil, fmt.Errorf("seats %s and %s share a token; each seat needs its own", other, seat.Name)
		}
		seen[h] = seat.Name
		out = append(out, seatToken{seat: seat, hash: h})
	}
	return out, nil
}

// checkLoopback refuses a listen address that is not loopback: the tunnel
// is the only door in from outside.
func checkLoopback(addr string) error {
	host, _, err := net.SplitHostPort(addr)
	if err != nil {
		return fmt.Errorf("--http %q: %w", addr, err)
	}
	if strings.EqualFold(host, "localhost") {
		return nil
	}
	if ip := net.ParseIP(host); ip != nil && ip.IsLoopback() {
		return nil
	}
	return fmt.Errorf("--http %q: listen on a loopback address (127.0.0.1 or ::1); a tunnel is the way in from outside", addr)
}

type seatKey struct{}

// remoteHandler authenticates, scopes and logs every request, then hands it
// to the SDK's stateless Streamable HTTP handler.
type remoteHandler struct {
	seats   []seatToken
	servers []*mcp.Server
	hosts   []string // allowed Host values, lower case; an entry without a port matches any port
	inner   http.Handler
	log     *log.Logger
	now     func() time.Time
}

func newRemoteHandler(t *team.Team, cfg config, seats []seatToken, hosts []string, logger *log.Logger) (*remoteHandler, error) {
	h := &remoteHandler{seats: seats, log: logger, now: time.Now}
	for _, st := range seats {
		c := cfg
		seat := st.seat
		c.scope = &seat
		c.defaultSeat = ""
		s, err := newServer(t, c)
		if err != nil {
			return nil, err
		}
		h.servers = append(h.servers, s)
	}
	for _, x := range hosts {
		if x = strings.ToLower(strings.TrimSpace(x)); x != "" {
			h.hosts = append(h.hosts, x)
		}
	}
	h.inner = mcp.NewStreamableHTTPHandler(func(r *http.Request) *mcp.Server {
		i, ok := r.Context().Value(seatKey{}).(int)
		if !ok {
			return nil
		}
		return h.servers[i]
	}, &mcp.StreamableHTTPOptions{
		Stateless: true,
		// A tunnel delivers loopback connections with a public Host, which
		// the SDK's DNS-rebinding guard would refuse; hostAllowed replaces it.
		DisableLocalhostProtection: true,
		MaxRequestBodyBytes:        maxRequestBytes,
	})
	return h, nil
}

func (h *remoteHandler) hostAllowed(host string) bool {
	host = strings.ToLower(host)
	bare := host
	if hn, _, err := net.SplitHostPort(host); err == nil {
		bare = hn
	}
	for _, a := range h.hosts {
		if a == host || (!strings.Contains(a, ":") && a == bare) {
			return true
		}
	}
	return false
}

// authenticate returns the index of the seat whose token the request
// carries. Every seat's hash is compared, so timing says nothing about
// which one matched, or how close a guess came.
func (h *remoteHandler) authenticate(r *http.Request) (int, bool) {
	auth := r.Header.Get("Authorization")
	const prefix = "Bearer "
	if len(auth) <= len(prefix) || !strings.EqualFold(auth[:len(prefix)], prefix) {
		return -1, false
	}
	got := sha256.Sum256([]byte(strings.TrimSpace(auth[len(prefix):])))
	idx := -1
	for i, st := range h.seats {
		if subtle.ConstantTimeCompare(got[:], st.hash[:]) == 1 {
			idx = i
		}
	}
	return idx, idx >= 0
}

func (h *remoteHandler) logf(format string, args ...any) {
	if h.log != nil {
		h.log.Printf("%s "+format, append([]any{h.now().UTC().Format(time.RFC3339)}, args...)...)
	}
}

func (h *remoteHandler) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.URL.Path != mcpPath {
		http.NotFound(w, r)
		return
	}
	if !h.hostAllowed(r.Host) {
		h.logf("- %s 403 host", r.Method)
		http.Error(w, "Forbidden", http.StatusForbidden)
		return
	}
	i, ok := h.authenticate(r)
	if !ok {
		h.logf("- %s 401", r.Method)
		w.Header().Set("WWW-Authenticate", "Bearer")
		w.WriteHeader(http.StatusUnauthorized)
		return
	}
	what := ""
	if r.Method == http.MethodPost && r.Body != nil {
		body, err := io.ReadAll(io.LimitReader(r.Body, maxRequestBytes+1))
		r.Body.Close()
		if err != nil {
			http.Error(w, "Bad Request", http.StatusBadRequest)
			return
		}
		if len(body) > maxRequestBytes {
			h.logf("%s POST 413", h.seats[i].seat.Name)
			http.Error(w, "Request Entity Too Large", http.StatusRequestEntityTooLarge)
			return
		}
		what = describe(body)
		r.Body = io.NopCloser(bytes.NewReader(body))
	}
	h.logf("%s %s %s", h.seats[i].seat.Name, r.Method, what)
	h.inner.ServeHTTP(w, r.WithContext(context.WithValue(r.Context(), seatKey{}, i)))
}

var plainMethod = regexp.MustCompile(`^[A-Za-z/_]{1,64}$`)

// describe names the JSON-RPC methods in a body, and the tool for a
// tools/call. Arguments are never logged. Caller text is quoted (the tool
// name always, a method that is not a plain word), so no request can forge
// a log line.
func describe(body []byte) string {
	type msg struct {
		Method string `json:"method"`
		Params struct {
			Name string `json:"name"`
		} `json:"params"`
	}
	var msgs []msg
	if err := json.Unmarshal(body, &msgs); err != nil {
		var one msg
		if json.Unmarshal(body, &one) != nil {
			return "?"
		}
		msgs = []msg{one}
	}
	var parts []string
	for _, m := range msgs {
		p := m.Method
		switch {
		case p == "":
			p = "reply"
		case !plainMethod.MatchString(p):
			p = strconv.Quote(p)
		}
		if m.Method == "tools/call" && m.Params.Name != "" {
			p += " " + strconv.Quote(m.Params.Name)
		}
		parts = append(parts, p)
	}
	return strings.Join(parts, ",")
}

// serveRemote runs remote mode until ctx is done.
func serveRemote(ctx context.Context, t *team.Team, cfg config, addr, configPath string, logger *log.Logger) error {
	if err := checkLoopback(addr); err != nil {
		return err
	}
	rc, err := loadRemoteConfig(configPath)
	if err != nil {
		return err
	}
	seats, err := loadSeatTokens(t, rc, readCredential)
	if err != nil {
		return err
	}
	if script, err := t.File("_Team", "team.py"); err == nil {
		python := rc.Python
		if python == "" {
			python = defaultPython()
		}
		cfg.writer = teamPy{python: python, script: script}
	} else {
		logger.Printf("overmind-mcp: no _Team/team.py in the team root; board_note and gopher_set are off")
	}
	_, port, _ := net.SplitHostPort(addr)
	hosts := append([]string{addr, "localhost:" + port, "127.0.0.1:" + port, "[::1]:" + port}, rc.AllowedHosts...)
	h, err := newRemoteHandler(t, cfg, seats, hosts, logger)
	if err != nil {
		return err
	}
	srv := &http.Server{Addr: addr, Handler: h, ReadHeaderTimeout: 10 * time.Second}
	ln, err := net.Listen("tcp", addr)
	if err != nil {
		return err
	}
	names := make([]string, len(seats))
	for i, s := range seats {
		names[i] = s.seat.Name
	}
	logger.Printf("overmind-mcp %s: remote seats %s on http://%s%s", cfg.version, strings.Join(names, ", "), addr, mcpPath)
	errc := make(chan error, 1)
	go func() { errc <- srv.Serve(ln) }()
	select {
	case <-ctx.Done():
		sctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		return srv.Shutdown(sctx)
	case err := <-errc:
		if errors.Is(err, http.ErrServerClosed) {
			return nil
		}
		return err
	}
}

func defaultPython() string {
	if runtime.GOOS == "windows" {
		return "python"
	}
	return "python3"
}

// newToken is 32 random bytes, base64url without padding (43 characters).
func newToken() (string, error) {
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return base64.RawURLEncoding.EncodeToString(b), nil
}

// issueToken makes a token, stores it in the credential store under target
// and prints it once on out, for the human to paste into the AI's
// connector header.
func issueToken(out io.Writer, target, user string) error {
	if !credentialStoreAvailable {
		return errNoCredStore()
	}
	tok, err := newToken()
	if err != nil {
		return err
	}
	if user == "" {
		user = "overmind-mcp"
	}
	if err := writeCredential(target, user, tok); err != nil {
		return err
	}
	fmt.Fprintf(out, "Stored in Windows Credential Manager as %q. Paste this into the connector's header as\n"+
		"Authorization: Bearer <token>. It is shown once; run --issue-token again to rotate it, then restart the server.\n\n%s\n", target, tok)
	return nil
}

func errNoCredStore() error {
	return errors.New("--issue-token needs Windows Credential Manager; on this OS put a token in a file and use token_file")
}
