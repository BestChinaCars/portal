//go:build !android

package core

import "testing"

// setTestListener makes hostWantsEvents true for a test. A desktop host always
// has its IPC host attached, so there is nothing to set.
func setTestListener(*testing.T) {}
