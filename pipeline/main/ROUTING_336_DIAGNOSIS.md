# Build 336: Bybit / Wildberries Android routing diagnosis

Scope: Portal `io.portal.xfc` 0.8.03 (`versionCode=2026127336`), `portal-connect`, Samsung `R5CX1361VPT` (Android 37) and Motorola `ZY22BFXN4N` (Android 30). The screens were not locked and lock settings were not changed. All results below are from installed apps and active VPN-owner logs, not just inferred from source.

## Installed test inputs

- Bybit `com.bybit.app`, 5.32.0 (`2026122400`), official `app.bybit.com/download/download.html` → its `s3.ap-southeast-1.amazonaws.com/app.bybit.com/app/android_official/bybit.apk` link. APK SHA-256 `3f503140df697bfb101308558cb563cc7bd113d60aeafda679dc9af8b06be71d`; ZIP integrity clean; signer SHA-256 `149efcd0eaf6e30467bef381dc67f2848f6dbc8599791712deba26f17fabff2b`. Installed on both phones and read back with `dumpsys package`.
- Wildberries `com.wildberries.ru`, 7.9.4002-rustore (`61108`, minSdk 26), from RuStore `backapi.rustore.ru/applicationData/v2/download-link` → `static.rustore.ru` (not a third-party repack). APK 398118846 bytes, SHA-256 `a69c348401868d05ba398379e417fd097eeed6beb7153f61e3efcce8e894e8ce`; ZIP integrity clean; signer SHA-256 `9588950fff4e9598e2b23eeb999bf58a033f7c54badf6a8acda22dcd79e164bc`, matching the store's `signature`. Installed on both phones and read back with `dumpsys package`.

## Bybit: Simple/Xray

Both phones started Xray with `PortalRuntime phase=Active owner=Xray` and `Xray 26.12.22 started` while Bybit was launched. Its market content remained unpopulated, without a specific on-screen error. The reproducible failure is **DNS upstream**, not a demonstrated `bybit.com → DIRECT` rule:

```text
Samsung 23:49:29 [Error] app/dns: failed to retrieve response for api3.bybit.biz. > Post "https://common.dot.dns.yandex.net/dns-query": context deadline exceeded
Motorola 23:54:58 [Error] app/dns: failed to retrieve response for api3.byapps.net. > Post "https://common.dot.dns.yandex.net/dns-query": context deadline exceeded
Motorola 23:54:58 [Error] app/dns: failed to retrieve response for api3.bybit.biz. > Post "https://common.dot.dns.yandex.net/dns-query": context deadline exceeded
Samsung 23:55:30 from DNS accepted https://common.dot.dns.yandex.net/dns-query [xray.system.… -> direct]
```

Samsung's 23:48–23:49 log contains 72 upstream errors, all to that Yandex DoH endpoint, including `ws2.bybit.biz`, `api3.bybdc6.com`, `api3.byd3c3.com`, `api3.byabcde.com`, and `api3.byapps.net`. Motorola also reported the same upstream errors for Bybit's API aliases. Phone-shell probes during Xray: Motorola `common.dot.dns.yandex.net/dns-query` → HTTP `000`, timeout at 7 s (resolved to `77.88.8.8`); `one.one.one.one/dns-query` → HTTP `400` in 0.86 s, `dns.google/dns-query` → HTTP `400` in 0.83 s. Samsung's Yandex DoH timed out at 8 s, whereas Cloudflare and Google answered HTTP 400 in 1.09 s and 1.72 s. HTTP 400 is expected for a GET without a DNS message; it establishes transport reachability, **not** a successful DNS answer.

The panel-owned Xray document is passed through in `lib/core/portal_document.dart:43-48`; the Android adapter replaces inbounds and adds TUN DNS hijack but preserves panel DNS/routing in `android/app/src/main/kotlin/com/follow/clashx/plugins/XrayPlugin.kt:632-728`. Its DNS-address direct rule is at lines 817–863. The effective Xray DNS request is going to a Yandex DoH address directly from China and times out. A domain route inserted ahead of the Xray payload rule would not repair the failing resolver request. The exact panel DNS policy needs to be corrected in the subscription's Xray template (or the resolver made reachable by a valid bootstrap/proxy path), then fetched/applied on both phones and retested. The private subscription body is not committed here.

