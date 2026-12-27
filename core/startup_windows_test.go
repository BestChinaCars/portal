package core

import (
	"context"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"os"
	"sync/atomic"
	"syscall"
	"testing"

	"github.com/metacubex/mihomo/component/dialer"
	C "github.com/metacubex/mihomo/constant"
	LC "github.com/metacubex/mihomo/listener/config"
	"github.com/metacubex/mihomo/listener/inner"
)

// No packets are sent. Observe the actual option on the QUIC-style socket
// the providers open before the application starts the TUN listener.
func TestWindowsStartupUDP(t *testing.T) {
	want := os.Getenv("PORTAL_TEST_EGRESS")
	if want == "" {
		t.Skip("set PORTAL_TEST_EGRESS to the expected egress name")
	}
	nic, err := net.InterfaceByName(want)
	if err != nil {
		t.Fatal(err)
	}
	cleanup := prepareStartupUDP(LC.Tun{Enable: true, AutoRoute: true, AutoDetectInterface: true})
	defer cleanup()
	pc, err := dialer.ListenPacket(context.Background(), "udp", "", netip.MustParseAddrPort("192.0.2.1:443"))
	if err != nil {
		t.Fatal(err)
	}
	defer pc.Close()
	raw, err := pc.(*net.UDPConn).SyscallConn()
	if err != nil {
		t.Fatal(err)
	}
	var index int
	var getErr error
	if err := raw.Control(func(fd uintptr) {
		index, getErr = syscall.GetsockoptInt(syscall.Handle(fd), syscall.IPPROTO_IP, dialer.IP_UNICAST_IF)
	}); err != nil {
		t.Fatal(err)
	}
	if getErr != nil || index != nic.Index {
		t.Fatalf("IP_UNICAST_IF readback %d (%v); want %d", index, getErr, nic.Index)
	}
}

type startupTunnel struct {
	C.Tunnel
	routed atomic.Bool
}

func (s *startupTunnel) FindInterfaceName(netip.Addr) string { return "" }
func (s *startupTunnel) HandleTCPConn(conn net.Conn, metadata *C.Metadata) {
	defer conn.Close()
	dst, err := net.Dial("tcp", metadata.RemoteAddress())
	if err != nil {
		return
	}
	defer dst.Close()
	s.routed.Store(true)
	go io.Copy(dst, conn)
	io.Copy(conn, dst)
}

func TestWindowsSubscriptionUsesEngine(t *testing.T) {
	s := &startupTunnel{}
	old := dialer.DefaultInterfaceFinder.Swap(s)
	defer dialer.DefaultInterfaceFinder.Store(old)
	defer inner.New(inner.GetTunnel())
	inner.New(s)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(http.StatusNoContent) }))
	defer server.Close()
	if _, err := handleFetchSubscription(fetchSubscriptionParams{URL: server.URL}); err != nil {
		t.Fatal(err)
	}
	if !s.routed.Load() {
		t.Fatal("fetch used the host route rather than the TUN engine")
	}
}
