package com.follow.clashx.service

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AndroidCoreStateTest {
    @Test
    fun `uses screen and Doze state for the core mode`() {
        assertEquals(0, corePowerMode(interactive = true, idle = false).value)
        assertEquals(1, corePowerMode(interactive = false, idle = false).value)
        assertEquals(2, corePowerMode(interactive = false, idle = true).value)
        assertEquals(2, corePowerMode(interactive = true, idle = true).value)
    }

    @Test
    fun `prefers working mobile data during a Wi-Fi outage`() {
        val wifi = 0
        val mobile = 4
        assertTrue(networkPreference(mobile, true) < networkPreference(wifi, false))
        assertTrue(networkPreference(wifi, true) < networkPreference(mobile, true))
        assertTrue(networkPreference(wifi, false) < networkPreference(mobile, false))
    }

    @Test
    fun `refreshes sockets once when the same network recovers`() {
        assertFalse(shouldResetNetwork(sameNetwork = true, wasValidated = true, validated = false))
        assertTrue(shouldResetNetwork(sameNetwork = true, wasValidated = false, validated = true))
        assertFalse(shouldResetNetwork(sameNetwork = true, wasValidated = true, validated = true))
        assertTrue(shouldResetNetwork(sameNetwork = false, wasValidated = true, validated = true))
    }
}