The **Mihomo** format also has a separate Bybit alias coverage gap: with Bybit running in Portal Network on Motorola, `api3.ng-dex.com` and `ws2.ng-dex.com` matched `Match → Всё остальное[DIRECT]`; a TCP dial to `ws2.ng-dex.com:443` timed out at 23:57:19. `api3.byapps.net` did match `DomainSuffix(byapps.net) → Finance • Banking • Crypto[🇵🇱 Польша]` on Samsung. The panel's rule set, not a local service-rule builder, determines these targets (`lib/providers/actions/setup.dart:1553-1578,1618-1647`; `core/profile_base.go:237-263`). Update the panel's Finance rule set for the app's *observed* aliases; validate each one with a fresh connection, not a static list alone. A phone-shell curl to some aliases can return HTTP 200 on the router path, so a `DIRECT` match alone does not establish that every alias fails; the logged Mihomo TCP timeouts identify the failing instances.

## Wildberries: Portal Network/Mihomo

Both phones launched Wildberries under `PortalRuntime phase=Active owner=Mihomo` and showed the app's exact message:

```text
Возможно, нужно выключить VPN
Не смогли загрузить страницу: попробуйте выключить VPN. Чтобы получить заказ, используйте QR-код
```

This is **not** missing `.ru`/`wb.ru` split routing. In both app-UID-labelled Mihomo logs, `api-android.wildberries.ru`, `antibot.wildberries.ru`, `a.wb.ru`, `static-basket-01.wbbasket.ru`, `marketplace-sentry.wb.ru`, and `basket-*.wildberries.cn` matched `VK • Yandex • Sber[DIRECT]`. For example:

```text
Motorola 00:01:00 com.wildberries.ru → a.wb.ru:443 match DomainSuffix(wb.ru) using VK • Yandex • Sber[DIRECT]
Samsung 00:07:22 com.wildberries.ru → api-android.wildberries.ru:443 match DomainSuffix(wildberries.ru) using VK • Yandex • Sber[DIRECT]
```

Control: with Portal OFF, the catalog loaded on both phones and the VPN warning disappeared. On Samsung, the existing **Access control → Deny** feature was temporarily changed from 9 to 10 packages by adding `com.wildberries.ru`, saved, and the VPN was restarted. `dumpsys connectivity` showed the VPN network's UID ranges exclude Wildberries UID `10214` (`0-10213,10215-…`) while the VPN remained active. After a force-stop/relaunch and after tapping Retry, Wildberries **still** showed the VPN warning (`Please check if you turned off your VPN`). The test change was restored to the original Deny 9 and verified in the UI. Thus even a per-app route exclusion does not clear this warning: it tracks the active system VPN state or another property coupled to it, not just the destination egress. The exact detection API inside Wildberries was not instrumented; do not claim a specific API or hard-code more `DIRECT` domains as a fix.

## Outcome / next owner-side changes

No routing rule was changed in the client: the observed WB destinations are already DIRECT, and Bybit's Simple failure happens before application routing, at the panel-configured Xray DoH resolver. A client rule patch without changing those causes would be a false fix. Correct the subscription's Xray DNS policy/bootstrap and Mihomo Bybit alias group, refresh on the phones, then repeat Bybit app launch and record successful market/API responses. WB needs an explicit product decision: Wildberries rejects an active Android VPN even when its UID is excluded; routing-only and existing Access controls cannot make it accept one. Do not silently disable the owner's VPN to satisfy the app.

Unverified: whether a corrected Xray DNS policy alone makes all Bybit screens work; exact Wildberries VPN-detection mechanism; Happ/Incy A/B; a new release APK (the installed build remains 336). No account login or order flow was attempted.
