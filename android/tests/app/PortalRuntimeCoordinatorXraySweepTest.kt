package com.follow.clashx

import com.follow.clashx.common.PortalOwner
import com.follow.clashx.common.PortalRuntime
import com.follow.clashx.common.PortalRuntimeState
import com.follow.clashx.models.SharedState
import com.google.gson.JsonArray
import com.google.gson.JsonObject
import com.google.gson.JsonParser
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The headless shade sweep: one shared measurement session, chunked the same
 * way the app's own sweep is (six tags per native call), selecting the
 * fastest eligible node as each batch lands — never waiting for the last
 * row. The coordinator's file access and the plugin's JNI entry are seams;
 * this pins the loop itself: fencing, tie-current, exclusions, refused picks
 * and per-batch notification progress.
 */
class PortalRuntimeCoordinatorXraySweepTest {
    private val names = listOf("A", "B", "C", "D", "E", "F", "G", "H")

    @After
    fun reset() {
        PortalRuntimeCoordinator.loadState = { AndroidServiceStateHost.loadSharedState() }
        PortalRuntimeCoordinator.invoke = { data, callback ->
            ServiceController.invokeMethod(data, callback)
        }
        PortalRuntimeCoordinator.measureXray = null
        PortalRuntimeCoordinator.stopMeasureXray = null
        PortalRuntimeCoordinator.readSavedXrayDocument = null
        PortalRuntimeCoordinator.readSavedXrayCatalogBody = null
        PortalRuntimeCoordinator.commitXraySwitch = { outcome, name ->
            PortalRuntimeCoordinator.finishNextServerCommit(outcome, name)
        }
        // Tests now consume real generations (own commits, revokes), so a
        // reset pinned to generation 0 would be refused as stale and leave
        // the previous test's Active in place.
        PortalRuntimeState.publish(PortalRuntime.Off(PortalRuntimeState.nextGeneration()))
    }

    private fun state(current: String) = SharedState(
        nextAction = true,
        currentServer = current,
        profileId = 7L,
        routeRevision = 3L,
    )

    private fun document(): String = """{"outbounds":[{"tag":"t-a","protocol":"socks"}]}"""

    private fun catalog(
        document: String,
        eligible: List<String> = names,
        entries: List<String> = names,
    ): XrayShadeCatalog {
        val root = JsonObject()
        root.addProperty("version", 1)
        root.addProperty("profileId", 7L)
        root.addProperty("measurement", """{"outbounds":[]}""")
        root.addProperty("url", "https://www.gstatic.com/generate_204")
        val entryArray = JsonArray()
        for (name in entries) {
            entryArray.add(JsonObject().apply {
                addProperty("tag", "t-$name")
                addProperty("name", name)
            })
        }
        root.add("entries", entryArray)
        val documents = JsonArray()
        for (name in entries) {
            documents.add(JsonObject().apply {
                addProperty("name", name)
                addProperty(
                    "document",
                    if (name == "A") document
                    else JsonObject().apply { addProperty("tag", "t-$name") }.toString(),
                )
            })
        }
        root.add("documents", documents)
        val eligibleArray = JsonArray()
        for (name in eligible) eligibleArray.add(name)
        root.add("eligible", eligibleArray)
        return XrayShadeCatalog.parse(root.toString(), 7L, document)
            ?: error("the test catalog must parse")
    }

    private fun tagsOf(tags: String): List<String> =
        JsonParser.parseString(tags).asJsonArray.map { it.asString }

    private fun answerFor(
        tags: List<String>,
        delay: (String) -> Int?,
    ): Map<String, Any> {
        val rows = tags.joinToString(",") { tag ->
            val value = delay(tag)
            if (value == null) "{\"tag\":\"$tag\",\"delay\":-1}"
            else "{\"tag\":\"$tag\",\"delay\":$value}"
        }
        return mapOf("ok" to true, "message" to "", "rows" to "{\"rows\":[$rows]}")
    }

    private fun activeRuntime(): PortalRuntime =
        PortalRuntime.Active(PortalRuntimeState.nextGeneration(), PortalOwner.Xray, 1)

