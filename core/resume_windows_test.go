package core

import (
	"testing"
	"time"

	"github.com/metacubex/mihomo/component/power"
)

func TestWindowsResume(t *testing.T) {
	fired := make(chan struct{}, 2)
	notify, stop := resumeHandler(40*time.Millisecond, func() { fired <- struct{}{} })
	defer stop()
	notify(power.SUSPEND)
	select {
	case <-fired:
		t.Fatal("reset during suspend")
	case <-time.After(100 * time.Millisecond):
	}
	notify(power.RESUMEAUTOMATIC)
	notify(power.RESUME)
	select {
	case <-fired:
	case <-time.After(2 * time.Second):
		t.Fatal("no refresh after resume")
	}
	select {
	case <-fired:
		t.Fatal("duplicate refresh")
	case <-time.After(100 * time.Millisecond):
	}
}
