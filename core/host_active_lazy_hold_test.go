//go:build !android

package core

import (
	"testing"

	adapterprovider "github.com/metacubex/mihomo/adapter/provider"
)

// TestHostActivityHoldsTheProviderLazyGate proves the wrapper pushes the host
// visibility state into the vendored scheduler: a visible host releases the
// lazy hold (the owner's selected interval keeps measuring), a backgrounded
// host holds it (idle lazy providers skip their ticks as before). The
// Android-tagged host_active test covers the watcher side of the same
// transition; this one runs on every desktop host.
func TestHostActivityHoldsTheProviderLazyGate(t *testing.T) {
	oldActive := hostActive.Load()
	t.Cleanup(func() {
		handleSetHostActive(oldActive)
		stopDelayWatch()
	})
	stopDelayWatch()

	if !handleSetHostActive(false) {
		t.Fatal("backgrounding the host did not take")
	}
	if !adapterprovider.LazyHold() {
		t.Fatal("a backgrounded host released the lazy hold")
	}
	if !handleSetHostActive(true) {
		t.Fatal("activating the host did not take")
	}
	if adapterprovider.LazyHold() {
		t.Fatal("a visible host still holds the lazy gate")
	}
}
