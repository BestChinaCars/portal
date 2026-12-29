# Portal 0.8.04 / Motorola XT2071-4 — energy profiling blocked

29 December 2026, 12:51 CST (UTC+08). Device `ZY22BFXN4N`; installed `io.portal.xfc` 0.8.04 (`versionCode=2026127369`). **No active-VPN window was run:** contrary to the handoff's unlocked-state description, the live Motorola reported `deviceLocked=1` and `isKeyguardShowing=true` before any UI action. `mCurrentFocus=NotificationShade`; display `ON`, `mWakefulness=Awake`. The existing VPN was off (`dumpsys connectivity` showed no Portal VPN row). A read-only sampler stopped at its first locked preflight observation. Do not interpret that observation as an active-VPN measurement.

## Requested windows (100% CPU = one core)

| Portal Simple / Motorola | Valid intervals / observations | Sum app CPU min / median / max | UI CPU | Native core CPU | Device busy | KGSL GPU busy | RSS | Battery temp | CPU tails |
|---|---:|---|---|---|---|---|---|---|---|
| Dashboard on, 3 min | 0 / 0 | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A |
| Home on, 3 min | 0 / 0 | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A |
| Home off, 5 min | 0 / 0 | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A |

**Preflight only:** one locked/awake observation in `energy-369-motorola-preflight-3.jsonl` at 12:51:28+08:00: `io.portal.xfc` PID 11542 (RSS 405016 KiB), `libportal_agent.so` PID 30681 (9148 KiB), aggregate 404.46 MiB, battery 25.9 °C, USB powered. KGSL returned `0 0` (censored, not 0% utilization). No two observations in a valid window, hence no CPU/device-busy delta or distribution. `ps -A` showed no active `xray` or `mihomo` process; a resident `libportal_agent.so` is not proof of an active tunnel or Xray work. CPU attribution UI/core is N/A.

## VPN, logcat and wakelocks

| Check | Result |
|---|---|
| Portal Simple connection, selected server, VPN CONNECTED, functional HTTPS | N/A — secure lock prevents selecting Simple/server or connecting. |
| Active-VPN logcat 60–120 s, top-15 tags/frequency, errors/repetition and nettraffic/poll | N/A — no active VPN to measure; no unrelated logcat was harvested. |
| Active-VPN `dumpsys power` / `batterystats --charged` app wakelocks | N/A — no active VPN; no background attribution possible. |
| 10-second CPU/GPU tails | N/A — no active-VPN intervals. |

## Comparison to build 332

Prior **Samsung** USB-powered Portal 0.8.01/build 332 dashboard (Portal network mode): app CPU min/median/max **121.80 / 123.71 / 125.63%** and device-wide GPU **77.26 / 78.83 / 80.57%**. Home-on app CPU **0.10 / 0.80 / 5.59%**; Home-off absent. The referenced Happ and Incy dashboard CPU medians were 47.66% and 26.75%. Those are not same-device/same-mode controls for Motorola 0.8.04. **Regression/improvement, hottest phase, and principal consumer (Flutter UI versus Xray/TUN versus background timer/log) cannot be determined.** The Samsung battery screenshots are user-reported symptoms, not measurements from this Motorola run.

## State and recovery

The only test-device action was **read-only ADB inspection**; no tap, sleep/wake key, VPN connection, Auto Fastest change, Android setting, or Chrome tab action occurred. Samsung `R5CX1361VPT` was not addressed by any device command. Motorola was still awake (`mWakefulness=Awake`, display `ON`) but **locked**, not unlocked; no unlock bypass was attempted. The owner must unlock Motorola before the three requested windows can be started. Screen-off may engage secure keyguard again; if it does, stop, wake with non-toggling WAKEUP and report locked state rather than attempting to bypass it.

The original 332 sampler/analyzer sources exist in the Portal repository as `tool/energy_compare_sample.py` and `tool/energy_compare_analyze.py` (the named scratch `.py` files are absent; only `.pyc` remains). This run's pinned read-only sampler is `energy-369-motorola-sample.py` beside the report; it includes every process with UID 10246 and aborts on lock. The sole JSONL is a **preflight**, not any requested measurement window. No active-VPN log trace exists.