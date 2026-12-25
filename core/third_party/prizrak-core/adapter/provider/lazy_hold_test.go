package provider

import (
	"testing"
	"time"

	"github.com/metacubex/mihomo/common/singledo"
	C "github.com/metacubex/mihomo/constant"
)

// TestAnAgedLazyProviderStillChecksWhileTheHostIsActive is the Android
// regression: the owner selected a short interval, the app is visible, and no
// traffic has touched the provider for far longer than the interval. The
// automatic cycle must keep measuring — the rows on screen must keep
// refreshing — while the host stays active. Only a backgrounded host may fall
// back to the lazy skip. The hold defaults to released, matching the
// wrapper's host-active default.
func TestAnAgedLazyProviderStillChecksWhileTheHostIsActive(t *testing.T) {
	t.Cleanup(func() { SetLazyHold(false) })
	proxy := &scheduleProxy{}
	hc := NewHealthCheck([]C.Proxy{proxy}, scheduleTestURL, 1000, 30, true, nil)
	defer hc.close()
	// The start touch happened long ago: nothing has used the provider since.
	hc.touch()
	hc.lastTouch.Store(time.Now().Add(-2 * time.Hour))

	hc.scheduledCheck()
	if got := proxy.count(); got != 1 {
		t.Fatalf("active host: an aged lazy provider skipped its tick (%d checks, want 1)", got)
	}
}

// TestABackgroundedHostKeepsTheLazySkip proves the energy behavior survives:
// with the hold on, an idle lazy provider skips its ticks, while a touch
// within the interval still lets one run, exactly like the stock scheduler.
func TestABackgroundedHostKeepsTheLazySkip(t *testing.T) {
	t.Cleanup(func() { SetLazyHold(false) })
	SetLazyHold(true)
	proxy := &scheduleProxy{}
	hc := NewHealthCheck([]C.Proxy{proxy}, scheduleTestURL, 1000, 30, true, nil)
	defer hc.close()

	hc.touch()
	hc.lastTouch.Store(time.Now().Add(-2 * time.Hour))
	hc.scheduledCheck()
	if got := proxy.count(); got != 0 {
		t.Fatalf("backgrounded host: an aged lazy provider ran a check (%d checks, want 0)", got)
	}

	// A provider used within the interval is checked once, as in stock.
	hc.touch()
	hc.scheduledCheck()
	if got := proxy.count(); got != 1 {
		t.Fatalf("backgrounded host: a touched lazy provider skipped its tick (%d checks, want 1)", got)
	}
}

// TestTheAutomaticCycleKeepsCheckingWhileTheHostIsActive drives the real
// process() timer of a lazy provider whose start touch aged out: with the
// host active every automatic tick must run, not only the first one.
func TestTheAutomaticCycleKeepsCheckingWhileTheHostIsActive(t *testing.T) {
	t.Cleanup(func() { SetLazyHold(false) })
	proxy := &scheduleProxy{}
	hc := NewHealthCheck([]C.Proxy{proxy}, scheduleTestURL, 1000, 30, true, nil)
	hc.interval = 100 * time.Millisecond
	// Drop the single-flight result window so the fast ticks are not coalesced
	// by the one-second cooldown: this test measures cadence, not coalescing.
	hc.singleDo = singledo.NewSingle[struct{}](0)
	hc.scheduledDo = singledo.NewSingle[struct{}](0)
	defer hc.close()

	go hc.process()

	// The initial check plus several automatic ticks must all run even though
	// nothing touched the provider again.
	deadline := time.Now().Add(3 * time.Second)
	for proxy.count() < 4 {
		if time.Now().After(deadline) {
			t.Fatalf("active host: lazy cycle produced only %d checks, want >= 4", proxy.count())
		}
		time.Sleep(10 * time.Millisecond)
	}
}

// TestAStoppedPortalSkipsEvenWhileTheHostIsActive proves the pause gate wins
// over the released lazy hold: a stopped portal keeps its energy behavior.
func TestAStoppedPortalSkipsEvenWhileTheHostIsActive(t *testing.T) {
	t.Cleanup(func() { SetLazyHold(false) })
	proxy := &scheduleProxy{}
	hc := NewHealthCheck([]C.Proxy{proxy}, scheduleTestURL, 1000, 30, true, nil)
	defer hc.close()
	hc.touch()
	hc.setPaused(true)

	hc.scheduledCheck()
	if got := proxy.count(); got != 0 {
		t.Fatalf("stopped portal: a check ran while the schedule is paused (%d checks, want 0)", got)
	}
}
