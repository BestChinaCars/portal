# Portal 0.8.01 (build 332) vs Happ vs Incy — CPU/GPU comparison

27 December 2026, CST (UTC+08). **Partial comparison, not a two-phone/three-window verdict.** Samsung completed all three clients' dashboard and Home/screen-on windows and Incy's screen-off window. Samsung locked when the screen was deliberately put to sleep, preventing the remaining Portal and Happ screen-off windows. Motorola was visible as a USB device in macOS I/O Registry (`XT2071-4`, serial `ZY22BFXN4N`), but was **absent from `adb devices -l` throughout**; its unlocked state could not be verified and no Motorola client was touched or sampled. No product code, subscription, lock policy, brightness, or network settings were changed.

## Identity and connection evidence

| Phone | Client / package | Subscription / mode | VPN and HTTPS check |
|---|---|---|---|
| Samsung SM-S9280 `R5CX1361VPT` | Portal `io.portal.xfc` 0.8.01 / 2026127332 | Existing `portal-connect` card; **Portal network** button tapped before connection. Release logcat/status file did not independently expose the native Mihomo owner, so the intended mode is UI-directed rather than core-verified. | `VPN CONNECTED extra: VPN:io.portal.xfc`, network 574, validated; shell HTTPS probe to `https://www.gstatic.com/generate_204`: `204 EXIT=0`. |
| Samsung | Happ `su.happ.proxyutility` 4.13.0 / 1773 | Existing `portal-connect` subscription shown with recent autoupdate and server list. | `VPN CONNECTED extra: VPN:su.happ.proxyutility`, network 575, validated; `204 EXIT=0`. |
| Samsung | Incy `llc.itdev.incy` 4.0.8 / 408 | Existing `portal-connect` provider card and server list (verified from current UI semantics). | `VPN CONNECTED extra: VPN:llc.itdev.incy`, network 576, validated; `204 EXIT=0`. |
| Motorola XT2071-4 `ZY22BFXN4N` | Portal 332, Happ, Incy (installed in earlier inspection) | **Not testable:** `adb: device 'ZY22BFXN4N' not found`; only Samsung was in `adb devices -l`. | No state or UI could be read this run. |

The same named subscription was present in all three Samsung clients, but **identical selected nodes and equivalent routing were not independently established**. A successful shell request while the expected VPN network was connected and validated is a functional check, not a separately proven per-UID route trace. All comparisons below are on one USB-powered Samsung, sequentially, with the original brightness/network unchanged.

## Samsung — matched windows

Each screen-on window lasted 180 seconds (19 observations at ~10-second spacing, 18 valid CPU intervals); screen-off lasted 300 seconds (31 observations, 30 intervals). Values are **min / median / max**. CPU is summed over *all package processes* (100% = one CPU core); device busy is `/proc/stat` delta. RSS is summed process RSS in MiB. GPU is **device-wide** KGSL `gpubusy` ratio, not app-attributed. `GPU n/obs` counts only nonzero-total readings; `0 0` is censored, never interpreted as zero GPU activity. Battery temperature is °C.

| Client / window | CPU intervals; GPU n/obs | App CPU % | Device busy % | KGSL GPU busy % | RSS MiB | Battery °C |
|---|---:|---:|---:|---:|---:|---:|
| Portal network / dashboard on | 18; 19/19 | 121.80 / 123.71 / 125.63 | 32.88 / 34.29 / 36.73 | 77.26 / 78.83 / 80.57 | 486.32 / 492.78 / 504.58 | 24.8 / 25.5 / 25.8 |
| Happ / dashboard on | 18; 19/19 | 37.82 / 47.66 / 48.75 | 22.22 / 22.77 / 28.30 | 15.24 / 20.97 / 42.89 | 492.66 / 539.56 / 578.54 | 25.4 / 25.5 / 25.5 |
| Incy / dashboard on | 18; 19/19 | 26.28 / 26.75 / 27.47 | 13.00 / 13.44 / 15.03 | 9.18 / 10.61 / 11.91 | 343.39 / 352.21 / 360.32 | 25.1 / 25.1 / 25.2 |
| Portal network / Home on | 18; 6/19 | 0.10 / 0.80 / 5.59 | 3.89 / 4.29 / 12.25 | 1.41 / 6.47 / 22.30 | 493.22 / 493.55 / 493.80 | 25.2 / 25.5 / 25.9 |
| Happ / Home on | 18; 9/19 | 0.00 / 0.30 / 1.00 | 4.90 / 5.57 / 8.54 | 1.23 / 2.88 / 25.46 | 432.70 / 498.93 / 582.61 | 25.1 / 25.3 / 25.5 |
| Incy / Home on | 18; 5/19 | 0.00 / 0.00 / 0.40 | 3.91 / 4.38 / 6.93 | 1.28 / 1.49 / 16.86 | 293.76 / 294.55 / 358.94 | 24.8 / 24.9 / 25.1 |
| Portal network / Home off | **N/A** | — | — | — | — | — |
| Happ / Home off | **N/A** | — | — | — | — | — |
| Incy / Home off / DOZE_SUSPEND | 30; 1/31 | 0.00 / 0.10 / 0.20 | 3.30 / 4.03 / 13.26 | 10.21 / 10.21 / 10.21* | 297.72 / 298.14 / 298.31 | 24.2 / 24.5 / 24.8 |

