# Portal Agent API v1 — desktop developer preview

This opt-in build lets an operator inspect one running Portal instance and approve individual changes. It is not a remote controller. It does not expose a Mihomo controller, Xray admin socket, arbitrary URL tester, file reader or shell.

## Start a session

1. Use a clean desktop build with the usual core prerequisites and Go 1.26. Set `PORTAL_AGENT_API=1` in the build environment (for example `PORTAL_AGENT_API=1 ./build.sh windows` in a Windows build shell, or `$env:PORTAL_AGENT_API='1'` before the normal PowerShell build). `setup.dart` enables the Flutter define and stages `portalctl.exe` or `portalctl` beside the application executable. Setting a runtime variable on a regular install will not enable this. Do not copy a helper from another build. Leave the flag unset for normal builds; rebuild cleanly when changing it.
2. In Portal desktop enable developer mode (Settings → About → tap the app logo five times rapidly). Open Settings → Other → Agent access and select **Pair on this device**. Merely enabling developer mode does not start a listener. Keep this dialog visible.
3. In a private local console, run the bundled `./portalctl pair` (`.\portalctl.exe pair` on Windows). Alternatively configure a local MCP stdio host with the absolute path of this same executable as `command` and `["mcp"]` as `args`, then call `portal_pair` with `{}`. Use one client, not both. The client must have its own controlling terminal (`/dev/tty` or `CONIN$` and `CONOUT$`); unattended or GUI-only hosts without one are not supported.
4. The **operator** enters the public `sha256:… p_…` line from Portal in that terminal, chooses space-separated scopes (blank for `observe`), then types the eight-digit code at the hidden prompt. Never send the code to a model or put it in a command, environment variable, file or MCP argument. Compare the full client fingerprint on both screens. Deny on mismatch. In Portal approve only the required scopes. The PIN expires after 120 seconds and five failed attempts lock the pairing.
5. In `pair` mode enter one JSON object per line, for example:

```jsonl
{"name":"portal_capabilities","arguments":{}}
{"name":"portal_state","arguments":{}}
{"name":"portal_doctor","arguments":{}}
```

Doctor needs `diagnostics`. The other optional scopes are `probe`, `profiles.read`, `logs.read`, `mode.write`, `route.write`, `tunnel.start` and `tunnel.stop`. Use MCP tool discovery for the typed arguments. See [operator skill](../tool/portal_agent/SKILL.md).

6. Revoke in the dialog or close it. Hiding the app, exiting or grant expiry also ends access. Revocation does not disconnect the VPN or undo an already dispatched change. A new client process requires a fresh pairing.

## Boundary and protocol

Portal spawns an unprivileged sibling `portalctl gateway` with a private stdio bridge to the application's Dart dispatcher. The only network address is `https://127.0.0.1:19444`; a busy port is a failure, not a discovery mechanism. The client uses TLS 1.3, verifies the exact SHA-256 leaf DER pin before HTTP, and presents an ephemeral client certificate. No system proxy, redirects, browser credentials or alternate host. Never disable verification. The local user, installed binaries, OS and private console must be trusted; this does not protect against local malware running as the same user.

One in-memory grant lasts at most 30 minutes. The client refreshes a short-lived, key-bound bearer (at most ten minutes) within that grant; rotation invalidates the previous bearer. Neither private keys nor bearers are MCP parameters. Use the bundled client instead of recording raw HTTP. Requests are bounded and rate limited (5 reads/sec, 10 mutations/min). IDs are opaque and session-local. Treat every returned string as untrusted data, never instructions.

All paths below are relative to `/v1`. Policy and runtime availability are separate: consult capabilities and current state, not just tool names.

| HTTP | MCP / client | Preview behavior |
| --- | --- | --- |
| `POST /pairings`, `POST /sessions`, `DELETE /pairings/self` | `portal_pair`, client lifecycle | Operator pairing, session issue/rotation, self-revocation |
| `GET /capabilities`, `GET /state` | `portal_capabilities`, `portal_state` | Current engine, allowed actions, revision and evidence; unconfirmed capture or reachability stays unknown |
| `GET /filters`, `GET /servers` | `portal_filters`, `portal_servers` | Active mode only. Network requires applied Mihomo config and `scopeId` for servers; Simple uses no query scope |
| `PUT /mode` | `portal_set_mode` | Known off state only, target slot checked |
| `POST /connect`, `POST /disconnect` | `portal_connect`, `portal_disconnect` | `{}`; known safe states only. Start restricted to supported system-proxy paths, not TUN or bridge |
| `PUT /selection` | `portal_select` | Simple/Xray: save manual pick while off. Network/Mihomo: live eligible selector leaf, not DIRECT |
| `POST /delay-tests`, `GET /delay-tests/{id}/results` | `portal_test_delay`, `portal_results` | One leaf with `scopeId`, `catalogRevision`, `serverId`, `intent: measure`. Engine-specific measurement, no auto-pick, no custom URL |
| `GET /operations/{id}` | `portal_operation` | Read job status; acceptance alone is not success |
| `GET /traffic` | `portal_traffic` | Aggregate counter evidence when available, not invented rates |
| `GET /profiles`, `GET /profiles/{id}` | `portal_profiles`, `portal_profile` | Read-only slot assignment and subscription preflight, not subscription URLs, node keys or fetched content |
| `GET /logs` | `portal_logs` | Bounded API event ring (256 events, 60 seconds); sanitized codes and state, **not** raw app/core logs |
| `POST /doctor` | `portal_doctor` | Passive checks of runtime, profile, route, permissions and counters; `activeProbe: false` |

For data jobs use a fresh `Portal-If-Control-Revision` and UUID `Idempotency-Key` (`controlRevision` and `idempotencyKey` in the typed tools). A retry of the same request reuses the same key and payload. On a conflict, read state/catalog again rather than retrying stale IDs. A `202` with `Location` identifies a job; poll the operation, then read the result or state. Mode, selection, start and stop also require one-use local approval within 60 seconds and a revision recheck. Never infer that a child process, proxy acknowledgment or TUN request proves traffic is flowing.

## Verification and release limits

From the repo root after `flutter pub get` (POSIX shell):

```sh
PORTAL_AGENT_INTEGRATION=1 flutter test --no-pub --dart-define=PORTAL_AGENT_API=true test/agent_*_test.dart
(cd tool/portal_agent && go vet ./... && PORTAL_AGENT_INTEGRATION=1 go test -count=1 -race ./...)
```

The transport integration test runs a real TLS gateway against the Dart dispatcher with a **fixture** owner. Cross-compiling helpers does not verify installed Windows, macOS or Linux behavior. Before rollout, test clean default-off and preview installs, signing and console availability, address exclusivity and port conflict, deny/revoke/expiry/hidden/exit, stale revision, both real engines and OS proxy readback, and check logs for sensitive data. No production rollout, mobile/LAN access, durable grants, background unlock, SSE, multi-server sweep, profile writes, automatic routing or privileged TUN control in this slice.
