package main

import (
	"net/http"
	"strings"
	"testing"
	"time"
)

func TestPairingBudgetAndFraming(t *testing.T) {
	g, err := listen(0)
	if err != nil {
		t.Fatal(err)
	}
	defer g.close()
	c, err := newClient(g.card.Endpoint, g.card.Fingerprint)
	if err != nil {
		t.Fatal(err)
	}
	defer c.http.CloseIdleConnections()
	for _, tc := range []struct {
		method, body, media string
		want                int
	}{
		{"POST", `{"code":"a","code":"b"}`, "application/json", 400},
		{"POST", "{}", "text/plain", 415}, {"POST", strings.Repeat("x", 32769), "application/json", 413}, {"OPTIONS", "", "", 400},
	} {
		r, _ := http.NewRequest(tc.method, g.card.Endpoint+"/v1/pairings", strings.NewReader(tc.body))
		r.Header.Set("Content-Type", tc.media)
		res, e := c.http.Do(r)
		if e != nil {
			t.Fatal(e)
		}
		res.Body.Close()
		if res.StatusCode != tc.want || res.Header.Get("Cache-Control") != "no-store" || res.Header.Get("Access-Control-Allow-Origin") != "" {
			t.Fatal(res.StatusCode)
		}
	}
	data := object{"pairingId": g.card.ID, "code": "wrong", "requestedScopes": []string{"observe"}, "clientName": "Tester"}
	for i := 0; i < 5; i++ {
		if s, _, _ := c.request("POST", "/v1/pairings", data, nil); s != 401 {
			t.Fatal(s)
		}
	}
	data["code"] = g.card.Code
	if s, _, _ := c.request("POST", "/v1/pairings", data, nil); s != 429 {
		t.Fatal(s)
	}
	g.mu.Lock()
	g.auth.since = time.Now().Add(-time.Minute)
	g.mu.Unlock()
	if s, _, _ := c.request("POST", "/v1/pairings", data, nil); s != 401 {
		t.Fatal("window must remain locked", s)
	}
}