    @Test
    fun `each batch switches to its fastest node before the sweep ends`() = runTest {
        val runtime = activeRuntime()
        PortalRuntimeState.publish(runtime)
        val document = document()
        val catalog = catalog(document)
        val measuredBatches = mutableListOf<List<String>>()
        val switched = mutableListOf<XrayPingChoice>()
        val reported = mutableListOf<Pair<String, Int>>()
        var stops = 0
        PortalRuntimeCoordinator.measureXray = { _, tags, _, timeoutMs, limit ->
            assertEquals(8000, timeoutMs)
            assertEquals(4, limit)
            val chunk = tagsOf(tags)
            measuredBatches += chunk
            answerFor(chunk) { tag ->
                when (tag) {
                    "t-A" -> 80
                    "t-B" -> 30
                    "t-G" -> 10
                    else -> 90
                }
            }
        }
        PortalRuntimeCoordinator.stopMeasureXray = { stops++ }

        val outcome = PortalRuntimeCoordinator.xrayShadeSweep(
            state = state("A"),
            runtime = runtime,
            document = document,
            catalogBody = "catalog",
            catalog = catalog,
            url = "https://www.gstatic.com/generate_204",
            stillCurrent = { true },
            switchChild = { choice ->
                switched += choice
                PortalOutcome(ok = true, runtime = runtime)
            },
            reportProgress = { leaf, ms -> reported += leaf to ms },
        )

        assertEquals(2, measuredBatches.size)
        assertEquals(listOf("t-A", "t-B", "t-C", "t-D", "t-E", "t-F"), measuredBatches[0])
        assertEquals(listOf("t-G", "t-H"), measuredBatches[1])
        // B won the first batch and was switched to before the second batch
        // was even measured; G won the second.
        assertEquals(listOf("B", "G"), switched.map { it.name })
        assertEquals(1, stops)
        assertTrue(reported.contains("B" to 30))
        assertTrue(reported.contains("G" to 10))
        assertTrue(outcome.ok)
        assertEquals(10, outcome.latency)
        assertEquals("G", outcome.settledLeaf)
    }

    @Test
    fun `an equal delay keeps the current server and still reports its number`() = runTest {
        val runtime = PortalRuntime.Active(PortalRuntimeState.nextGeneration(), PortalOwner.Xray, 1)
        PortalRuntimeState.publish(runtime)
        val document = document()
        val switched = mutableListOf<XrayPingChoice>()
        val reported = mutableListOf<Pair<String, Int>>()
        PortalRuntimeCoordinator.measureXray = { _, tags, _, _, _ ->
            answerFor(tagsOf(tags)) { tag -> if (tag == "t-B") 20 else 20 }
        }

        val outcome = PortalRuntimeCoordinator.xrayShadeSweep(
            state = state("A"),
            runtime = runtime,
            document = document,
            catalogBody = "catalog",
            catalog = catalog(document),
            url = "url",
            stillCurrent = { true },
            switchChild = { choice ->
                switched += choice
                PortalOutcome(ok = true, runtime = runtime)
            },
            reportProgress = { leaf, ms -> reported += leaf to ms },
        )

        assertTrue(switched.isEmpty())
        assertEquals("A", outcome.settledLeaf)
        assertEquals(20, outcome.latency)
        assertTrue(reported.contains("A" to 20))
    }

    @Test
    fun `excluded names never win whatever they measure`() = runTest {
        val runtime = PortalRuntime.Active(PortalRuntimeState.nextGeneration(), PortalOwner.Xray, 1)
        PortalRuntimeState.publish(runtime)
        val document = document()
        val switched = mutableListOf<XrayPingChoice>()
        PortalRuntimeCoordinator.measureXray = { _, tags, _, _, _ ->
            answerFor(tagsOf(tags)) { tag -> if (tag == "t-B") 5 else 90 }
        }

        val outcome = PortalRuntimeCoordinator.xrayShadeSweep(
            state = state("A"),
            runtime = runtime,
            document = document,
            catalogBody = "catalog",
            catalog = catalog(document, eligible = listOf("A")),
            url = "url",
            stillCurrent = { true },
            switchChild = { choice ->
                switched += choice
                PortalOutcome(ok = true, runtime = runtime)
            },
            reportProgress = { _, _ -> },
        )

        assertTrue(switched.isEmpty())
        assertEquals("A", outcome.settledLeaf)
        assertEquals(90, outcome.latency)
    }

