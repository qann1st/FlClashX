package core

import "github.com/metacubex/mihomo/component/powersave"

// SetPowersave applies the host's power mode to scheduled checks and idle sessions.
func SetPowersave(mode int) bool {
	if mode < int(powersave.Active) || mode > int(powersave.Idle) {
		return false
	}
	powersave.Set(powersave.Mode(mode))
	return true
}
