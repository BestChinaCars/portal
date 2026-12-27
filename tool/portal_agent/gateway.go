package main

import (
	"bytes"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"math/big"
	"net"
	"net/http"
	"regexp"
	"slices"
	"strings"
	"sync"
	"time"
	"unicode/utf8"
)

const endpoint = "https://127.0.0.1:19444"

type object = map[string]any
type card struct {
	Endpoint    string    `json:"app"`
	Fingerprint string    `json:"fingerprint"`
	ID          string    `json:"pairingId"`
	Code        string    `json:"code"` // private pipe to trusted UI only
	Expires     time.Time `json:"expiresAt"`
}
type budget struct {
	since time.Time
	used  int
}

func (b *budget) allow(n int, d time.Duration) bool {
	if time.Since(b.since) >= d {
		b.since = time.Now()
		b.used = 0
	}
	b.used++
	return b.used <= n
}

type gateway struct {
	srv                   *http.Server
	card                  card
	mu                    sync.Mutex
	failures              int
	grant, peer, device   string
	requested, scopes     []string
	token                 [32]byte
	expiry, sessionExpiry time.Time
	auth, read, write     budget
	events                chan object
	waiting               map[string]chan reply
}

// Bound concurrent handshakes as well as application work. Close releases a
// slot exactly once even when net/http races shutdown with a timeout.
type limited struct {
	net.Listener
	slots chan struct{}
}
type counted struct {
	net.Conn
	once    sync.Once
	release func()
}

func (c *counted) Close() error { c.once.Do(c.release); return c.Conn.Close() }
func (l limited) Accept() (net.Conn, error) {
	for {
		c, e := l.Listener.Accept()
		if e != nil {
			return nil, e
		}
		select {
		case l.slots <- struct{}{}:
			return &counted{Conn: c, release: func() { <-l.slots }}, nil
		default:
			c.Close()
		}
	}
}
func listen(port int) (*gateway, error) {
	cert, err := identity(x509.ExtKeyUsageServerAuth)
	if err != nil {
		return nil, err
	}
	code, err := rand.Int(rand.Reader, big.NewInt(100000000))
	if err != nil {
		return nil, err
	}
	l, err := net.Listen("tcp4", fmt.Sprintf("127.0.0.1:%d", port))
	if err != nil {
		return nil, err
	}
	g := &gateway{card: card{"https://" + l.Addr().String(), fingerprint(cert.Certificate[0]), "p_" + randomID(), fmt.Sprintf("%08d", code), time.Now().UTC().Add(120 * time.Second)}, device: "d_" + randomID(), events: make(chan object, 16), waiting: make(map[string]chan reply)}
	// During pairing accept an unknown client certificate with TLS proof of
	// possession. Authorization binds its complete fingerprint in ServeHTTP.
	conf := &tls.Config{Certificates: []tls.Certificate{cert}, MinVersion: tls.VersionTLS13, ClientAuth: tls.RequireAnyClientCert, SessionTicketsDisabled: true}
	g.srv = &http.Server{Handler: g, ErrorLog: log.New(io.Discard, "", 0), MaxHeaderBytes: 8192, ReadHeaderTimeout: 3 * time.Second, ReadTimeout: 5 * time.Second, WriteTimeout: 12 * time.Second, IdleTimeout: 10 * time.Second}
	go g.srv.Serve(tls.NewListener(limited{l, make(chan struct{}, 16)}, conf))
	return g, nil
}
func (g *gateway) close() { g.revoke(); g.srv.Close() }
func (g *gateway) revoke() {
	g.mu.Lock()
	defer g.mu.Unlock()
	g.grant = ""
	g.token = [32]byte{}
	g.failures = 5
	g.scopes = nil
}
func (g *gateway) approve(id string, scopes []string) bool {
	g.mu.Lock()
	defer g.mu.Unlock()
	if id == "" || id != g.grant || g.scopes != nil || time.Now().After(g.card.Expires) || !slices.Contains(scopes, "observe") {
		return false
	}
	for _, s := range scopes {
		if !slices.Contains(g.requested, s) {
			return false
		}
	}
	g.scopes = slices.Clone(scopes)
	g.expiry = time.Now().UTC().Add(30 * time.Minute)
	return true
}
func send(w http.ResponseWriter, status int, data any) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Content-Type", "application/json")
	if status >= 400 {
		w.Header().Set("Content-Type", "application/problem+json")
	}
	if status == 429 || status == 503 || status == 202 {
		w.Header().Set("Retry-After", "2")
	}
	w.WriteHeader(status)
	if status != 204 {
		json.NewEncoder(w).Encode(data)
	}
}
func fail(w http.ResponseWriter, status int, code string) {
	send(w, status, object{"type": "urn:portal:problem:" + strings.ReplaceAll(code, "_", "-"), "status": status, "title": http.StatusText(status), "code": code, "requestId": "q_" + randomID(), "retryable": status == 503 || status == 429})
}