*Incy's sole readable off-screen GPU observation was at the transition; the other 30 were `0 0`, so no off-screen GPU distribution can be estimated. Samsung reported `mWakefulness=Dozing`, built-in display `mScreenState=DOZE_SUSPEND`, not demonstrably full OFF throughout. GPU `gpuclk` was permission-denied; `devfreq/cur_freq` was readable (231 MHz in most Home windows, 310 MHz in Portal dashboard; frequency is not utilization).

**CPU tails (largest 10-second interval, CST):** Portal dashboard 125.63% at 15:15:33; Happ dashboard 48.75% at 15:24:42; Incy dashboard 27.47% at 15:34:03. Portal Home-on 5.59% at 15:19:04 (second-highest 5.07% at 15:20:14); Happ Home-on 1.00% at 15:30:16; Incy Home-on 0.40% at 15:35:32; Incy off 0.20% at 15:40:45 and 15:41:25. Complete traces and p95/tail statistics are reproducible with the analyzer below.

**Interpretation:** On the Samsung dashboard, Portal's median app CPU (123.71% of one core) and observable device-wide GPU busy (78.83%) exceeded both reference clients (Happ 47.66% / 20.97%, Incy 26.75% / 10.61%). All three fell markedly after Home; Portal's Home-on CPU median was 0.80% versus Happ 0.30% and Incy 0.00%, with Portal outliers up to 5.59%. This is a USB-powered CPU/GPU observation, **not battery drain or an energy-per-hour estimate**; sequential run order, thermal history, different client UI content/animation, unverified node equivalence, and censored KGSL readings limit attribution. No complete off-screen cross-client comparison or Motorola comparison exists.

## Motorola — no valid rows

| Intended Portal mode | Client | Dashboard on (3 min) | Home on (3 min) | Home off (5 min) |
|---|---|---:|---:|---:|
| Simple / Xray | Portal 332 | N/A (0 samples) | N/A (0) | N/A (0) |
| — | Happ | N/A (0) | N/A (0) | N/A (0) |
| — | Incy | N/A (0) | N/A (0) | N/A (0) |

The USB device enumerated in `ioreg`, but ADB never offered its serial. No attempt was made to restart the shared ADB server (Samsung and an unrelated device were connected), guess a wireless endpoint, change Motorola's USB/debugging configuration, or bypass a lock. Owner-side USB debugging/authorization or transport recovery is needed before its unlocked state and subscription can be verified.

## Raw data, state and continuation

Raw JSONL: `/Users/saved/.hermes/cache/scratch/lane-energy-332-R5CX1361VPT-{io.portal.xfc,su.happ.proxyutility,llc.itdev.incy}-{dashboard-on,home-on,home-off}.jsonl` for the **seven existing** combinations (the two absent off-screen files do not exist). Sampler: `lane-energy-332-compare-sample.py`; analyzer: `lane-energy-332-compare-analyze.py`, both in the same scratch directory. Every record has host timestamp, `/proc` CPU, package process PID/start time and RSS, KGSL busy/frequency, battery temperature, wakefulness, focus and keyguard. Windows were sampled without other test-device UI actions; VPN ownership and shell HTTPS were checked around transitions. The prior build-331 report remains separate and must not be mixed into build-332 results.

Samsung started unlocked (`mDreamingLockscreen=false`, `isKeyguardShowing=false`) and had no VPN. `svc power stayon usb` was applied while testing. The explicit `input keyevent 223` for Incy's off window put it into DOZE_SUSPEND and caused `mDreamingLockscreen=true`; waking it showed the secure keyguard, so no further UI taps or attempted unlock were made. The Incy VPN started by this test was stopped with `am force-stop llc.itdev.incy`, and no `VPN CONNECTED` row remained. As requested, **`svc power stayon false` was applied and verified** (`stay_on_while_plugged_in=0`, `mStayOn=false`). This differs from the pre-run global value `7`; it follows the explicit requested false state rather than restoring the original numeric mask. Samsung was last observed Dozing/locked. Motorola's stay-on flag was never changed because it was not an ADB device.

Remaining work requires the owner to unlock Samsung again for Portal and Happ's 5-minute off-screen windows (each sleep will relock it), and to restore Motorola's authorized ADB transport for all nine windows. Do not infer the missing values from build 331 or from another client.