    @Test
    fun `a refused pick is marked and never retried while the sweep goes on`() = runTest {
        val runtime = PortalRuntime.Active(PortalRuntimeState.nextGeneration(), PortalOwner.Xray, 1)
        PortalRuntimeState.publish(runtime)
        val document = document()
        val attempts = mutableListOf<String>()
        PortalRuntimeCoordinator.measureXray = { _, tags, _, _, _ ->
            answerFor(tagsOf(tags)) { tag ->
                when (tag) {
                    "t-A" -> 80
                    "t-B" -> 5
                    "t-G" -> 50
                    else -> 90
                }
            }
        }

        val outcome = PortalRuntimeCoordinator.xrayShadeSweep(
            state = state("A"),
            runtime = runtime,
            document = document,
            catalogBody = "catalog",
            catalog = catalog(document),
            url = "url",
            stillCurrent = { true },
            switchChild = { choice ->
                attempts += choice.name
                if (choice.name == "B") {
                    PortalOutcome(ok = false, reason = "refused", runtime = runtime)
                } else {
                    PortalOutcome(ok = true, runtime = runtime)
                }
            },
            reportProgress = { _, _ -> },
        )

        // B refused once; the second batch must not attempt B again even
        // though its 5 ms is still the fastest number seen.
        assertEquals(listOf("B", "G"), attempts)
        assertTrue(outcome.ok)
        assertEquals("G", outcome.settledLeaf)
        assertEquals(50, outcome.latency)
    }

    @Test
    fun `a list that changes mid-sweep cancels before measuring or switching again`() = runTest {
        val runtime = PortalRuntime.Active(PortalRuntimeState.nextGeneration(), PortalOwner.Xray, 1)
        PortalRuntimeState.publish(runtime)
        val document = document()
        var current = true
        var measures = 0
        val switched = mutableListOf<XrayPingChoice>()
        PortalRuntimeCoordinator.measureXray = { _, tags, _, _, _ ->
            measures++
            val answer = answerFor(tagsOf(tags)) { tag -> if (tag == "t-B") 5 else 90 }
            // The list changes while the first batch was being measured.
            current = false
            answer
        }

        val outcome = PortalRuntimeCoordinator.xrayShadeSweep(
            state = state("A"),
            runtime = runtime,
            document = document,
            catalogBody = "catalog",
            catalog = catalog(document),
            url = "url",
            stillCurrent = { current },
            switchChild = { choice ->
                switched += choice
                PortalOutcome(ok = true, runtime = runtime)
            },
            reportProgress = { _, _ -> },
        )
        assertEquals(1, measures)
        assertTrue(switched.isEmpty())
        assertFalse(outcome.ok)
        assertTrue(outcome.cancelled)
    }

    @Test
    fun `a failed batch is skipped and a later one still selects`() = runTest {
        val runtime = PortalRuntime.Active(PortalRuntimeState.nextGeneration(), PortalOwner.Xray, 1)
        PortalRuntimeState.publish(runtime)
        val document = document()
        var first = true
        val switched = mutableListOf<XrayPingChoice>()
        PortalRuntimeCoordinator.measureXray = { _, tags, _, _, _ ->
            if (first) {
                first = false
                mapOf("ok" to false, "message" to "core refused the batch")
            } else {
                answerFor(tagsOf(tags)) { tag -> if (tag == "t-G") 10 else 90 }
            }
        }

        val outcome = PortalRuntimeCoordinator.xrayShadeSweep(
            state = state("A"),
            runtime = runtime,
            document = document,
            catalogBody = "catalog",
            catalog = catalog(document),
            url = "url",
            stillCurrent = { true },
            switchChild = { choice ->
                switched += choice
                PortalOutcome(ok = true, runtime = runtime)
            },
            reportProgress = { _, _ -> },
        )

        assertEquals(listOf("G"), switched.map { it.name })
        assertTrue(outcome.ok)
        assertEquals("G", outcome.settledLeaf)
    }

