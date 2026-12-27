package tun

import (
	"os"
	"testing"

	"github.com/metacubex/sing-tun/internal/winipcfg"
	"github.com/metacubex/sing/common/control"
	"github.com/metacubex/sing/common/logger"
)

func TestStrongHostUplink(t *testing.T) {
	usable := func(protect bool, row *winipcfg.MibIPInterfaceRow) bool {
		c := uplinkChoice{requireStrongHost: protect}
		c.consider("uplink", 1, 0, row)
		return c.index != 0
	}
	// The same adapter may change state on suspend, resume or ICS activation.
	for _, tc := range []struct{ connected, forwarding, weak, want bool }{
		{true, false, false, true}, {true, true, false, false}, {true, false, true, false},
		{false, false, false, false}, {true, false, false, true},
	} {
		row := &winipcfg.MibIPInterfaceRow{Connected: tc.connected, ForwardingEnabled: tc.forwarding, WeakHostSend: tc.weak}
		if got := usable(true, row); got != tc.want {
			t.Errorf("auto-route %+v: usable=%t", tc, got)
		}
		if got := usable(false, row); got != tc.connected {
			t.Errorf("ordinary monitor %+v: usable=%t", tc, got)
		}
	}
}

func TestWindowsForwardingRoutes(t *testing.T) {
	for _, tc := range []struct {
		name                           string
		wanForwarding, wifiUp, protect bool
		want                           int
		fail                           bool
	}{
		{"ICS and Wi-Fi", true, true, true, 5, false},
		{"two ordinary uplinks", false, true, true, 12, false},
		{"only forwarding WAN", true, false, true, 0, true},
		{"single strong WAN", false, false, true, 12, false},
		{"outside auto-route", true, true, false, 12, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			c := uplinkChoice{requireStrongHost: tc.protect}
			c.consider("Wi-Fi", 5, 0, &winipcfg.MibIPInterfaceRow{Connected: tc.wifiUp, Metric: 30})
			c.consider("WAN", 12, 0, &winipcfg.MibIPInterfaceRow{Connected: true, Metric: 25, ForwardingEnabled: tc.wanForwarding})
			if c.index != tc.want || (c.err() == errUnsafeUplink) != tc.fail {
				t.Fatalf("uplink=%+v err=%v", c, c.err())
			}
		})
	}
	if err := (&uplinkChoice{requireStrongHost: true}).err(); err != ErrNoRoute {
		t.Fatalf("offline machine must still be able to resume: %v", err)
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
