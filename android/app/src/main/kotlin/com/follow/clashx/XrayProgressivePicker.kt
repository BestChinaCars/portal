package com.follow.clashx

import com.google.gson.JsonParser

/**
 * The running tally of one shade sweep: every measured batch folds into one
 * ledger, and [winner] answers as soon as a batch lands — the shade selects
 * a freshly faster eligible node without waiting for the last row.
 *
 * The rules are the dashboard's, spelled for a headless run:
 *
 * - a node is a candidate only when it is in the eligible set (the app's
 *   AUTO exclusions), has a document to run on, and its row carries a real
 *   delay (no error, above zero);
 * - the winner is the smallest delay measured so far; on an equal delay the
 *   currently selected node wins, so an AUTO run never churns on a tie;
 * - [markFailed] records a pick the child refused; a failed node is not
 *   retried within the same run, whatever later batches report for it.
 */
internal class XrayProgressivePicker(
    private val entries: Map<String, String>,
    private val eligible: Set<String>,
    private val documents: Map<String, String>,
    selected: String,
) {
    private val bestDelay = mutableMapOf<String, Int>()
    private val failed = mutableSetOf<String>()
    private var selected = selected

    /** The names this run refused; never retried, and visible to the caller. */
    val failedPicks: Set<String> get() = failed

    /** The node the run currently carries; a successful switch moves it. */
    val selectedName: String get() = selected

    /** The child now runs [name]: ties from here on keep it, and it is never
     * re-picked against itself. */
    fun markSelected(name: String) {
        selected = name
    }

    /** Folds one measured batch into the tally: each row keeps its fastest reading. */
    fun fold(rowsJson: String) {
        val measured = runCatching {
            JsonParser.parseString(rowsJson).asJsonObject.getAsJsonArray("rows")
        }.getOrNull() ?: return
        for (element in measured) {
            val row = runCatching { element.asJsonObject }.getOrNull() ?: continue
            val tag = runCatching { row.get("tag").asString }.getOrNull() ?: continue
            val name = entries[tag] ?: continue
            if (name !in eligible || name !in documents) continue
            val delay = runCatching { row.get("delay").asInt }.getOrNull() ?: continue
            if (delay <= 0 || runCatching {
                    row.has("error") && row.get("error").asString.isNotEmpty()
                }.getOrDefault(false)) {
                continue
            }
            val earlier = bestDelay[name]
            if (earlier == null || delay < earlier) bestDelay[name] = delay
        }
    }

    /** The best reading of one name, or null when it never answered. */
    fun delayOf(name: String): Int? = bestDelay[name]

    /** Refuses [name] for the rest of this run. */
    fun markFailed(name: String) {
        failed += name
    }

    /**
     * The fastest eligible node measured so far, or null while none has
     * answered. On equal delays the currently selected node wins.
     */
    fun winner(): XrayPingChoice? {
        val winner = bestDelay.entries
            .filter { it.key !in failed }
            .minWithOrNull(
                compareBy<Map.Entry<String, Int>> { it.value }
                    .thenBy { if (it.key == selected) 0 else 1 },
            ) ?: return null
        return XrayPingChoice(winner.key, winner.value, documents.getValue(winner.key))
    }
}