    @Test
    fun `a sweep where nothing answered reports the failure`() = runTest {
        val runtime = PortalRuntime.Active(PortalRuntimeState.nextGeneration(), PortalOwner.Xray, 1)
        PortalRuntimeState.publish(runtime)
        val document = document()
        PortalRuntimeCoordinator.measureXray = { _, _, _, _, _ ->
            mapOf("ok" to false, "message" to "no answer from the core")
        }

        val outcome = PortalRuntimeCoordinator.xrayShadeSweep(
            state = state("A"),
            runtime = runtime,
            document = document,
            catalogBody = "catalog",
            catalog = catalog(document),
            url = "url",
            stillCurrent = { true },
            switchChild = { PortalOutcome(ok = true, runtime = runtime) },
            reportProgress = { _, _ -> },
        )

        assertFalse(outcome.ok)
        assertEquals("no answer from the core", outcome.reason)
    }

    private class FakeChild : PortalChildGateway {
        var startCalls = 0
        var stopCalls = 0
        override val running = false
        override val coreLine = ""
        override fun start(config: String): PortalChildStart {
            startCalls++
            return PortalChildStart(ok = true, epoch = 1L)
        }

        override fun stop(): PortalChildStop {
            stopCalls++
            return PortalChildStop(ok = true)
        }
    }

    /**
     * The production fence — the one a headless shade sweep really runs with.
     * The sweep's own switch commits a new generation and the winner's
     * document; a fence that still expects the pre-sweep snapshot cancels the
     * very next batch and reports "Failed" over a run that was succeeding.
     */
    @Test
    fun `an own switch does not trip the production fence - later batches measure and pick again`() =
        runTest {
            val allNames = listOf("A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M")
            var savedDoc = document()
            var currentRuntime: PortalRuntime = PortalRuntime.Active(PortalRuntimeState.nextGeneration(), PortalOwner.Xray, 1)
            PortalRuntimeState.publish(currentRuntime)
            PortalRuntimeCoordinator.loadState = { state("A") }
            PortalRuntimeCoordinator.readSavedXrayDocument = { savedDoc }
            PortalRuntimeCoordinator.readSavedXrayCatalogBody = { "catalog-body" }
            val measuredBatches = mutableListOf<List<String>>()
            val switched = mutableListOf<String>()
            val reported = mutableListOf<Pair<String, Int>>()
            PortalRuntimeCoordinator.measureXray = { _, tags, _, _, _ ->
                measuredBatches += tagsOf(tags)
                answerFor(tagsOf(tags)) { tag ->
                    when (tag) {
                        "t-A" -> 90
                        "t-B" -> 30
                        "t-H" -> 10
                        else -> 80
                    }
                }
            }

            val outcome = PortalRuntimeCoordinator.xrayShadeSweep(
                state = state("A"),
                runtime = currentRuntime,
                document = savedDoc,
                catalogBody = "catalog-body",
                catalog = catalog(savedDoc, entries = allNames),
                url = "url",
                // No override: the production fence, seams and all.
                stillCurrent = null,
                switchChild = { choice ->
                    switched += choice.name
                    // What the real commit does: a new generation, and the
                    // winner's document becomes the saved one.
                    currentRuntime = PortalRuntime.Active(
                        PortalRuntimeState.nextGeneration(),
                        PortalOwner.Xray,
                        1,
                    )
                    PortalRuntimeState.publish(currentRuntime, "shade-ping")
                    savedDoc = choice.document
                    PortalOutcome(ok = true, runtime = currentRuntime)
                },
                reportProgress = { leaf, ms -> reported += leaf to ms },
            )

            assertEquals(3, measuredBatches.size)
            assertEquals(listOf("B", "H"), switched)
            assertTrue(outcome.ok)
            assertEquals("H", outcome.settledLeaf)
            assertEquals(10, outcome.latency)
            assertTrue(reported.contains("B" to 30))
            assertTrue(reported.contains("H" to 10))
        }

