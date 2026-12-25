package com.follow.clashx

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * The running tally behind the progressive shade sweep: every batch folds
 * into one ledger, the winner is available before later batches exist, a
 * refused pick stays excluded for the rest of the run, and the current
 * server wins ties. Pure rules, no Android — the coordinator loop calls
 * these, so they must hold on their own.
 */
class XrayProgressivePickerTest {
    private fun picker(
        selected: String = "A",
        eligible: Set<String> = setOf("A", "B", "C"),
    ) = XrayProgressivePicker(
        entries = mapOf("t-a" to "A", "t-b" to "B", "t-c" to "C"),
        eligible = eligible,
        documents = mapOf("A" to "doc-a", "B" to "doc-b", "C" to "doc-c"),
        selected = selected,
    )

    private fun rows(vararg pairs: Pair<String, Int>): String =
        "{\"rows\":[${pairs.joinToString(",") { (tag, delay) ->
            "{\"tag\":\"$tag\",\"delay\":$delay}"
        }}]}"

    @Test
    fun `a faster node wins as soon as its batch lands, before later batches exist`() {
        val picker = picker()
        picker.fold(rows("t-a" to 80, "t-b" to 40))
        assertEquals("B", picker.winner()?.name)
        assertEquals(40, picker.winner()?.delay)
        assertEquals("doc-b", picker.winner()?.document)
        picker.fold(rows("t-c" to 10))
        assertEquals("C", picker.winner()?.name)
    }

    @Test
    fun `a later batch cannot erase a faster reading of the same name`() {
        val picker = picker()
        picker.fold(rows("t-b" to 30))
        picker.fold(rows("t-b" to 90, "t-c" to 50))
        assertEquals(30, picker.delayOf("B"))
        assertEquals("B", picker.winner()?.name)
    }

    @Test
    fun `an equal delay keeps the current server`() {
        val picker = picker(selected = "A")
        picker.fold(rows("t-a" to 20, "t-b" to 20))
        assertEquals("A", picker.winner()?.name)
    }

    @Test
    fun `names outside the eligible set never win`() {
        val picker = picker(eligible = setOf("A"))
        picker.fold(rows("t-b" to 5, "t-a" to 40))
        assertEquals("A", picker.winner()?.name)
    }

    @Test
    fun `a failed pick is not retried within the run, later numbers notwithstanding`() {
        val picker = picker()
        picker.fold(rows("t-a" to 80, "t-b" to 40))
        picker.markFailed("B")
        assertEquals("A", picker.winner()?.name)
        picker.fold(rows("t-b" to 5))
        assertEquals("A", picker.winner()?.name)
        picker.fold(rows("t-c" to 30))
        assertEquals("C", picker.winner()?.name)
    }

    @Test
    fun `error rows and non-positive delays are ignored`() {
        val picker = picker()
        picker.fold(
            """{"rows":[{"tag":"t-a","delay":80},
                {"tag":"t-b","delay":-1},
                {"tag":"t-c","delay":5,"error":"timeout"}]}""",
        )
        assertEquals("A", picker.winner()?.name)
        assertNull(picker.delayOf("B"))
        assertNull(picker.delayOf("C"))
    }

    @Test
    fun `unknown tags contribute nothing`() {
        val picker = picker()
        picker.fold(rows("t-unknown" to 1))
        assertNull(picker.winner())
    }

    @Test
    fun `no measured rows means no winner`() {
        val picker = picker()
        picker.fold("""{"rows":[]}""")
        assertNull(picker.winner())
    }
}
