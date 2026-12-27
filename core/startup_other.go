//go:build !windows

package core

import LC "github.com/metacubex/mihomo/listener/config"

func prepareStartupUDP(LC.Tun) func() { return func() {} }
