package com.follow.clashx.plugins

import com.google.gson.JsonArray
import com.google.gson.JsonObject
import com.google.gson.JsonParser
import com.google.gson.JsonPrimitive

private const val TUN_TAG = "tun-in" // also used by the native traffic counters

private fun JsonObject.text(key: String) = (get(key) as? JsonPrimitive)?.asString

internal fun JsonObject.section(key: String) = get(key) as? JsonObject
    ?: JsonObject().also { add(key, it) }

private fun strings(values: List<String>) = JsonArray().apply { values.forEach { add(it) } }

/**
 * Only the app's descriptor is an entry point. Copy the user inlet's sniffing,
 * never a panel socket, listener credentials, or system route/interface settings.
 * VpnService already owns the routes and excludes our UID from the VPN.
 */
internal fun xrayTunDocument(
    config: String,
    name: String,
    mtu: Int,
    gateway: List<String>,
    dns: List<String>,
): JsonObject {
    val root = JsonParser.parseString(config).asJsonObject
    val inbounds = (root["inbounds"] as? JsonArray)?.filterIsInstance<JsonObject>().orEmpty()
    // Same preference as xrayTrafficInbound in Dart. A loopback reserve or
    // dokodemo DNS listener must never capture ordinary user traffic.
    val panel = listOf("tun", "socks", "mixed", "http").firstNotNullOfOrNull { protocol ->
        inbounds.firstOrNull { it.text("protocol").equals(protocol, ignoreCase = true) }
    }
    val sniff = panel?.get("sniffing") as? JsonObject ?: JsonObject().apply {
        // Recover the domain for routing without replacing a working DNS answer.
        // Explicit panel settings retain Xray's own routeOnly default (false).
        addProperty("routeOnly", true)
    }
    if (!sniff.has("enabled")) sniff.addProperty("enabled", true)
    if (!sniff.has("destOverride")) sniff.add("destOverride", strings(listOf("http", "tls", "quic")))
    val tun = JsonObject().apply {
        addProperty("tag", TUN_TAG)
        addProperty("protocol", "tun")
        add("sniffing", sniff)
        // No interface lookup or route management: Android forbids netlink here.
        add("settings", JsonObject().apply {
            addProperty("name", name)
            addProperty("mtu", mtu)
            add("gateway", strings(gateway))
            add("dns", strings(dns))
        })
    }
    root.add("inbounds", JsonArray().apply { add(tun) })
    root.section("policy").section("system").apply {
        addProperty("statsInboundUplink", true)
        addProperty("statsInboundDownlink", true)
    }
    root.section("stats")
    hijackTunnelDns(root, dns, panel?.text("tag"))
    return root
}

private fun hijackTunnelDns(root: JsonObject, addresses: List<String>, panelTag: String?) {
    // An empty DNS section activates Xray's normal local resolver (Android
    // uses the underlying network for this UID). Never replace panel servers,
    // DNS tags or hosts, or send all traffic to their addresses DIRECT.
    root.section("dns")
    val outbounds = root.getAsJsonArray("outbounds")
    val outbound = outbounds.filterIsInstance<JsonObject>().firstOrNull {
        it.text("protocol").equals("dns", ignoreCase = true)
    } ?: JsonObject().also {
        it.addProperty("protocol", "dns")
        outbounds.add(it)
    }
    if (outbound.text("tag").isNullOrEmpty()) {
        val taken = outbounds.filterIsInstance<JsonObject>().mapNotNull { it.text("tag") }.toSet()
        var tag = "portal-dns"
        var suffix = 0
        while (tag in taken) tag = "portal-dns-${++suffix}"
        outbound.addProperty("tag", tag)
    }
    // Only the synthetic VpnService resolver belongs to the adapter. Xray's
    // upstream DNS traffic has a different inbound and follows the panel rules.
    val hijack = JsonObject().apply {
        addProperty("type", "field")
        add("inboundTag", strings(listOf(TUN_TAG)))
        add("ip", strings(addresses))
        addProperty("port", 53)
        add("outboundTag", outbound["tag"])
    }
    val routing = root.section("routing")
    val rules = JsonArray().apply { add(hijack) }
    (routing["rules"] as? JsonArray)?.forEach { rule ->
        if (rule == hijack) return@forEach
        if (!panelTag.isNullOrEmpty() && panelTag != TUN_TAG && rule.isJsonObject) {
            val tags = rule.asJsonObject["inboundTag"]
            if (tags is JsonArray) {
                tags.forEachIndexed { index, tag ->
                    if (tag.asString == panelTag) tags.set(index, JsonPrimitive(TUN_TAG))
                }
            } else if (tags is JsonPrimitive && tags.asString == panelTag) {
                rule.asJsonObject.add("inboundTag", strings(listOf(TUN_TAG)))
            }
        }
        rules.add(rule)
    }
    routing.add("rules", rules)
}
