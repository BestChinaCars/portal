package dialer

import (
	"context"
	"net"
	"os"
	"runtime"
	"strings"

	"github.com/metacubex/mihomo/log"
)

// Diagnostic only. Record the caller before parallel dials split into goroutines.
var traceTun = runtime.GOOS == "windows" && os.Getenv("PORTAL_TUN_TRACE") == "1"

type traceCallerKey struct{}

func traceCaller(ctx context.Context) context.Context {
	var pcs [16]uintptr
	n := runtime.Callers(2, pcs[:])
	frames := runtime.CallersFrames(pcs[:n])
	for {
		frame, more := frames.Next()
		if !strings.Contains(frame.Function, "/component/dialer.") {
			return context.WithValue(ctx, traceCallerKey{}, strings.TrimPrefix(frame.Function, "github.com/metacubex/mihomo/"))
		}
		if !more {
			return ctx
		}
	}
}

func traceResult(ctx context.Context, network, destination, name string, conn interface{ LocalAddr() net.Addr }, err error) {
	var local net.Addr
	if conn != nil {
		local = conn.LocalAddr()
	}
	log.Infoln("[tun-dial] caller=%v network=%s dst=%s iface=%q local=%v err=%T", ctx.Value(traceCallerKey{}), network, destination, name, local, err)
}
