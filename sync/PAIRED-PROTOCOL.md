# Paired-device IPC and File Transfer Protocol (v2 + `files-v1`)

Launch the helper with `--service PRIVATE_STATE_DIRECTORY`. This selects the
paired-device protocol (separate from legacy stdin invitations). One running
service owns the state directory via an OS file lock. On startup, leftover
`file-transfers/partial-*` staging directories from interrupted sessions are
removed automatically while completed `ready-*` directories remain available.

JSON lines retain capitalized field names. `Data` is base64 bytes.

## Frontend → Helper Commands

| Type | Fields | Meaning |
| --- | --- | --- |
| `mode` | `Mode`: `offline` / `manual` / `online` | `offline` closes networking and retains trust. `manual` connects to trusted peers and requires an explicit destination ID for outgoing sends. `online` enables automatic broadcast of new copies. |
| `policy` | `Clipboard`: bool, `Files`: bool | Independently enable text/PNG sync (`Clipboard`, default `true`) and file/folder sync (`Files`, default `false`). Disabling `Files` cancels in-flight file transfers. |
| `pause` | `ID`, `Paused`: bool | Temporarily suspend (`true`) or resume (`false`) all incoming and outgoing exchange with a specific paired device. Pairing trust and pause state persist in `trusted.json`. |
| `pairing_window` | `Approved`: bool | Enable unknown-device pairing only while the device chooser is visible; closing rejects pending requests. |
| `pair` | `ID` | Request pairing with a discovered device; never pair by name or IP alone. |
| `confirm` | `ID`, `Approved`: bool | Answer the displayed matching-code prompt. Both sides must approve. |
| `forget` | `ID` | Revoke saved key, cancel active transfers for that peer, and close its connection. |
| `send` | `ID` (optional), `Kind`: `text` / `png`, `Data` | Send text or PNG to `ID`, or broadcast in `online` mode when `Clipboard` policy is enabled. Never send invitations or secret-marked clipboard items. |
| `send_files` | `ID` (optional), `Paths`: `[]string` | Stream local files and folders (nested and empty directories supported) to `ID`, or broadcast to `files-v1` peers in `online` mode when `Files` policy is enabled. Paths inside `<state>/file-transfers` are never auto-broadcast. |
| `cancel_transfer` | `TransferID` | Abort an active outgoing or incoming file transfer without dropping the TLS session; partial data is removed immediately. |
| `retry_transfer` | `TransferID` | Restart a failed, cancelled, or completed outgoing file transfer from scratch using its original source paths. |
| `local_copy` | *(none)* | Advance the local Lamport clock when a non-shared local copy occurs, ensuring in-flight incoming downloads do not overwrite newer local clipboard contents. |
| `protect_files` | `Paths`: `[]string` | Mark `ready-*` cache directories currently referenced by the system clipboard as protected from TTL/quota eviction, and prune unreferenced expired/over-quota entries. |

## Helper → Frontend Events

| Type | Fields | Frontend behavior |
| --- | --- | --- |
| `identity` | `ID`, `Name`, `Mode` | Local identity, initial mode `offline`. Frontend sends `protect_files`, `policy`, and desired `mode`. |
| `mode` | `Mode` | Confirmed mode. |
| `device` | `ID`, `Name`, `Trusted`, `Connected`, `Paused`, `SupportsFiles` | Nearby candidate or paired device state (including persisted `Paused` state). |
| `device_gone` | `ID`, `Name`, `Trusted`, `Connected`, `Paused` | Remove expired unknown candidates; retain saved peers and active connections. |
| `pairing` | `ID`, `Name`, `Code` | Show matching-code confirmation; deny when chooser is closed. |
| `connected` / `disconnected` | `ID`, `Name`, `Trusted`, `Connected`, `Paused`, `SupportsFiles` | Update peer availability and file-transfer capability. |
| `received` | `ID`, `Name`, `Kind`, `Data`, `Apply` | Store in history with source device. Write to OS clipboard ONLY when `Apply=true`, `Mode="online"`, and `Clipboard=true`. |
| `file_transfer` | `TransferID`, `ReplacesID`, `Direction` (`outgoing`/`incoming`), `State` (`starting`/`transferring`/`ready`/`sent`/`cancelled`/`failed`), `ID`, `Name`, `Title`, `ItemCount`, `TransferredBytes`, `TotalBytes`, `SpeedBytesPerSec`, `RemainingSeconds`, `CanCancel`, `CanRetry`, `Apply`, `Paths`, `Text` | Render Hub transfer progress, speed, ETA, Cancel/Retry controls, and `Ready to paste` state. On incoming `State="ready"`, record top-level `Paths` in history and write them to the OS clipboard ONLY when `Apply=true`, `Mode="online"`, `Files=true`, and no newer local copy occurred since transfer start. |
| `error` | `Text` | Display connection or transfer error. |

## Wire Framing & Backward Compatibility (`files-v1`)

1. **Handshake negotiation**: During the mutual TLS 1.3 `pair`/`resume` hello exchange (`Version: 2`), peers advertise `Capabilities: ["files-v1"]`. Older `v0.4.0-beta.3` peers ignore unknown JSON fields and omit `Capabilities`; the session records `SupportsFiles=false`, keeping text/PNG `item` frames working identically while skipping file offers to legacy peers.
2. **Multiplexed transfer frames**: File transfers share the authenticated TLS 1.3 connection via bounded `256 KiB` `file_chunk` frames interleaved with `item` frames so large (`>1 GB`) transfers never block text/image clipboard sync or control commands:
   - `file_offer` (`TransferID`, `Counter`, `TotalBytes`, `Entries`) → receiver validates portable manifest paths, checks `Files` policy, evicts expired/over-quota unreferenced `ready-*` caches, verifies free disk space (`>= TotalBytes + 512 MiB` reserve), advances its Lamport clock to `max(clock, Counter)`, and replies `file_accept` (`Approved: true` or `Error` code).
   - `file_chunk` (`TransferID`, `Data`) → streams exact file contents and per-file 32-byte SHA-256 digests (`file_stream.go` / `file_stage.go`) into an isolated `os.Root` `partial-*` directory.
   - `file_end` (`TransferID`) → receiver verifies every SHA-256 digest and manifest size, atomically promotes `partial-*` to `ready-*/files`, updates `latest` Lamport version, replies `file_result` (`Approved: true`), and emits top-level local paths to the frontend.
   - `file_cancel` (`TransferID`) → either side aborts immediately; receiver closes the staging stream and removes `partial-*` while keeping the TLS session alive.
3. **mDNS refresh**: Discovery refreshes browse queries every 20 seconds (within the 30-second mDNS TTL) and triggers an immediate browse when a paused device is resumed.
