//go:build !cgo && !android

package core

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/metacubex/mihomo/constant"
	cp "github.com/metacubex/mihomo/constant/provider"
	"github.com/metacubex/mihomo/tunnel"
)

// A measurement that lands while the engine is stopped — a manual tap right
// after the portal opened — must still reach the host's event sink once the
// engine starts again: the stop ended the delay watch, the start restarts it,
// and its next tick delivers the record the host never saw. This is the
// device regression end to end on the transport the desktop host uses.
func TestEngineRestartDeliversTheRecordMeasuredWhileStopped(t *testing.T) {
	setTestListener(t)
	oldActive := hostActive.Swap(true)
	t.Cleanup(func() {
		hostActive.Store(oldActive)
		stopDelayWatch()
	})
	withCurrentConfig(t, nil)
	stopAfter(t)

	server := httptest.NewServer(http.HandlerFunc(noContentAfterAMillisecond))
	defer server.Close()
	proxy := namedProxy("warm-node")
	tunnel.UpdateProxies(
		map[string]constant.Proxy{"warm-node": proxy},
		map[string]cp.ProxyProvider{},
	)
	t.Cleanup(func() { tunnel.UpdateProxies(nil, nil) })

	fake := &fakeConn{}
	previous := swapConn(fake)
	defer swapConn(previous)

	handleStopListener() // the warm stop: the watch dies, the checks pause
	urlTest(t, proxy, server.URL)
	handleStartListener() // the warm start: the checks resume, the watch restarts

	deadline := time.Now().Add(3 * time.Second)
	for {
		if frame := findDelayFrame(t, fake, "warm-node"); frame != nil {
			return // the record reached the sink
		}
		if time.Now().After(deadline) {
			t.Fatal("the record measured while the engine was stopped never reached the event sink")
		}
		time.Sleep(25 * time.Millisecond)
	}
}

// findDelayFrame parses every frame written so far for a delay message about
// name, the same way the host decodes a batch.
func findDelayFrame(t *testing.T, fake *fakeConn, name string) []byte {
	t.Helper()
	for _, frame := range fake.frames(t) {
		var call struct {
			Method    string            `json:"method"`
			Arguments []json.RawMessage `json:"arguments"`
		}
		if err := json.Unmarshal(frame, &call); err != nil {
			continue
		}
		for _, argument := range call.Arguments {
			var message struct {
				Type string          `json:"type"`
				Data json.RawMessage `json:"data"`
			}
			if err := json.Unmarshal(argument, &message); err != nil {
				continue
			}
			if message.Type != string(DelayMessage) {
				continue
			}
			var delay struct {
				Name string `json:"name"`
			}
			if err := json.Unmarshal(message.Data, &delay); err != nil {
				continue
			}
			if delay.Name == name {
				return frame
			}
		}
	}
	return nil
}
