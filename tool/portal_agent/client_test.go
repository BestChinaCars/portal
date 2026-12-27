package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"strings"
	"testing"
	"time"
)

func TestStdio(t *testing.T) {
	var out bytes.Buffer
	mcp(strings.NewReader(`{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/list"}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"portal_state","arguments":{}}}
`), &out)
	if strings.Count(out.String(), "\n") != 3 || !strings.Contains(out.String(), "portal_pair") || strings.Contains(out.String(), "portal_connect") || !strings.Contains(out.String(), "isError") {
		t.Fatal("wrong tools or notifications")
	}
}
func TestBoundaries(t *testing.T) {
	g, err := listen(0)
	if err != nil {
		t.Fatal(err)
	}
	defer g.close()
	makeClient := func(pin string) *client {
		c, e := newClient(g.card.Endpoint, pin)
		if e != nil {
			t.Fatal(e)
		}
		t.Cleanup(c.http.CloseIdleConnections)
		return c
	}
	c := makeClient(g.card.Fingerprint)
	other := makeClient(g.card.Fingerprint)
	pair := object{"pairingId": g.card.ID, "code": g.card.Code, "clientName": "Tester", "requestedScopes": []string{"observe"}}
	if _, _, err := makeClient("sha256:wrong").request("POST", "/v1/pairings", pair, nil); err == nil {
		t.Fatal("wrong pin")
	}
	if status, _, _ := c.request("POST", "/v1/pairings", pair, map[string]string{"Origin": "null"}); status != 400 {
		t.Fatal(status)
	}
	_, raw, _ := c.request("POST", "/v1/pairings", pair, nil)
	var result struct{ GrantID string }
	json.Unmarshal(raw, &result)
	if s, _, _ := c.request("POST", "/v1/pairings", pair, nil); s != 401 {
		t.Fatal("replay", s)
	}
	if g.approve(result.GrantID, []string{"observe", "probe"}) {
		t.Fatal("scope escalation")
	}
	if !g.approve(result.GrantID, []string{"observe"}) {
		t.Fatal("grant")
	}
	if status, _ := other.session(result.GrantID); status != 401 {
		t.Fatal("wrong key", status)
	}
	if status, _ := c.session(result.GrantID); status != 200 {
		t.Fatal(status)
	}
	other.token = c.token
	if status, _, _ := other.request("GET", "/v1/state", nil, nil); status != 401 {
		t.Fatal("borrowed token", status)
	}
	old := c.token
	if status, _ := c.session(result.GrantID); status != 200 {
		t.Fatal(status)
	}
	fresh := c.token
	c.token = old
	if status, _, _ := c.request("GET", "/v1/state", nil, nil); status != 401 {
		t.Fatal("old token", status)
	}
	c.token = fresh
	for _, path := range []string{"/v1/state?token=hidden", "/v1/state?limit=1&limit=2", "/v1/%73tate"} {
		if s, _, _ := c.request("GET", path, nil, nil); s != 400 {
			t.Fatal(s)
		}
	}
	r, _ := http.NewRequest("GET", g.card.Endpoint+"/v1/state", nil)
	r.Host = "localhost"
	res, err := c.http.Do(r)
	if err != nil || res.StatusCode != 400 {
		t.Fatal("host")
	}
	res.Body.Close()
	g.mu.Lock()
	g.sessionExpiry = time.Now().Add(-time.Minute)
	g.mu.Unlock()
	if s, _, _ := c.request("GET", "/v1/state", nil, nil); s != 401 {
		t.Fatal("expired", s)
	}
}
func TestStrictInput(t *testing.T) {
	for _, s := range []string{`{"code":"a","code":"b"}`, `{"x":"a","\u0078":"b"}`, `{"a":{}}`, `{} {}`, `[]`, `{"a":null}`} {
		if _, ok := parse([]byte(s)); ok {
			t.Fatal("ambiguous input")
		}
	}
}
func TestSchema(t *testing.T) {
	if _, ok := byName("portal_shell"); ok {
		t.Fatal("unknown tool")
	}
	tool, ok := byName("portal_test_delay")
	if !ok {
		t.Fatal("delay tool missing")
	}
	if tool.valid(object{"url": "https://invalid"}) {
		t.Fatal("raw URL")
	}
	if tool.valid(object{"intent": "select_fastest"}) {
		t.Fatal("route-changing intent")
	}
}
