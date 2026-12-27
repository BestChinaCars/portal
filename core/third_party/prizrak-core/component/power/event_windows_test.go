package power

import "testing"

func TestWindowsPowerSubscription(t *testing.T) {
	stop, err := NewEventListener(func(Type) {})
	if err != nil {
		t.Fatalf("PowerRegisterSuspendResumeNotification: %v", err)
	}
	stop()
}
