# Portal 0.8.01 — Filter Data Layer API (UI agent handoff)

Worktree: `07-integration/worktrees/integration-081`, branch `feature/0.8.01-filter-data`.
Data layer is DONE and tested. The chosen Corner Rows layout
(`portal_filter_circuit.dart`, `hero.dart`) has landed and consumes this
contract exactly as written below. This document is the integrated contract.

## One file

`lib/views/dashboard/portal_filter_flow.dart` owns everything:

- `PortalFilterFlowLedger` — pure, testable ledger (event feed + snapshot in, rows/tooltips out)
- `PortalFlowNotifier` / `portalFlowProvider` — the one provider; state int bumps on movement
- `PortalFilterFlow` — one filter row
- `PortalFilterTooltip`, `PortalConnectionFlow` — on-demand tooltip contract
- `PortalFilterTarget` — routing target enum

## Rows: `notifier.visible(subscriptionFilters, now)`

Returns up to **11 rows** every build (pure, no I/O):

- Row 0: the **DIRECT aggregate row** (`name == 'DIRECT'`, `target == direct`,
  `reserved` when no DIRECT traffic moved in 5 min). It feeds the
  noninteractive 'Прямо' hub display and is **not a card**. Its bytes are
  the sum of every flow whose chain really exits DIRECT — anonymous flows
  and named-group flows alike, each counted exactly once.
- Rows 1..10: up to **ten named rows** with movement in the last 5 minutes,
  ranked by speed, then recency, then profile order. Nothing fictitious is
  ever emitted; REJECT chains never become rows or DIRECT bytes.

A named row's `target` comes from its flows' **actual exit**:

- Chains exiting DIRECT keep their group name on a `direct` row: the card
  sits in the upper-right direct cluster, plugs into the hub, and its bytes
  are **also** summed inside the hub aggregate.
- Every other chain is a `portal` row feeding the Portal picture.
- One name whose traffic splits across both exits becomes **two honest
  rows**, one per target, keyed by `(name, target)` — the direct card
  carries only its DIRECT-side bytes, the portal card only the rest.

`PortalFilterFlow` fields:

| Field | Meaning |
|---|---|
| `name` | subscription group name, or `'DIRECT'` for the hub aggregate |
| `bytesPerSecond` | combined rate (existing circuit lanes use this) |
| `uploadBytesPerSecond` / `downloadBytesPerSecond` | split rates — the new UI contract |
| `active` | moving inside the 2 s live window |
| `reserved` | empty DIRECT aggregate (render the hub's '—' state) |
| `target` | the row's actual routing target: `direct` for real DIRECT exits, `portal` otherwise |
| `countryCode` | two-letter code **only when every moved flow's chain agrees on one flag**; `null` = neutral, never guess |
| `openConnections` | open connections from the latest real `getConnections` snapshot (0 until the first snapshot) |
| `isDirect` | `target == PortalFilterTarget.direct` |

## Routing split (the 'Прямо' switch)

- Portal rows → **Portal** visuals. Their bytes belong to the Portal only.
- The DIRECT aggregate row → the **'Прямо' Direct switch** hub display. Its
  `bytesPerSecond` is the aggregate switch speed; per-connection individual
  speeds live in its tooltip (`tooltipFor('DIRECT', ...)`). Named direct
  rows keep their own cards next to the hub; their bytes appear on the card
  **and** inside the hub aggregate (the hub is a display of all DIRECT
  bytes, never a duplicate card).
- Portal totals must NOT absorb DIRECT bytes — filter on `target` in any sum.
- A row claims `countryCode` only on full agreement (e.g. `'DIRECT 🇷🇺'` chains);
  mixed/unknown stays `null`.

## Tooltip: `await notifier.tooltipFor(name, subscriptionFilters, {target, now})`

Returns `PortalFilterTooltip?` (`null` only for a name that is neither DIRECT
nor a selected subscription filter). `target` selects which of a split name's
cards is asked about — pass the row's `PortalFilterFlow.target`; it defaults
to `portal`, and the `'DIRECT'` name always means the direct aggregate.

| Field | Meaning |
|---|---|
| `name`, `target`, `upload/download/bytesPerSecond`, `active`, `countryCode` | same split aggregate the row shows at open time |
| `openConnections` | exact count of open connections for this filter and target |
| `fromSnapshot` | `true` = count/list came from a real `getConnections` answer; `false` = event-feed fallback (counts only flows that moved in the last 2 s) |
| `connections` | at most 6 `PortalConnectionFlow`, fastest first |

`PortalConnectionFlow`: `id`, split `uploadBytesPerSecond`/`downloadBytesPerSecond`,
`active` (moved in live window; snapshot-only connections appear with 0 rates and
`active == false`), `countryCode` (from that connection's own chain, exit node
first, `null` when neutral), `host`.

**Host is display-only — it is a private URL and must never be logged
anywhere (no print/debugPrint/log collection).** The data layer adds zero
logging; the UI must not add any either.

## Snapshot policy (already enforced — UI does nothing)

- No background polling. A snapshot happens through the existing
  `coreHandlerProvider.getConnections()` only when: the circuit gains focus,
  the event feed reports unknown ids, or **a tooltip opens** and the last
  successful snapshot is older than 2 s (concurrent opens share one in-flight
  call). The 5 s baseline throttle is untouched and the tooltip path bypasses
  it deliberately.
- Counts are safe: they come from the latest real `getConnections` answer
  (authoritative open set), never from the historic requests list. An empty
  answer means zero open connections. Visibility toggles and mode switches
  discard the stale snapshot; then the next tooltip forces a fresh one.
- Idle/long-gap counter protections, baseline resume, mode switches and all
  prior event-feed behavior are preserved.

## Layout contract (landed in `portal_filter_circuit.dart`)

- The DIRECT aggregate row is the hub display, never a card. The hub is
  noninteractive, sits at the Portal's upper right, and its outgoing cable
  leaves the circuit upward.
- Named `direct` cards fill the right column from the top; ordinary portal
  cards fill the left column first and overflow into the lower-right rows
  below the direct cluster (never above row 1, so a portal track cannot
  cross the hub). At most ten named cards total.
- Card route marks come from `_routeMark(flow.countryCode)` — a real flag
  only when the chain carried one, a neutral dot otherwise, never a guess.
- `hero.dart` wires the one on-demand seam: `detailsLoader` maps
  `tooltipFor(flow.name, target: flow.target)` to `PortalFilterDetails`.
  Connection hosts stay display-only and are never logged.