    @Test
    fun `an external change after an own commit still cancels the sweep`() = runTest {
        val allNames = listOf("A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M")
        var savedDoc = document()
        var currentRuntime: PortalRuntime = PortalRuntime.Active(PortalRuntimeState.nextGeneration(), PortalOwner.Xray, 1)
        PortalRuntimeState.publish(currentRuntime)
        PortalRuntimeCoordinator.loadState = { state("A") }
        PortalRuntimeCoordinator.readSavedXrayDocument = { savedDoc }
        PortalRuntimeCoordinator.readSavedXrayCatalogBody = { "catalog-body" }
        var measures = 0
        PortalRuntimeCoordinator.measureXray = { _, tags, _, _, _ ->
            measures++
            // The user closes the portal while the second batch is measuring.
            if (measures == 2) PortalRuntimeState.revoke("user-stop")
            answerFor(tagsOf(tags)) { tag -> if (tag == "t-B") 30 else 90 }
        }

        val outcome = PortalRuntimeCoordinator.xrayShadeSweep(
            state = state("A"),
            runtime = currentRuntime,
            document = savedDoc,
            catalogBody = "catalog-body",
            catalog = catalog(savedDoc, entries = allNames),
            url = "url",
            stillCurrent = null,
            switchChild = { choice ->
                currentRuntime = PortalRuntime.Active(
                    PortalRuntimeState.nextGeneration(), PortalOwner.Xray, 1,
                )
                PortalRuntimeState.publish(currentRuntime, "shade-ping")
                savedDoc = choice.document
                PortalOutcome(ok = true, runtime = currentRuntime)
            },
            reportProgress = { _, _ -> },
        )

        assertEquals(2, measures)
        assertFalse(outcome.ok)
        assertTrue(outcome.cancelled)
    }

    @Test
    fun `a shade switch holds the coordinator mutex across the child replacement`() = runTest {
        val fake = FakeChild()
        PortalRuntimeCoordinator.attachChild(fake)
        PortalRuntimeState.publish(
            PortalRuntime.Active(PortalRuntimeState.nextGeneration(), PortalOwner.Xray, 1),
        )
        val gate = CompletableDeferred<Unit>()
        val phases = mutableListOf<String>()
        val observe = PortalRuntimeState.addObserver { _, next, why ->
            if (next.phase == "Stopping" || next.phase == "Off") {
                phases += "${next.phase}:$why"
            }
        }
        try {
            val switch = launch {
                PortalRuntimeCoordinator.shadeSwitchLocked(
                    XrayPingChoice("B", 30, "doc-b"),
                    "doc-a",
                    replace = { _, _ ->
                        gate.await()
                        PortalOutcome(ok = true)
                    },
                )
            }
            testScheduler.runCurrent()
            val closeJob = launch { PortalRuntimeCoordinator.close("user-stop") }
            testScheduler.runCurrent()
            // Without the coordinator's mutex the close runs past the gated
            // replacement and tears the tunnel down under the switch.
            assertTrue(
                "the user's stop must wait for the shade switch",
                closeJob.isActive,
            )
            assertTrue("no Stopping/Off may publish while the switch is pending", phases.isEmpty())
            gate.complete(Unit)
            testScheduler.advanceUntilIdle()
            switch.join()
            closeJob.join()
            assertEquals(listOf("Stopping:user-stop", "Off:user-stop"), phases)
            assertEquals(1, fake.stopCalls)
            assertEquals(0, fake.startCalls)
        } finally {
            observe()
            PortalRuntimeCoordinator.detachChild(fake)
        }
    }

    /**
     * The fence is checked before the lock and rechecked under it: a user
     * transaction — a stop, a row tap, a mode change — that commits in the
     * window between the two must cancel the switch. Without the under-lock
     * recheck the sweep replaces the child on stale assumptions, overwriting
     * the user's pick or even reopening a portal the user just stopped.
     */
    @Test
    fun `a user change between the outer fence and the lock cancels the switch`() = runTest {
        val replaceCalls = mutableListOf<String>()
        var fenceCalls = 0
        val outcome = PortalRuntimeCoordinator.shadeSwitchLocked(
            XrayPingChoice("B", 30, "doc-b"),
            "doc-a",
            replace = { config, _ ->
                replaceCalls += config
                PortalOutcome(ok = true)
            },
            stillCurrent = {
                fenceCalls++
                // The user's change landed after the outer fence checks: the
                // under-lock recheck must see it and refuse the replacement.
                false
            },
        )

        assertTrue(
            "the under-lock recheck must be consulted before the replacement",
            fenceCalls >= 1,
        )
        assertTrue("the stale switch must read as cancelled", outcome.cancelled)
        assertTrue(replaceCalls.isEmpty())
    }
}
