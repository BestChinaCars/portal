//go:build !android

package core

import (
	"runtime"
	"sync"
	"time"

	"github.com/metacubex/mihomo/component/power"
	"github.com/metacubex/mihomo/component/resolver"
	"github.com/metacubex/mihomo/listener/sing_tun"
	"github.com/metacubex/mihomo/log"
)

// Register once per desktop core, not per TUN restart: Windows callback
// thunks live for the lifetime of the process. Do no network I/O in one.
func watchResume() func() {
	if runtime.GOOS != "windows" {
		return func() {}
	}
	notify, cancel := resumeHandler(time.Second, refreshAfterResume)
	stop, err := power.NewEventListener(notify)
	if err != nil {
		log.Warnln("[TUN] register resume callback: %v", err)
		return cancel
	}
	return func() { stop(); cancel() }
}

// Automatic and interactive resumes usually arrive together. Give the NIC
// time to return; subsequent route changes still go to the usual monitor.
func resumeHandler(delay time.Duration, refresh func()) (func(power.Type), func()) {
	var mu sync.Mutex
	var timer *time.Timer
	stopped := false
	return func(event power.Type) {
			mu.Lock()
			defer mu.Unlock()
			if stopped {
				return
			}
			if timer != nil {
				timer.Stop()
			}
			if event == power.RESUME || event == power.RESUMEAUTOMATIC {
				timer = time.AfterFunc(delay, refresh)
			}
		}, func() {
			mu.Lock()
			defer mu.Unlock()
			stopped = true
			if timer != nil {
				timer.Stop()
			}
		}
}

func refreshAfterResume() {
	configMu.Lock()
	defer configMu.Unlock()
	if !isRunning.Load() || !tunListening() {
		return
	}
	sing_tun.RefreshUplink()
	// The route can be identical even when pooled DoH sockets went stale.
	resolver.ClearCache()
	resolver.ResetConnection()
	bumpRouteEpoch()
	log.Infoln("[TUN] refreshed uplink and DNS after resume")
}
