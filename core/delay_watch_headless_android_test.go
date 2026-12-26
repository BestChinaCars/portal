//go:build android

package core

import "testing"

// A headless Android start — a tile tapped with no Flutter engine attached —
// must not spin up the delay watch: every message it sent would be dropped,
// so the scan would be paid for nothing. The engine start resumes the paused
// checks and still leaves the watcher to the host that can receive events.
func TestHeadlessAndroidEngineStartStartsNoDelayWatch(t *testing.T) {
	oldListener := listening.Load()
	listening.Store(false)
	oldActive := hostActive.Swap(true)
	t.Cleanup(func() {
		listening.Store(oldListener)
		hostActive.Store(oldActive)
		stopDelayWatch()
	})
	withCurrentConfig(t, nil)
	stopAfter(t)
	stopDelayWatch()
	waitForDelayWatches(t, 0, "before the headless start")

	handleStartListener()

	if runningDelayWatches() != 0 {
		t.Fatal("the headless engine start spun up the delay watch")
	}
	delayWatcher.mu.Lock()
	running := delayWatcher.cancel != nil
	delayWatcher.mu.Unlock()
	if running {
		t.Fatal("the delay watch was left attached for a headless host")
	}
}
