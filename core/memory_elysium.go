//go:build elysium_core

package core

import "github.com/metacubex/mihomo/transport/zapret2"

func zapret2WorkerRSS() uint64 {
	return zapret2.WorkerRSS()
}
