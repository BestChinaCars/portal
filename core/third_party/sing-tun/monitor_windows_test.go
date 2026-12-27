package tun

import (
	"os"
	"testing"

	"github.com/metacubex/sing-tun/internal/winipcfg"
	"github.com/metacubex/sing/common/control"
	"github.com/metacubex/sing/common/logger"
)

func TestStrongHostUplink(t *testing.T) {
	m := &defaultInterfaceMonitor{requireStrongHost: true}
	// The same adapter may change state on suspend, resume or ICS activation.
	for _, tc := range []struct{ connected, forwarding, weak, want bool }{
		{true, false, false, true}, {true, true, false, false}, {true, false, true, false},
		{false, false, false, false}, {true, false, false, true},
	} {
		row := &winipcfg.MibIPInterfaceRow{Connected: tc.connected, ForwardingEnabled: tc.forwarding, WeakHostSend: tc.weak}
		if got := m.usableUplink(row); got != tc.want {
			t.Errorf("auto-route %+v: usable=%t", tc, got)
		}
		if got := (&defaultInterfaceMonitor{}).usableUplink(row); got != tc.connected {
			t.Errorf("ordinary monitor %+v: usable=%t", tc, got)
		}
	}
}

// Run on a Windows machine with an ICS uplink and a second default route.
// This only reads the live route table; no adapter or route is modified.
func TestWindowsTunEgress(t *testing.T) {
	want := os.Getenv("PORTAL_TEST_EGRESS")
	if want == "" {
		t.Skip("set PORTAL_TEST_EGRESS to the expected non-forwarding uplink")
	}
	m := &defaultInterfaceMonitor{interfaceFinder: control.NewDefaultInterfaceFinder(), logger: logger.NOP(), requireStrongHost: true}
	m.postCheckUpdate()
	got := m.DefaultInterface()
	if got == nil {
		t.Fatal("no default interface")
	}
	t.Logf("selected %s index=%d", got.Name, got.Index)
	if got.Name != want {
		t.Fatalf("got %s; want %s", got.Name, want)
	}
}
