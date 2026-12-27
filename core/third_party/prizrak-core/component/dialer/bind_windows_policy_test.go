package dialer

import (
	"errors"
	"net/netip"
	"testing"
)

func TestWindowsOutboundBindPolicy(t *testing.T) {
	v4 := netip.MustParseAddr("192.0.2.1")
	v6 := netip.MustParseAddr("2001:db8::1")
	err4, err6 := errors.New("bind4"), errors.New("bind6")
	for _, tc := range []struct {
		network, local     string
		peer               netip.Addr
		bind4, bind6, want error
	}{
		{"tcp4", "192.0.2.1:443", v4, nil, err6, nil},
		{"tcp", "192.0.2.1:443", v4, err4, nil, err4},
		{"udp6", ":0", v4, err4, nil, err4},
		{"udp6", "[::]:0", v4, err4, nil, err4},
		{"udp6", "[::]:0", v4, nil, err6, nil},
		{"udp6", "[::]:0", v6, err4, err6, err6},
		{"udp4", "0.0.0.0:0", v4, err4, nil, err4},
		{"udp", "[::]:0", v6, nil, err6, err6},
		{"tcp6", "[2001:db8::1]:443", v6, err4, nil, nil},
	} {
		local, _ := netip.ParseAddrPort(tc.local)
		if !windowsShouldBind(local.Addr(), tc.peer) {
			t.Errorf("skipped %s %s for %s", tc.network, tc.local, tc.peer)
		}
		got := windowsBindError(tc.network, local.Addr(), tc.peer, tc.bind4, tc.bind6)
		if !errors.Is(got, tc.want) {
			t.Errorf("%s %s -> %s: got %v; want %v", tc.network, tc.local, tc.peer, got, tc.want)
		}
	}
	for _, local := range []string{"127.0.0.1", "::1", "224.0.0.1"} {
		if windowsShouldBind(netip.MustParseAddr(local), v4) {
			t.Errorf("bound local address %s", local)
		}
	}
}
