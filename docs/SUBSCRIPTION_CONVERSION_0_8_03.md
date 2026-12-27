# 0.8.03 subscription conversion findings

## Reference: subconverter

The [subconverter README](https://github.com/tindy2013/subconverter) lists Clash and V2Ray as both source and target formats. It does **not** list a full Xray client JSON target. Its [example configuration](https://raw.githubusercontent.com/tindy2013/subconverter/master/base/pref.example.ini) builds Clash groups from `custom_proxy_group` node-matching expressions and rules from `[rulesets]` entries plus a rule-base template. `overwrite_original_rules=false` is its default. This is a node-and-template transformation, not a reversible translation of two cores' routing models. Do not send a subscriber URL to a public conversion service: it is a credential.

## Local experiments and supported directions

- The pinned Portal Go decoder accepted a synthetic mixed VLESS/Trojan link list as two Mihomo proxies (`TestDecodeMixedSubscriptionForMihomo`). Portal now supplies a minimal `MATCH` group/rule when it converts links; a raw list has no provider-owned service filters. The Dart Simple converter also accepts complete VLESS/VMess/Trojan lists and rejects a list if any member cannot be converted, rather than silently dropping nodes.
- The pinned Go decoder extracted a VLESS node from synthetic Xray JSON containing a balancer, loopback and burst observer (`TestDecodeXrayDocumentNodesForMihomo`). This direction is **opt-in and node-only**: it creates a separate Mihomo document, never maps the reserve route or observer, and keeps the original Xray document byte-for-byte in the Simple sibling. The dialog warns about that loss. The choice persists and the node-only conversion repeats on refresh. The Network document gets a generic `MATCH` rule, not fabricated service categories.
- Full Mihomo YAML → Xray client JSON is **not lossless and is not offered**. Mihomo `proxy-groups`, rules, rule providers, DNS and URL-test semantics have no automatic equivalent in an Xray server document. A panel-supplied Xray format is used unchanged when available. WireGuard has its separate existing path. Unsupported share-link protocols/transports are not advertised as Simple-ready merely because Mihomo can decode them.
- The service-rule import dialog lists named groups referenced by inline Mihomo `rules`, excluding the default `MATCH`/`FINAL` target. Declined groups' matching rules are omitted only from the applied Network copy; the downloaded YAML, proxy groups and providers remain intact. This is not a general subconverter rule-provider/template implementation; nested `sub-rules` and external rule-set content are not selectively expanded.

## Verification boundary

The synthetic Go conversion tests and Flutter parser, import, persistence, runtime-apply and preservation tests pass. No 0.8.03 APK was built or installed on Motorola `ZY22BFXN4N` in this worktree; the connected device was not modified. A parsed node and a passing static preflight do not prove that the installed cores start or that its remote server is reachable.
