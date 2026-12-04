package core

import (
	"runtime/debug"
	"testing"
)

func TestTheCollectorRunsOnlyAgainstTheMemoryLimit(t *testing.T) {
	previousPercent := debug.SetGCPercent(100)
	previousLimit := debug.SetMemoryLimit(-1)
	t.Cleanup(func() {
		debug.SetGCPercent(previousPercent)
		debug.SetMemoryLimit(previousLimit)
	})
	for goos, wantLimit := range map[string]int64{"linux": gcMemoryLimitDesktop, "ios": gcMemoryLimitIOS} {
		t.Run(goos, func(t *testing.T) {
			tuneGC(goos)
			if previous := debug.SetGCPercent(100); previous != -1 {
				t.Errorf("GOGC = %d, want off", previous)
			}
			if limit := debug.SetMemoryLimit(-1); limit != wantLimit {
				t.Errorf("memory limit = %d, want %d", limit, wantLimit)
			}
		})
	}
}

func TestTuneGCWindowsKeepsHeapGrowthTrigger(t *testing.T) {
	const percent = 100
	previousPercent := debug.SetGCPercent(percent)
	previousLimit := debug.SetMemoryLimit(-1)
	t.Cleanup(func() {
		debug.SetGCPercent(previousPercent)
		debug.SetMemoryLimit(previousLimit)
	})

	tuneGC("windows")
	if got := debug.SetGCPercent(percent); got != percent {
		t.Errorf("GOGC = %d, want %d", got, percent)
	}
	if got := debug.SetMemoryLimit(-1); got != gcMemoryLimitDesktop {
		t.Errorf("memory limit = %d, want %d", got, gcMemoryLimitDesktop)
	}
}

func TestTuneGCPreservesAndroidRuntimeSettings(t *testing.T) {
	const percent = 100
	const limit = 384 << 20
	previousPercent := debug.SetGCPercent(percent)
	previousLimit := debug.SetMemoryLimit(limit)
	t.Cleanup(func() {
		debug.SetGCPercent(previousPercent)
		debug.SetMemoryLimit(previousLimit)
	})

	tuneGC("android")
	if got := debug.SetGCPercent(percent); got != percent {
		t.Errorf("GOGC = %d, want %d", got, percent)
	}
	if got := debug.SetMemoryLimit(-1); got != limit {
		t.Errorf("memory limit = %d, want %d", got, limit)
	}
}
