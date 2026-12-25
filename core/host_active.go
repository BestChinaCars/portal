package core

import (
	"sync/atomic"

	adapterprovider "github.com/metacubex/mihomo/adapter/provider"
	"github.com/metacubex/mihomo/component/powersave"
	"github.com/metacubex/mihomo/tunnel/statistic"
)

// Out of the host's sight the connection, DNS and delay streams stop; the tunnel runs on.
var hostActive atomic.Bool

func init() {
	hostActive.Store(true)
	// A fresh process starts out of the host's sight: an Android tile-only
	// process has no event listener yet, so the lazy skip stays held until
	// the app attaches and reports visible. A desktop host always has a
	// listener and starts released.
	syncLazyHold()
}

func hostWantsEvents() bool {
	return hasEventListener() && hostActive.Load()
}

// syncLazyHold pushes the host's event-facing state into the vendored
// scheduler: the lazy skip is held unless a visible host can receive the
// fresh readings. A tile-only Android process (no listener) therefore keeps
// the stock lazy skip even though nobody ever reported it invisible.
func syncLazyHold() {
	adapterprovider.SetLazyHold(!hostWantsEvents())
}

func handleSetHostActive(active bool) bool {
	if hostActive.Swap(active) == active {
		return true
	}
	// While the host is in use the rows on screen must keep refreshing: the
	// owner's selected interval keeps measuring even for lazy providers, so
	// the lazy hold is released. Backgrounded, the stock lazy skip returns —
	// an idle provider must not wake the radio — and a stopped portal stays
	// paused regardless (the pause gate wins inside the scheduler).
	syncLazyHold()
	// The core's own powersave decides what the periodic work may do while the device is
	// in use: with the host out of sight the statistic ticker sleeps once traffic is zero
	// and idle sessions are closed; back in sight everything runs as configured. Built
	// with with_powersave (build_config.yaml), Set is a no-op without the tag.
	if active {
		powersave.Set(powersave.Active)
	} else {
		powersave.Set(powersave.Background)
	}
	if !active {
		stopDelayWatch()
		return true
	}
	if isRunning.Load() && hasEventListener() {
		startDelayWatch()
	}
	statistic.DefaultManager.Range(func(tracker statistic.Tracker) bool {
		watchRequestTraffic(tracker)
		return true
	})
	return true
}
