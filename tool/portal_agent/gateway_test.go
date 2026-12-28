package main

import (
	"crypto/x509"
	"encoding/json"
	"io"
	"net/http"
	"testing"
	"time"
)

func TestPairingCardLivesForThreeMinutes(t *testing.T) {
	before := time.Now().UTC().Add(180 * time.Second)
	g, err := listen(0)
	if err != nil {
		t.Fatal(err)
	}
	defer g.close()
	after := time.Now().UTC().Add(180 * time.Second)
	if g.card.Expires.Before(before) || g.card.Expires.After(after) {
		t.Fatalf("pairing card expires at %s, expected between %s and %s", g.card.Expires, before, after)
	}
}

func TestApprovedGatewayOutlivesPairingPIN(t *testing.T) {
	g, err := listen(0)
	if err != nil {
		t.Fatal(err)
	}
	g.mu.Lock()
	g.card.Expires = time.Now().Add(250 * time.Millisecond)
	g.grant = "g_fixture"
	g.requested = []string{"observe"}
	g.mu.Unlock()
	input, commands := io.Pipe()
	output, events := io.Pipe()
	defer commands.Close()
	defer events.Close()
	done := make(chan error, 1)
	go func() { err := serveGateway(g, input, events); events.Close(); done <- err }()
	decoder := json.NewDecoder(output)
	var event object
	if decoder.Decode(&event) != nil || event["event"] != "card" {
		t.Fatal("missing pairing card")
	}
	if err := json.NewEncoder(commands).Encode(object{"grantId": "g_fixture", "scopes": []string{"observe"}}); err != nil {
		t.Fatal(err)
	}
	if decoder.Decode(&event) != nil || event["event"] != "approved" {
		t.Fatal("missing approval")
	}
	select {
	case err := <-done:
		t.Fatal("approved gateway stopped on PIN expiry", err)
	case <-time.After(time.Until(g.card.Expires) + 100*time.Millisecond):
	}
	commands.Close()
	select {
	case err := <-done:
		if err != nil {
			t.Fatal(err)
		}
	case <-time.After(time.Second):
		t.Fatal("gateway did not stop on app pipe EOF")
	}
}

func TestPairingIdentityOutlivesBearerRotation(t *testing.T) {
	for _, role := range []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth, x509.ExtKeyUsageClientAuth} {
		cert, err := identity(role)
		if err != nil {
			t.Fatal(err)
		}
		leaf, err := x509.ParseCertificate(cert.Certificate[0])
		if err != nil {
			t.Fatal(err)
		}
		if !leaf.NotAfter.After(time.Now().Add(2 * time.Hour)) {
			t.Fatal("TLS identity would expire during an active grant")
		}
	}
}

func TestGrantRemainsValidAfterThirtyMinutes(t *testing.T) {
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
	status, body, err := c.request(http.MethodPost, "/v1/pairings", object{"pairingId": g.card.ID, "code": g.card.Code, "clientName": "Tester", "requestedScopes": []string{"observe"}}, nil)
	if err != nil || status != 202 {
		t.Fatal(status, err)
	}
	var grant struct{ GrantID string }
	if err := json.Unmarshal(body, &grant); err != nil || grant.GrantID == "" || !g.approve(grant.GrantID, []string{"observe"}) {
		t.Fatal("approval failed", err)
	}
	if status, err := c.session(grant.GrantID); err != nil || status != 200 {
		t.Fatalf("initial session: status %d: %v", status, err)
	}
	// Simulate the established grant and its bearer crossing thirty minutes.
	g.mu.Lock()
	g.now = func() time.Time { return time.Now().Add(31 * time.Minute) }
	g.mu.Unlock()
	if status, _, err := c.request("GET", "/v1/state", nil, nil); err != nil || status != 401 {
		t.Fatalf("expired bearer: status %d: %v", status, err)
	}
	if status, err := c.session(grant.GrantID); err != nil || status != 200 {
		t.Fatalf("refresh after thirty minutes: status %d: %v", status, err)
	}
	if status, err := c.session(grant.GrantID); err != nil || status != 200 {
		t.Fatalf("repeated refresh: status %d: %v", status, err)
	}
	oldToken := c.token
	h := &helper{client: c, grant: grant.GrantID, renew: time.Now().Add(-time.Minute)}
	if status, _, err := h.call("DELETE", "pairings/self", nil, nil); err != nil || status != 204 || c.token == oldToken {
		t.Fatalf("portalctl refresh and self-revocation: status %d: %v", status, err)
	}
	g.mu.Lock()
	g.auth = budget{} // Isolate revocation from the pairing rate limit.
	g.mu.Unlock()
	if status, err := c.session(grant.GrantID); err != nil || status != 401 {
		t.Fatalf("revoked grant: status %d: %v", status, err)
	}
}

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
