# Paired-device IPC (v2 development)

Launch the same helper with `--service PRIVATE_STATE_DIRECTORY`. This selects a
separate protocol from legacy stdin invitations. One running service owns the
state directory via an OS file lock. Do not copy identity/trust/clock files into
builds, logs or clipboard history. Close stdin or terminate the helper on app exit.

JSON lines retain capitalized field names. `Data` is base64 bytes. All commands:

| Type | Fields | Meaning |
| --- | --- | --- |
| mode | Mode: offline/manual/online | Offline closes networking, retains trust. Manual connects but requires destination for send. Online allows automatic broadcast. |
| pairing_window | Approved: bool | Enable unknown-device pairing only while device chooser is visible; closing rejects pending requests. |
| pair | ID | Request a discovered device; never pair by name/IP alone. |
| confirm | ID, Approved: bool | Answer the currently displayed matching-code prompt. Both sides must approve. |
| forget | ID | Revoke saved key and close its connection. |
| send | ID (optional), Kind: text/png, Data | Send a specific item with ID; no ID broadcasts only in online mode. Never send invitations, password-manager items, files or folders. |

Events:

| Type | Fields | Frontend behavior |
| --- | --- | --- |
| identity | ID, Name, Mode | Local identity, initial mode offline. |
| mode | Mode | Current mode. |
| device | ID, Name, Trusted, Connected | Nearby candidate or initially loaded paired device. Discovery is not authentication. |
| device_gone | ID, Name, Trusted, Connected | Remove expired unknown candidates; retain saved peers and active connections. |
| pairing | ID, Name, Code | Show matching-code confirmation, never log/copy Code. Deny when chooser is closed. |
| connected/disconnected | ID, Name, Trusted, Connected | Update destinations by ID. |
| received | ID, Name, Kind, Data, Apply | Always validate and store in normal history with source metadata. Apply to system clipboard ONLY when Apply=true AND frontend mode is online. Mark own change to prevent echo; never synthesize keyboard paste. |
| error | Text | Show a connection/transfer error. |

All peers use mutual TLS 1.3. First pairing confirms a TLS-exporter-derived code;
known reconnect checks saved SPKI. Approval expires, established trust does not.
A mismatch in remembered pairing requires explicitly forgetting/re-pairing.

The helper adds a persisted Lamport counter and authenticated-origin tie-break to
items. Older simultaneous arrivals remain history entries but have Apply=false.
Names, wall-clock time and dynamic IP addresses do not resolve conflicts. The
frontend must not override this flag. Do not relay received items as local copies;
use own-write sequence tracking and duplicate suppression.

mDNS `_betterclipboard._tcp.local` supplies bounded private-IPv4 candidates only.
The helper refreshes registrations when interfaces/DHCP addresses change. This
requires multicast reachability; routed home VPNs may need the retained advanced
invitation workflow. Do not change VPN/router settings or silently broaden firewall
access. Windows test rules remain temporary, exact-executable and Private scoped.

Status: native Mac A/B apps discovered each other, confirmed matching codes,
transferred selected Russian history text without replacing the current clipboard,
automatically delivered an Online update and resumed saved trust after restart.
Source filter and Offline/Manual reconnect were checked. Same-host instances share
one OS pasteboard; these checks do not replace independent Mac/Windows acceptance.
Repeated PNG storage was fixed and re-tested: files/hash persist both ways, and
actual history selection replaced a control text clipboard before GUI image paste.
Windows frontend and isolated tests are integrated; live independent Mac/Windows
acceptance remains pending.

Candidates retain up to eight private IPv4 addresses. A refused/unreachable VPN
address falls back to another private address, without changing VPN settings or
relaxing TLS identity verification. Transfer queues are bounded; overload reports
an explicit busy error. Control commands remain readable during blocked sends so
Offline can close a stalled connection immediately.
