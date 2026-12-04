package core

import (
	"runtime"
	"runtime/debug"
)

const (
	gcMemoryLimitIOS     = 128 << 20
	gcMemoryLimitDesktop = 512 << 20
)

func tuneGC(goos string) {
	// A low fixed limit can keep the collector busy on Android as the live heap grows.
	if goos == "android" {
		return
	}
	limit := int64(gcMemoryLimitDesktop)
	if goos == "ios" {
		limit = gcMemoryLimitIOS
	}
	// Keep the heap growth trigger on Windows for both the core and its workers.
	if goos != "windows" {
		debug.SetGCPercent(-1)
	}
	debug.SetMemoryLimit(limit)
}

func init() {
	tuneGC(runtime.GOOS)
}
