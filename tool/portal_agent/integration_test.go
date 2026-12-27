package main

import (
	"bufio"
	"bytes"
	"encoding/json"
	"io"
	"os"
	"os/exec"
	"testing"
	"time"
)

// Real client, TLS listener, pipe and production Dart dispatcher. Only the
// presentation surface and engine snapshot are replaced by a fixed fixture.
func TestDartGateway(t *testing.T) {
	if os.Getenv("PORTAL_AGENT_INTEGRATION") != "1" {
		t.Skip("requires Dart + flutter pub get; set PORTAL_AGENT_INTEGRATION=1")
	}
	cmd := exec.Command("dart", "../../test/fixtures/agent_pipe.dart")
	stdin, err := cmd.StdinPipe()
	if err != nil {
		t.Fatal(err)
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		t.Fatal(err)
	}
	if err = cmd.Start(); err != nil {
		t.Fatal(err)
	}
	defer cmd.Process.Kill()
	events, write := io.Pipe()
	commands, send := io.Pipe()
	done := make(chan error, 1)
	go func() { done <- serve(commands, write, 0); write.Close() }()
	defer send.Close()
	scanner := bufio.NewScanner(events)
	if !scanner.Scan() {
		t.Fatal("no card")
	}
	var first struct{ Card card }
	if json.Unmarshal(scanner.Bytes(), &first) != nil {
		t.Fatal("bad card")
	}
	go func() {
		for scanner.Scan() {
			stdin.Write(append(scanner.Bytes(), '\n'))
		}
		stdin.Close()
	}()
	go func() { io.Copy(send, stdout); send.Close() }()
	c, e := newClient(first.Card.Endpoint, first.Card.Fingerprint)
	if e != nil {
		t.Fatal(e)
	}
	defer c.http.CloseIdleConnections()
	status, body, e := c.request("POST", "/v1/pairings", object{"pairingId": first.Card.ID, "code": first.Card.Code, "clientName": "Fixture", "requestedScopes": []string{"observe", "diagnostics"}}, nil)
	if status != 202 || e != nil {
		t.Fatal(status, e)
	}
	var grant struct{ GrantID string }
	json.Unmarshal(body, &grant)
	for i := 0; i < 4; i++ {
		time.Sleep(500 * time.Millisecond)
		status, err = c.session(grant.GrantID)
		if status != 202 {
			break
		}
	}
	if status != 200 || err != nil {
		t.Fatal("claim", status, err)
	}
	h := &helper{client: c, grant: grant.GrantID, renew: time.Now().Add(time.Minute)}
	for _, name := range []string{"portal_capabilities", "portal_state", "portal_servers"} {
		data, e := h.invoke(name, object{})
		if e != nil || len(data) == 0 || bytes.Contains(data, []byte(c.token)) {
			t.Fatal(name, e)
		}
	}
	oldToken := c.token
	h.renew = time.Now().Add(-time.Second)
	if data, e := h.invoke("portal_state", object{}); e != nil || len(data) == 0 || c.token == oldToken {
		t.Fatal("portalctl did not silently refresh its bearer", e)
	}
	if _, err := h.invoke("portal_disconnect", object{}); err == nil {
		t.Fatal("unexpected write")
	}
	if status, _, _ := c.request("GET", "/v1/logs", nil, nil); status != 403 {
		t.Fatal("unauthorized logs", status)
	}
	data, e := h.invoke("portal_doctor", object{"controlRevision": "r1", "idempotencyKey": "736def90-59d1-46c7-b032-e093c75420ad"})
	if e != nil || !bytes.Contains(data, []byte(`"status":"succeeded"`)) {
		t.Fatal("doctor", e)
	}
	if status, _, _ := c.request("DELETE", "/v1/pairings/self", nil, nil); status != 204 {
		t.Fatal("self revoke", status)
	}
	select {
	case e := <-done:
		if e != nil {
			t.Fatal(e)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("listener leak")
	}
	if cmd.Wait() != nil {
		t.Fatal("fixture exit")
	}
}
