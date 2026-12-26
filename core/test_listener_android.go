//go:build android

package core

import "testing"

// setTestListener attaches the Flutter event listener for a test, the way
// SetEventListener does when the engine attaches, and restores it after.
func setTestListener(t *testing.T) {
	old := listening.Load()
	listening.Store(true)
	t.Cleanup(func() { listening.Store(old) })
}
