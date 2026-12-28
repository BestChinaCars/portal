package com.follow.clashx.plugins

import com.google.gson.JsonObject
import com.google.gson.JsonParser
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class XrayPanelRoutePreservationTest {
    private val panel = JsonParser.parseString("""
        {
          "inbounds":[
            {"protocol":"dokodemo-door","tag":"dns-in","sniffing":{"enabled":false}},
            {"protocol":"socks","tag":"socks-in","listen":"0.0.0.0","port":8888,
             "sniffing":{"enabled":true,"routeOnly":false,"destOverride":["http","tls"],
                         "domainsExcluded":["domain:excluded.test"]}}
          ],
          "dns":{"tag":"resolver","hosts":{"panel.test":"192.0.2.9"},
                 "servers":[{"address":"https://192.0.2.1/dns-query","domains":["domain:ru"]},"9.9.9.9"]},
          "outbounds":[{"tag":"proxy","protocol":"vless"},{"tag":"direct","protocol":"freedom"},
                       {"tag":"custom-dns","protocol":"dns","settings":{"nonIPQuery":"drop"}}],
          "routing":{"domainStrategy":"IPIfNonMatch","domainMatcher":"mph",
                     "balancers":[{"tag":"tier1","selector":["proxy"]}],
                     "rules":[
                        {"inboundTag":["resolver"],"outboundTag":"proxy"},
                        {"type":"field","ip":["geoip:private"],"balancerTag":"tier1"},
                        {"type":"field","ip":["geoip:cn","geoip:ru"],"outboundTag":"direct"},
                        {"domain":["domain:ru","domain:vk.com"],"outboundTag":"direct"},
                        {"network":"tcp,udp","balancerTag":"tier1"}
                     ]},
          "burstObservatory":{"subjectSelector":["proxy"]},
          "policy":{"system":{"statsOutboundUplink":true},"levels":{"0":{"connIdle":17}}}
        }
    """).asJsonObject

    private fun adapt(source: JsonObject) = xrayTunDocument(
        source.toString(), "portal0", 1500, listOf("198.18.0.1/30"), listOf("198.18.0.2"),
    )

    @Test fun `TUN inherits only user sniffing and preserves panel resolver routing and IP rules`() {
        val child = adapt(panel)
        val tun = child.getAsJsonArray("inbounds").single().asJsonObject
        assertEquals("tun", tun["protocol"].asString)
        assertEquals("tun-in", tun["tag"].asString)
        assertFalse(tun.has("port"))
        assertFalse(tun.has("listen"))
        assertEquals(panel.getAsJsonArray("inbounds")[1].asJsonObject["sniffing"], tun["sniffing"])
        assertEquals(setOf("name", "mtu", "gateway", "dns"), tun.getAsJsonObject("settings").keySet())
        for (field in listOf("dns", "outbounds", "burstObservatory")) assertEquals(panel[field], child[field])
        val routing = child.getAsJsonObject("routing").deepCopy()
        val first = routing.getAsJsonArray("rules").remove(0).asJsonObject
        assertEquals(53, first["port"].asInt)
        assertEquals("tun-in", first.getAsJsonArray("inboundTag").single().asString)
        assertEquals("198.18.0.2", first.getAsJsonArray("ip").single().asString)
        assertEquals("custom-dns", first["outboundTag"].asString)
        assertEquals(panel["routing"], routing)
        assertEquals(panel.getAsJsonObject("policy")["levels"], child.getAsJsonObject("policy")["levels"])
        val system = child.getAsJsonObject("policy").getAsJsonObject("system")
        for (key in listOf("statsInboundUplink", "statsInboundDownlink", "statsOutboundUplink")) {
            assertTrue(system[key].asBoolean)
        }
        assertTrue(child.has("stats"))
        assertEquals(child, adapt(child))
    }

    @Test fun `no panel resolver uses core default and no public IP bypass even for an observer`() {
        panel.remove("dns")
        panel.remove("inbounds")
        panel.getAsJsonArray("outbounds").remove(2)
        val child = adapt(panel)
        val tun = child.getAsJsonArray("inbounds").single().asJsonObject
        val sniff = tun.getAsJsonObject("sniffing")
        assertTrue(sniff["enabled"].asBoolean)
        assertTrue(sniff["routeOnly"].asBoolean)
        assertEquals(listOf("http", "tls", "quic"), sniff.getAsJsonArray("destOverride").map { it.asString })
        assertFalse(child.getAsJsonObject("dns").has("servers"))
        val dns = child.getAsJsonArray("outbounds").last().asJsonObject
        assertEquals("dns", dns["protocol"].asString)
        val rules = child.getAsJsonObject("routing").getAsJsonArray("rules")
        assertEquals(dns["tag"], rules.first().asJsonObject["outboundTag"])
        assertEquals(panel.getAsJsonObject("routing").getAsJsonArray("rules").toList(), rules.drop(1))
    }

    @Test fun `nullable panel fields behave as omitted and both virtual resolvers are intercepted`() {
        val user = panel.getAsJsonArray("inbounds")[1].asJsonObject
        user.add("sniffing", null)
        user.add("tag", null)
        panel.getAsJsonObject("routing").add("rules", null)
        val addresses = listOf("198.18.0.2", "fdfe:dcba:9876::2")
        val child = xrayTunDocument(panel.toString(), "portal0", 1500, listOf("198.18.0.1/30"), addresses)
        val tun = child.getAsJsonArray("inbounds").single().asJsonObject
        assertTrue(tun.getAsJsonObject("sniffing")["enabled"].asBoolean)
        val hijack = child.getAsJsonObject("routing").getAsJsonArray("rules").single().asJsonObject
        assertEquals(addresses, hijack.getAsJsonArray("ip").map { it.asString })
    }

    @Test fun `inbound scoped routes follow the TUN but reserve and DNS tags stay distinct`() {
        val original = panel.getAsJsonObject("routing").getAsJsonArray("rules")
        original.add(JsonParser.parseString("""{"inboundTag":["socks-in","reserve"],"outboundTag":"proxy"}"""))
        val sniff = panel.getAsJsonArray("inbounds")[1].asJsonObject.getAsJsonObject("sniffing")
        sniff.addProperty("routeOnly", true)
        val child = adapt(panel)
        val rules = child.getAsJsonObject("routing").getAsJsonArray("rules")
        assertEquals(original.first(), rules[1])
        assertEquals(listOf("tun-in", "reserve"), rules.last().asJsonObject.getAsJsonArray("inboundTag").map { it.asString })
        assertEquals(sniff, child.getAsJsonArray("inbounds").single().asJsonObject["sniffing"])
    }
}
