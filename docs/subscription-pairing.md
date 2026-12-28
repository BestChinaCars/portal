# Local subscription QR pairing

The receive panel opens automatically on the first/empty dashboard, the add form,
subscription list/picker/sort sheet, and subscription editor. Its scan action uses
the existing camera or image decoder; ordinary subscription QRs import locally.
TV layouts use a larger QR and a D-pad-focusable scan action. The receiver's
primary instruction asks for a smartphone that already has the subscription;
the trusted-Wi-Fi/five-minute warning is a smaller caption. The scanner prompt
remains generic because the same scanner handles ordinary subscription QRs.

## Invitation and transfer

The receiver creates an ephemeral HTTP listener on the LAN address discovered by
`LinkReceiver.lanHost()`. The QR contains only a one-use invitation, never a saved
subscription:

```text
portal-pair://<private-ipv4>:<port>/v1?token=<32-base64url-chars>&expires=<unix-milliseconds>
```

The token is generated from 24 secure random bytes. An invitation lasts five
minutes and accepts one valid import attempt, including an attempt whose import
fails. Malformed or unauthorized requests do not consume it. Expiry is enforced
both before sending and before claiming the receiving session.

The scanner distinguishes this scheme from ordinary subscription links. It
rejects unknown versions, noncanonical/public/loopback/link-local addresses,
DNS names, missing or duplicate parameters, invalid ports/tokens, and expired or
excessively future timestamps. Both devices need reasonably synchronized clocks.
The protocol currently requires IPv4 on the same reachable private network.

After scanning, the sender checks the saved subscriptions to send. The current
subscription (or the first, if none is current) starts selected. A lone saved
subscription needs no checkbox, just Send. Unchecking every subscription disables
Send. Entering a manual link sends **only** that link, never the checked set.
A confirmation dialog shows the receiving address and warns that transfer is
unencrypted and intended for trusted Wi-Fi. Local-file-only profiles are not
exported; they require a subscription link.

The sender makes a direct request, without a proxy or redirects:

```http
POST /v1/subscription
Authorization: Bearer <invitation-token>
Content-Type: application/json

{"links":["<subscription-link-1>","<subscription-link-2>"]}
```

Only this endpoint and method are accepted. Browser-origin requests are rejected.
Bodies must contain exactly a nonempty `links` list of at most 16 valid subscription
URLs, be valid UTF-8/JSON, and be no larger than 16 KiB. Body inactivity is
limited to five seconds. The sender has a five-second connection timeout and
a two-minute overall deadline.

The receiver validates **every** link before claiming the session, then imports
sequentially via the existing `addProfileFromLink` path with `interactive: false`
and `navigateToProfiles: false`. There are no configuration-choice,
age-secret-key, or device-header question dialogs. Imports requiring additional
input fail. HTTP 200 is returned only after **all** imports succeed. On the first
failed import, the receiver stops and returns 422; earlier successful imports
remain saved (no rollback), and later links are not attempted. The token is
consumed even on failure. Concurrent/replayed attempts return 410 while the
listener remains alive. The phone reports success only after HTTP 200.

## Lifetime and trust boundary

Hidden pages, backgrounding and disposal invalidate unclaimed sessions. Returning
to the page creates a new invitation. Expired/used invitations show a renewal
control. Disposal during an import waits for its HTTP acknowledgement before
closing the listener: the first successful import can replace the empty screen.

This is trusted-LAN HTTP, not end-to-end encryption or Internet pairing. Someone
who sees the QR can use its capability until it expires; an observer on the LAN
can read the transferred link. Do not use shared/untrusted Wi-Fi. Subscription
links and invitation tokens are not logged. Router client isolation, OS local
network permission, firewalls or a VPN's LAN routing policy can prevent pairing.
There is no discovery service, cloud relay, automatic retry or persistent pairing.

## Regression checks

- Parser and real loopback transport tests cover malformed input, authorization,
  expiry, single use, concurrent requests, failed imports, and acknowledgement
  surviving receiver disposal.
- Widget tests use an injectable transport/scanner for local import versus manual
  remote delivery, silent import, page visibility and TV D-pad interaction.
- Render tests decode the actual full-screen phone/TV QR image using the existing
  ZXing path, and assert scan-button visibility and ordering.
- Test the actual empty dashboard, not only its embedded add form: surrounding
  layout must scroll without hiding or overflowing the receive controls.
- Generate localization with `flutter pub run intl_utils:generate` after targeted
  edits to all seven ARB files; restore incidental `pubspec.lock` changes.

Before release, exercise a physical phone and TV on the same trusted Wi-Fi, with
and without the VPN active, including camera permission, firewall denial, expiry,
and replay. Automated tests do not establish device-level network reachability.
