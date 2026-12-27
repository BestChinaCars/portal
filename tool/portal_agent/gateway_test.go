package main

import (
	"encoding/json"
	"net/http"
	"testing"
)

func TestPairing(t *testing.T) {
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
	status, body, err := c.request(http.MethodPost, "/v1/pairings", map[string]any{"pairingId": g.card.ID, "code": g.card.Code, "clientName": "Tester", "requestedScopes": []string{"observe"}}, nil)
	if err != nil || status != 202 {
		t.Fatal(status, err)
	}
	var grant struct {
		ID string `json:"grantId"`
	}
	if json.Unmarshal(body, &grant) != nil || grant.ID == "" {
		t.Fatal("missing grant")
	}
	if status, _ := c.session(grant.ID); status != 202 {
		t.Fatal(status)
	}
	if !g.approve(grant.ID, []string{"observe"}) {
		t.Fatal("approval failed")
	}
	if status, _ := c.session(grant.ID); status != 200 || c.token == "" {
		t.Fatal(status)
	}
	g.revoke()
	if status, _ := c.session(grant.ID); status != 401 {
		t.Fatal(status)
	}
}