// All accepted inputs are flat objects of scalars and string arrays. Decode
// keys individually: encoding/json otherwise accepts duplicate/aliased keys.
func parse(raw []byte) (object, bool) {
	if !utf8.Valid(raw) {
		return nil, false
	}
	d := json.NewDecoder(bytes.NewReader(raw))
	first, e := d.Token()
	if e != nil || first != json.Delim('{') {
		return nil, false
	}
	m := object{}
	for d.More() {
		t, e := d.Token()
		k, ok := t.(string)
		if !ok || e != nil || m[k] != nil {
			return nil, false
		}
		var value any
		if d.Decode(&value) != nil {
			return nil, false
		}
		switch v := value.(type) {
		case string, bool:
			m[k] = v
		case []any:
			a := []string{}
			for _, it := range v {
				s, ok := it.(string)
				if !ok || slices.Contains(a, s) {
					return nil, false
				}
				a = append(a, s)
				if len(a) > 16 {
					return nil, false
				}
			}
			m[k] = a
		default:
			return nil, false
		}
	}
	t, e := d.Token()
	if e != nil || t != json.Delim('}') {
		return nil, false
	}
	_, e = d.Token()
	return m, e == io.EOF
}

var label = regexp.MustCompile(`^[A-Za-z0-9 _-]{1,32}$`)
var allowed = []string{"observe", "logs.read", "profiles.read", "diagnostics", "probe", "route.write", "mode.write", "tunnel.start", "tunnel.stop"}

