package com.follow.clashx

import com.follow.clashx.plugins.XrayPlugin
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The measurement slot's shutdown discipline, JVM-side. The stop is queued on
 * the measurement executor like every batch — never run inline on the
 * caller's thread — so a closing portal or an app batch can never race
 * `XrayMeasureStop` against a batch still inside `XrayMeasure`. With no
 * library loaded the calls answer promptly instead of throwing; the real
 * overlap proof needs the device library and is a device gate, not a unit
 * one.
 */
class XrayPluginMeasureSlotTest {
    @Test
    fun `stopMeasureForShade answers false without a loaded library and does not throw`() {
        val plugin = XrayPlugin()
        val started = System.nanoTime()
        val stopped = plugin.stopMeasureForShade()
        val elapsedMs = (System.nanoTime() - started) / 1_000_000
        assertFalse(stopped)
        assertTrue(
            "the stop must return promptly, not sit out the whole timeout",
            elapsedMs < 10_000,
        )
    }

    @Test
    fun `a shade batch and its stop serialize on the measurement executor without deadlock`() {
        val plugin = XrayPlugin()
        val measure = plugin.measureForShade("{}", "[]", "https://x.invalid", 8000, 4)
        val stopped = plugin.stopMeasureForShade()
        assertFalse(measure["ok"] as Boolean)
        assertFalse(stopped)
    }
}
