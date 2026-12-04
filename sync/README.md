For user-facing pairing steps and current screenshots see [PAIRING.md](../docs/PAIRING.md).

# Better Clipboard 0.4 — LAN exchange

0.4 beta supports saved trusted devices and LAN text/PNG exchange. The legacy one-use invitation dialog remains under Advanced connection. It is an optional troubleshooting path, not the normal pairing flow.

## Paired devices (experimental)

macOS now exposes **Общий буфер…** and Offline / Manual / Online in Settings.
The saved-device helper uses persistent public-key trust, matching-code approval
on both screens, discovery and automatic reconnect. Manual sending is a context
menu on a specific history item; Online shares eligible local text/PNG and uses
version ordering to avoid applying older arrivals. Offline retains pairing while
closing networking. The old invitation window remains under advanced connection.

This path passed native Mac A/B discovery, matching-code pairing, selected-item
text/PNG transfer, source filtering and saved-pair reconnect checks. Windows now
has the same modes and device UI, with isolated regression tests. Live independent
Mac/Windows UX and clipboard acceptance remain pending.
See [PAIRED-PROTOCOL.md](PAIRED-PROTOCOL.md) for the frontend contract and exact
limits. The public beta release notes document the remaining live cross-platform checks.

## Build

- Windows: Windows PowerShell, .NET Framework and Go 1.26 or newer. Run the existing windows/build.ps1. The output folder contains BetterClipboard.exe and BetterClipboardLink.exe. Both files need to stay together. BETTER_CLIPBOARD_GO can point to a local Go installation.
- macOS: Xcode command line tools and Go 1.26 or newer. Run build.sh for a native app or package.sh 0.4.0-beta.3 for a universal native installer inside a DMG. The helper is included and signed with the app.

## macOS regression checks

After `./build.sh`, run `Tests/run-lan-pipe.sh` and `python3 Tests/lan-transport.py`
from the repository root. The first check verifies that short helper events arrive
without waiting for stdout to close and that fragmented/batched JSON lines stay
intact. It needs only Command Line Tools, without XCTest. The second check runs two
packaged helpers over loopback, transfers Russian text and PNG in both directions,
and checks certificate pinning, one-use invitations and peer disconnect. It needs
Python 3 and does not print invitations or clipboard content. These checks do not
replace app-to-app testing of menus, history and pasting on Mac and Windows.

## Protocol

The helper accepts JSON-lines commands on stdin and emits events on stdout. TCP binds to the chosen local address on an ephemeral port. Pairing uses TLS 1.3, the SHA-256 fingerprint of an ephemeral certificate and a random 256-bit one-use token. The invitation authenticates the server and possession of its token authorizes the client. The connection is full duplex. A new session requires a fresh invitation.

Text is UTF-8 and limited to 1 MiB. PNG is limited to 32 MiB and 40 megapixels. Pairs are kept in process memory. Clipboard items are sent only by explicit action and added to the peer's existing history.

Additional macOS checks: `Tests/run-clipboard-queue.sh`,
`Tests/run-promised-clipboard.sh`, and `Tests/run-pasteboard.sh`. They use synthetic
content and private named pasteboards, including a real delayed cross-process PNG
provider. Run `go -C sync test -race ./...` for the v2 identity/session tests.

## First launch and permissions

macOS opens a permission wizard before background capture/sharing starts. It uses
native Bonjour from the GUI process for the Local Network request, and links to
Accessibility, supported clipboard privacy and login-items approvals. Completion
can be deferred; reopen **Разрешения…** from the app menu or Settings. Ad-hoc code
identity changes offer a recheck, while the same build remembers the decision.

Windows offers a LAN permission wizard once per helper path. Only an
explicit **Allow local network** click requests system elevation and creates
helper-specific Private/LocalSubnet TCP and UDP5353 rules. No Public-profile or
global firewall changes are made; declining leaves local clipboard usable. Rule
changes are verified after the operation. Real UAC acceptance remains untested;
isolated tests substitute the process/rule adapter.

`Tests/run-local-network-permission.sh` tests the real native Bonjour self-discovery
probe and cancels its temporary browser/listener. It requires local multicast.
