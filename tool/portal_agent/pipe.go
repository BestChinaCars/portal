package main

import (
	"bufio"
	"encoding/json"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"time"
)

type reply struct {
	ID       string          `json:"id"`
	Status   int             `json:"status"`
	Data     json.RawMessage `json:"data"`
	Code     string          `json:"code"`
	Location string          `json:"location"`
	Grant    string          `json:"grantId"`
	Scopes   []string        `json:"scopes"`
}

var opaque = regexp.MustCompile(`^[a-zA-Z0-9._-]{1,128}$`)
var operationPath = regexp.MustCompile(`^/v1/operations/[a-zA-Z0-9_-]+$`)

// Caller holds mu. Never forward raw headers, tokens, certificates or URLs.
func (g *gateway) forward(w http.ResponseWriter, r *http.Request, body object) {
	query, e := url.ParseQuery(r.URL.RawQuery)
	q := map[string]string{}
	for k, v := range query {
		if len(v) != 1 || !opaque.MatchString(v[0]) {
			g.mu.Unlock()
			fail(w, 400, "invalid_request")
			return
		}
		switch k {
		case "scopeId", "limit", "cursor", "source", "level":
			q[k] = v[0]
		default:
			g.mu.Unlock()
			fail(w, 400, "invalid_request")
			return
		}
	}
	if e != nil || len(g.waiting) >= 8 {
		g.mu.Unlock()
		fail(w, 503, "runtime_unavailable")
		return
	}
	id := randomID()
	ch := make(chan reply, 1)
	g.waiting[id] = ch
	token := g.token
	g.events <- object{"event": "request", "id": id, "method": r.Method, "path": r.URL.Path, "query": q, "body": body, "deviceId": g.device, "scopes": g.scopes, "key": r.Header.Get("Idempotency-Key"), "revision": r.Header.Get("Portal-If-Control-Revision"), "expiresAt": g.sessionExpiry}
	g.mu.Unlock()
	defer func() { g.mu.Lock(); delete(g.waiting, id); g.mu.Unlock() }()
	select {
	case <-r.Context().Done():
		return
	case <-time.After(9 * time.Second):
		fail(w, 504, "deadline_exceeded")
	case res := <-ch:
		g.mu.Lock()
		valid := token == g.token && g.grant != "" && time.Now().Before(g.sessionExpiry)
		g.mu.Unlock()
		if !valid {
			fail(w, 401, "unauthorized")
			return
		}
		if res.Status >= 400 && res.Status <= 599 {
			fail(w, res.Status, res.Code)
			return
		}
		if (res.Status != 200 && res.Status != 202) || len(res.Data) > 256*1024 {
			fail(w, 500, "internal")
			return
		}
		if res.Status == 202 && operationPath.MatchString(res.Location) {
			w.Header().Set("Location", res.Location)
		}
		send(w, res.Status, res.Data)
	}
}

// Invoked by Portal only. Stdin EOF (including app crash) kills the listener.
func serve(input io.Reader, output io.Writer, port int) error {
	g, e := listen(port)
	if e != nil {
		return e
	}
	return serveGateway(g, input, output)
}

func serveGateway(g *gateway, input io.Reader, output io.Writer) error {
	defer g.close()
	enc := json.NewEncoder(output)
	if err := enc.Encode(object{"event": "card", "card": g.card}); err != nil {
		return err
	}
	done := make(chan struct{})
	defer close(done)
	commands := make(chan reply)
	go func() {
		defer close(commands)
		in := bufio.NewScanner(input)
		in.Buffer(nil, 300*1024)
		for in.Scan() {
			var v reply
			if json.Unmarshal(in.Bytes(), &v) != nil {
				return
			}
			select {
			case commands <- v:
			case <-done:
				return
			}
		}
	}()
	expiry := time.NewTimer(time.Until(g.card.Expires))
	defer expiry.Stop()
	for {
		select {
		case <-expiry.C:
			return nil
		case ev := <-g.events:
			if err := enc.Encode(ev); err != nil {
				return err
			}
			if ev["event"] == "revoked" {
				return nil
			}
		case msg, ok := <-commands:
			if !ok {
				return nil
			}
			if msg.Grant != "" {
				if !g.approve(msg.Grant, msg.Scopes) {
					return nil
				}
				expiry.Stop() // PIN deadline applies only until pairing is approved.
				if err := enc.Encode(object{"event": "approved"}); err != nil {
					return err
				}
				continue
			}
			g.mu.Lock()
			if ch := g.waiting[msg.ID]; ch != nil {
				select {
				case ch <- msg:
				default:
				}
			}
			g.mu.Unlock()
		}
	}
}
