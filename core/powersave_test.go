package core

import (
	"testing"

	"github.com/metacubex/mihomo/component/powersave"
	"github.com/metacubex/mihomo/constant/features"
)

func TestSetPowersaveAcceptsOnlyCoreModes(t *testing.T) {
	previous := powersave.Current()
	t.Cleanup(func() { powersave.Set(previous) })

	for _, mode := range []powersave.Mode{
		powersave.Active,
		powersave.Background,
		powersave.Idle,
	} {
		if !SetPowersave(int(mode)) {
			t.Fatalf("mode %v was refused", mode)
		}
		if got := powersave.Current(); features.WithPowerSave && got != mode {
			t.Errorf("current power mode = %v, want %v", got, mode)
		}
	}
	if SetPowersave(-1) || SetPowersave(int(powersave.Idle)+1) {
		t.Fatal("an invalid power-save mode was accepted")
	}
}
