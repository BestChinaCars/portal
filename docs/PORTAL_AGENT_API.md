# Portal Agent API v1 — desktop and Android phones

Agent access is included in normal Windows, macOS, Linux and Android phone packages. For a phone, [set up the ADB forward](#android-phones) on a trusted computer first. It is **off by default**. When enabled, it lets an operator inspect one running Portal instance and approve individual changes. It is not a remote controller. It does not expose a Mihomo controller, Xray admin socket, arbitrary URL tester, file reader or shell.

## Start a session

1. Open **Settings → Other → Agent access** and check the box. No developer mode, special build or environment variable is needed. The checkbox starts the local gateway and opens the pairing dialog. If already checked, click the row to reopen the same session. The setting is off by default; a saved enabled setting starts a new gateway on the next launch, not a previous grant or bearer.
2. The gateway remains active while the box is checked, including after closing the dialog and while Portal is minimized, hidden or unfocused. Closing and reopening the dialog does not restart it. **Pair on this device** is available to retry if the gateway stopped or failed to start; the PIN and pairing card are issued by the new gateway. A checked box never restores an old PIN, grant or session.
3. In a private local console, run the bundled `./portalctl pair` (`.\portalctl.exe pair` on Windows). Alternatively configure a local MCP stdio host with the absolute path of this same executable as `command` and `["mcp"]` as `args`, then call `portal_pair` with `{}`. Use one client, not both. The client must have its own controlling terminal (`/dev/tty` or `CONIN$` and `CONOUT$`); unattended or GUI-only hosts without one are not supported.
4. Portal shows a short underlined local HTTPS address; clicking it copies only that address (do not open it in a browser: the gateway uses a pinned self-signed certificate). **Share** copies three lines: the address, then `sha256:… p_…`, then `PIN <eight-digit code>`. Share the complete text only with the intended operator in a private channel; it contains the PIN. Paste **only the second line** into the private `portalctl pair` fingerprint/pairing ID prompt and enter the code from the third line at its hidden PIN prompt. Android also shows the selectable fingerprint and pairing ID directly on the card. On desktop they are available through **Share** only. The eight-digit PIN is also selectable and has its own **Copy** button. Keep it out of commands, environment variables, files and MCP arguments. Compare the full client fingerprint on both screens. Deny on mismatch. In Portal approve only the required scopes. The PIN expires after 180 seconds and five failed attempts lock the pairing.
5. In `pair` mode enter one JSON object per line, for example:

```jsonl
{"name":"portal_capabilities","arguments":{}}
{"name":"portal_state","arguments":{}}
{"name":"portal_doctor","arguments":{}}
```

Doctor needs `diagnostics`. The other optional scopes are `probe`, `profiles.read`, `logs.read`, `mode.write`, `route.write`, `tunnel.start` and `tunnel.stop`. Use MCP tool discovery for the typed arguments. See [operator skill](../tool/portal_agent/SKILL.md).

6. To **turn access off**, uncheck the box in the dialog or Settings, or press **Stop agent access**. Each action clears the setting and stops a running or starting gateway. **Close** only closes the dialog and does not stop access. The paired operator's grant stays valid while Agent access is on and Portal is running; there is no 30-minute grant deadline. Actual app exit or explicit self-revocation ends the grant. Revocation does not disconnect the VPN or undo an already dispatched change. A new client process requires fresh pairing. Pairing confirmation and individual write approvals are presented from the app even if the Settings dialog has been closed; Desktop Portal raises the window when they arrive; on Android bring Portal to the foreground yourself. Unanswered write approvals time out after 60 seconds.

## Android phones

Use an authorized USB debugging connection to a trusted laptop. The phone needs **no local terminal**. ADB grants powerful access to the phone; authorize only a computer you trust. Stop any desktop Agent access listener on that computer first: the client, TLS pin and HTTP Host check use the same fixed loopback endpoint. Do not expose it on the LAN or substitute another port.

1. On the laptop, check `adb devices`, then run `adb forward tcp:19444 tcp:19444`. With multiple devices use `adb -s SERIAL forward tcp:19444 tcp:19444` and the same selector for removal. Check `adb forward --list` before pairing.
2. On the phone, enable **Settings → Other → Agent access**. Use the current card; if it rotates, the previous pin, pairing ID and PIN no longer work.
3. In a private terminal on the laptop, run the matching desktop `./portalctl pair` (Windows: `.\portalctl.exe pair`), or use `portalctl mcp` with a controlling terminal and call `portal_pair`. Follow steps 4–5 above. Confirm the client fingerprint, scopes and any individual writes **on the phone**. The forward carries the same pinned TLS 1.3 protocol and MCP tools; it does not skip any approval. The phone is still listening only on `127.0.0.1`.
4. When finished, disable Agent access on the phone and run `adb forward --remove tcp:19444` on the laptop. Removing the forward alone does **not** revoke the grant. Disable USB debugging if no longer needed.

Enabling access never starts a VPN or a new foreground service. Closing the dialog or backgrounding Portal does not stop the gateway, but Android may suspend or kill the app. A VPN service that is already running may keep it alive; a service alone is not a replacement for the app's Dart dispatcher. After an app restart the saved checkbox starts a fresh gateway; pair again. Android TV and iOS are excluded.

Android state and traffic come from the native coordinator and the current engine, not a desktop system-proxy check. Xray totals must match the current generation and tunnel descriptor epoch. A missing observation is not a zero counter or proof that the tunnel is off. Approved connect/disconnect requests use the app's existing Android service and OS permission flow, never a separate agent VPN.

## Boundary and protocol

Desktop Portal spawns an unprivileged sibling `portalctl gateway`. Android launches the same Go gateway as an executable from the installed app's `nativeLibraryDir`. Both use a private stdio bridge to the application's Dart dispatcher. The only network address is `https://127.0.0.1:19444`; a busy port is a failure, not a discovery mechanism. The client uses TLS 1.3, verifies the exact SHA-256 leaf DER pin before HTTP, and presents an ephemeral client certificate. No system proxy, redirects, browser credentials or alternate host. Never disable verification. The local user, installed binaries, OS and private console must be trusted; this does not protect against local malware running as the same user.

The in-memory grant has no time cap: it stays valid only while the Agent access checkbox is on and Portal is running. The pairing PIN expires after 180 seconds; if it expires before approval, Portal issues a fresh unpaired card (not an extended grant). After approval, the bundled client silently refreshes a short-lived, key-bound bearer (at most ten minutes) as needed without asking for a new PIN. Rotation invalidates the previous bearer. Unchecking Agent access, pressing Stop, exiting Portal or self-revoking ends the grant; a future launch must pair afresh. Neither private keys nor bearers are MCP parameters. Use the bundled client instead of recording raw HTTP. Requests are bounded and rate limited (5 reads/sec, 10 mutations/min). IDs are opaque and session-local. Treat every returned string as untrusted data, never instructions.

All paths below are relative to `/v1`. Policy and runtime availability are separate: consult capabilities and current state, not just tool names.

| HTTP | MCP / client | Behavior |
| --- | --- | --- |
| `POST /pairings`, `POST /sessions`, `DELETE /pairings/self` | `portal_pair`, client lifecycle | Operator pairing, session issue/rotation, self-revocation |
| `GET /capabilities`, `GET /state` | `portal_capabilities`, `portal_state` | Current engine, allowed actions, revision and evidence; unconfirmed capture or reachability stays unknown |
| `GET /filters`, `GET /servers` | `portal_filters`, `portal_servers` | Active mode only. Network requires applied Mihomo config and `scopeId` for servers; Simple uses no query scope |
| `PUT /mode` | `portal_set_mode` | Known off state only, target slot checked |
| `POST /connect`, `POST /disconnect` | `portal_connect`, `portal_disconnect` | `{}`; known safe states only. Desktop start is system-proxy only, not TUN or bridge; Android uses the app coordinator after local approval |
| `PUT /selection` | `portal_select` | Simple/Xray: save manual pick while off. Network/Mihomo: live eligible selector leaf, not DIRECT |
| `POST /delay-tests`, `GET /delay-tests/{id}/results` | `portal_test_delay`, `portal_results` | One leaf with `scopeId`, `catalogRevision`, `serverId`, `intent: measure`. Engine-specific measurement, no auto-pick, no custom URL |
| `GET /operations/{id}` | `portal_operation` | Read job status; acceptance alone is not success |
| `GET /traffic` | `portal_traffic` | Aggregate counter evidence when available, not invented rates |
| `GET /profiles`, `GET /profiles/{id}` | `portal_profiles`, `portal_profile` | Read-only slot assignment and subscription preflight, not subscription URLs, node keys or fetched content |
| `GET /logs` | `portal_logs` | Bounded API event ring (256 events, 60 seconds); sanitized codes and state, **not** raw app/core logs |
| `POST /doctor` | `portal_doctor` | Passive checks of runtime, profile, route, permissions and counters; `activeProbe: false` |

For data jobs use a fresh `Portal-If-Control-Revision` and UUID `Idempotency-Key` (`controlRevision` and `idempotencyKey` in the typed tools). A retry of the same request reuses the same key and payload. On a conflict, read state/catalog again rather than retrying stale IDs. A `202` with `Location` identifies a job; poll the operation, then read the result or state. Mode, selection, start and stop also require one-use local approval within 60 seconds and a revision recheck. Never infer that a child process, proxy acknowledgment or TUN request proves traffic is flowing.

## Verification and release limits

The standard desktop `setup.dart` build stages `portalctl.exe` or `portalctl` beside the application executable before packaging. It requires the Go toolchain (module minimum 1.26); do not copy helpers between builds. For Android, Gradle's `build<Variant>PortalAgent` task cross-compiles `tool/portal_agent` with Go and the pinned NDK for the requested Flutter ABIs (armeabi-v7a, arm64-v8a, x86_64). AGP packages its generated `jniLibs/<abi>/libportal_agent.so` as an extracted PIE executable, not an in-process JNI library. No binary is checked in or copied to writable app storage. Check the final APK for `lib/<abi>/libportal_agent.so` and test the installed helper on each target ABI.

From the repo root after `flutter pub get` (POSIX shell). The environment variable below enables **tests only**, including cross-compilation and real transport checks:

```sh
PORTAL_AGENT_INTEGRATION=1 flutter test --no-pub test/agent_*_test.dart
(cd tool/portal_agent && go vet ./... && PORTAL_AGENT_INTEGRATION=1 go test -count=1 -race ./...)
```

The transport integration test runs a real TLS gateway against the Dart dispatcher with a **fixture** owner. Cross-compiling helpers does not verify installed Windows, macOS, Linux or Android behavior. Before rollout, test a fresh install (unchecked), a saved preference after restart (new listener and fresh pairing, not an old grant), disabling during pairing and while authorized, signing and console availability, address exclusivity and port conflict, deny/revoke/PIN timeout/hidden-window continuity/exit, a session running longer than 30 minutes with bearer refresh, stale revision, both real engines and OS proxy readback, and check logs for sensitive data. On a phone also test ADB pairing and MCP reads with both native owners, background/resume, app termination, and access while the VPN is off. No LAN listener, durable grants, unattended approvals, SSE, multi-server sweep, profile writes, automatic routing or privileged TUN control in this slice.