func (g *gateway) bootstrap(w http.ResponseWriter, r *http.Request, peer string, m object) {
	g.mu.Lock()
	defer g.mu.Unlock()
	now := time.Now().UTC()
	if !g.auth.allow(5, time.Second) {
		fail(w, 429, "rate_limited")
		return
	}
	if r.URL.Path == "/v1/pairings" {
		name, _ := m["clientName"].(string)
		scopes, _ := m["requestedScopes"].([]string)
		code, _ := m["code"].(string)
		if len(m) != 4 || !label.MatchString(name) || !slices.Contains(scopes, "observe") {
			fail(w, 400, "invalid_request")
			return
		}
		for _, s := range scopes {
			if !slices.Contains(allowed, s) {
				fail(w, 400, "invalid_request")
				return
			}
		}
		if g.grant != "" || now.After(g.card.Expires) || g.failures >= 5 || m["pairingId"] != g.card.ID || subtle.ConstantTimeCompare([]byte(code), []byte(g.card.Code)) != 1 {
			g.failures++
			fail(w, 401, "unauthorized")
			return
		}
		g.grant = "g_" + randomID()
		g.peer = peer
		g.requested = scopes
		g.events <- object{"event": "pending", "grantId": g.grant, "fingerprint": peer, "clientName": name, "scopes": scopes}
	} else if len(m) != 1 || g.grant == "" || m["grantId"] != g.grant || peer != g.peer {
		fail(w, 401, "unauthorized")
		return
	}
	if g.scopes == nil {
		if !now.Before(g.card.Expires) {
			fail(w, 401, "unauthorized")
			return
		}
		send(w, 202, object{"grantId": g.grant, "status": "pending", "expiresAt": g.card.Expires, "pollAfterSec": 2})
		return
	}
	if !now.Before(g.expiry) {
		fail(w, 401, "unauthorized")
		return
	}
	token := randomID()
	g.token = sha256.Sum256([]byte(token))
	if !g.sessionExpiry.IsZero() {
		g.events <- object{"event": "renewed"}
	}
	g.sessionExpiry = now.Add(10 * time.Minute)
	if g.expiry.Before(g.sessionExpiry) {
		g.sessionExpiry = g.expiry
	}
	send(w, 200, object{"accessToken": token, "tokenType": "Bearer", "expiresAt": g.sessionExpiry, "grantExpiresAt": g.expiry, "scopes": g.scopes, "deviceId": g.device})
}
func (g *gateway) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.TLS == nil || len(r.TLS.PeerCertificates) != 1 || r.Proto != "HTTP/1.1" || "https://"+r.Host != g.card.Endpoint || !strings.HasPrefix(r.RequestURI, "/v1/") || r.URL.RawPath != "" || strings.ContainsAny(r.RequestURI, "%#;") || len(r.TransferEncoding) != 0 || r.Method == "OPTIONS" {
		fail(w, 400, "invalid_request")
		return
	}
	size := len(r.RequestURI) + len(r.Host)
	for k, v := range r.Header {
		if len(v) != 1 {
			fail(w, 400, "invalid_request")
			return
		}
		size += len(k) + len(v[0]) + 4
		switch k {
		case "Origin", "Cookie", "Referer", "Proxy-Authorization", "Content-Encoding", "Upgrade", "Expect", "Forwarded":
			fail(w, 400, "invalid_request")
			return
		}
	}
	if size > 8192 || r.ContentLength > 32768 {
		fail(w, 413, "too_large")
		return
	}
	peer := fingerprint(r.TLS.PeerCertificates[0].Raw)
	body := object{}
	if r.Method == "POST" || r.Method == "PUT" || r.Method == "PATCH" {
		if r.Header.Get("Content-Type") != "application/json" {
			fail(w, 415, "unsupported_media_type")
			return
		}
		raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 32768))
		var ok bool
		body, ok = parse(raw)
		if err != nil || !ok {
			fail(w, 400, "invalid_request")
			return
		}
	} else if r.ContentLength != 0 {
		fail(w, 400, "invalid_request")
		return
	}
	if r.Method == "POST" && (r.RequestURI == "/v1/pairings" || r.RequestURI == "/v1/sessions") {
		g.bootstrap(w, r, peer, body)
		return
	}
	auth := r.Header.Get("Authorization")
	hash := sha256.Sum256([]byte(strings.TrimPrefix(auth, "Bearer ")))
	g.mu.Lock()
	if !strings.HasPrefix(auth, "Bearer ") || g.grant == "" || peer != g.peer || !time.Now().Before(g.sessionExpiry) || subtle.ConstantTimeCompare(hash[:], g.token[:]) != 1 {
		g.mu.Unlock()
		fail(w, 401, "unauthorized")
		return
	}
	if r.Method == "DELETE" && r.RequestURI == "/v1/pairings/self" {
		g.grant = ""
		g.failures = 5
		g.mu.Unlock()
		send(w, 204, nil)
		g.events <- object{"event": "revoked"}
		return
	}
	read := r.Method == "GET"
	if (read && !g.read.allow(5, time.Second)) || (!read && !g.write.allow(10, time.Minute)) {
		g.mu.Unlock()
		fail(w, 429, "rate_limited")
		return
	}
	g.forward(w, r, body)
}
