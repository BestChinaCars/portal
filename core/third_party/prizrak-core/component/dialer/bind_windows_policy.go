package dialer

import "net/netip"

// Keep the Windows socket-family decision independent of Winsock so it can
// also be exercised by the cross-build tests.
func windowsShouldBind(address, remote netip.Addr) bool {
	// Control receives a listener's local address, not the QUIC/UDP peer.
	return !address.IsValid() || address.IsGlobalUnicast() ||
		(address.IsUnspecified() && remote.Unmap().IsGlobalUnicast())
}

func windowsBindError(network string, address, remote netip.Addr, bind4, bind6 error) error {
	switch network {
	case "ip4", "tcp4", "udp4":
		return bind4
	case "ip6", "tcp6":
		return bind6
	case "udp6":
		// Wildcard net.ListenPacket("udp", ...) can be a dual-stack udp6
		// socket. A successful IPV6_UNICAST_IF says nothing about IPv4 traffic.
		if (!address.IsValid() || address.IsUnspecified()) && remote.Unmap().Is4() {
			return bind4
		}
		return bind6
	case "tcp", "udp", "ip":
		if remote.IsValid() {
			address = remote
		}
		if address.Unmap().Is4() {
			return bind4
		}
		if address.Is6() {
			return bind6
		}
	}
	return nil
}
