package com.follow.clashx.service

import com.follow.clashx.service.models.NotificationParams
import com.follow.clashx.service.modules.NotificationRefreshGate
import com.follow.clashx.service.modules.NotificationUpdateKind
import com.follow.clashx.service.modules.notificationUpdateKind
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class NotificationRefreshGateTest {
    @Test
    fun `off screen latency changes coalesce and screen on posts only the newest measurement`() {
        val first = NotificationParams(server = "route A", latency = "10 ms")
        val gate = NotificationRefreshGate(first, interactive = false)
        var measurements = 0
        fun measured(value: String): NotificationParams {
            measurements++
            return first.copy(latency = value)
        }

        assertNull(gate.onParams(measured("20 ms")))
        assertNull(gate.onParams(measured("30 ms")))
        assertEquals(first.copy(latency = "30 ms"), gate.onScreenChanged(true))
        assertNull(gate.onParams(first.copy(latency = "30 ms")))
        assertNull(gate.onScreenChanged(true))
        assertEquals(2, measurements) // The screen transition never requests another measurement.
    }

    @Test
    fun `interactive measurement posts immediately`() {
        val first = NotificationParams(latency = "10 ms")
        val gate = NotificationRefreshGate(first, interactive = true)
        assertEquals(first.copy(latency = "20 ms"), gate.onParams(first.copy(latency = "20 ms")))
    }

    @Test
    fun `status and actions post off screen without leaking a deferred latency`() {
        val first = NotificationParams(server = "route A", latency = "10 ms", showPing = true)
        val gate = NotificationRefreshGate(first, interactive = false)
        assertNull(gate.onParams(first.copy(latency = "20 ms")))
        assertEquals(
            first.copy(pingInFlight = true),
            gate.onParams(first.copy(latency = "20 ms", pingInFlight = true)),
        )
        assertEquals(first.copy(latency = "20 ms", pingInFlight = true), gate.onScreenChanged(true))
    }

    @Test
    fun `route changes post off screen and never replay the old route`() {
        val first = NotificationParams(server = "route A", latency = "10 ms")
        val gate = NotificationRefreshGate(first, interactive = false)
        assertNull(gate.onParams(first.copy(latency = "20 ms")))
        val next = first.copy(server = "route B", latency = "")
        assertEquals(next, gate.onParams(next))
        assertNull(gate.onScreenChanged(true))
    }

    @Test
    fun `screen on reads the newest already measured value even before params collection`() {
        val first = NotificationParams(latency = "10 ms")
        val gate = NotificationRefreshGate(first, interactive = false)
        val newest = first.copy(latency = "30 ms")
        assertEquals(newest, gate.onScreenChanged(true, newest))
        assertNull(gate.onParams(newest))
    }

    @Test
    fun `error-only updates are deferred until interaction`() {
        val first = NotificationParams(latency = "10 ms")
        val gate = NotificationRefreshGate(first, interactive = false)
        val failed = first.copy(latency = "", pingError = "Timeout")
        assertNull(gate.onParams(failed))
        assertEquals(failed, gate.onScreenChanged(true))
    }

    @Test
    fun `simple portal route and latency use a content-only update`() {
        val first = NotificationParams(server = "node-a", latency = "10 ms", showPing = true)
        assertEquals(NotificationUpdateKind.CONTENT, notificationUpdateKind(first, first.copy(server = "node-b", latency = "20 ms")))
        assertEquals(NotificationUpdateKind.CONTENT, notificationUpdateKind(first, first.copy(latency = "20 ms")))
        assertEquals(NotificationUpdateKind.CONTENT, notificationUpdateKind(first, first.copy(pingInFlight = true)))
        assertEquals(NotificationUpdateKind.FULL, notificationUpdateKind(first, first.copy(pingError = "failed")))
        assertEquals(NotificationUpdateKind.FULL, notificationUpdateKind(first, first.copy(filter = "group")))
        val network = first.copy(filter = "group")
        assertEquals(NotificationUpdateKind.FULL, notificationUpdateKind(network, network.copy(server = "node-b", stats = "↓ 2KB")))
    }

    @Test
    fun `simple portal server change with traffic keeps the content-only update`() {
        val first = NotificationParams(server = "node-a", latency = "10 ms", stats = "↓ 1KB")
        val next = first.copy(server = "node-b", latency = "", stats = "↓ 2KB")
        assertEquals(NotificationUpdateKind.CONTENT, notificationUpdateKind(first, next))
        assertEquals(NotificationUpdateKind.CONTENT, notificationUpdateKind(first, first.copy(stats = "↓ 2KB")))
    }

    @Test
    fun `simple portal server change clears old Test error without a full rebuild`() {
        val first = NotificationParams(server = "node-a", pingError = "failed")
        assertEquals(NotificationUpdateKind.CONTENT, notificationUpdateKind(first, first.copy(server = "node-b", pingError = "")))
    }

    @Test
    fun `unlock reposts the latest even without a new measurement`() {
        val first = NotificationParams(latency = "10 ms")
        val gate = NotificationRefreshGate(first, interactive = false)
        assertNull(gate.onParams(first.copy(latency = "20 ms")))
        assertEquals(first.copy(latency = "20 ms"), gate.onUnlock())
        assertNull(gate.onScreenChanged(true))
    }
}
