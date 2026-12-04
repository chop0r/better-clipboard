# Better Clipboard for Windows — 0.4 beta

Run `Better-Clipboard-0.4.0-beta.1-Windows-Setup.exe` from the common [beta release](https://github.com/chop0r/better-clipboard/releases/tag/v0.4.0-beta.1). The per-user installer creates a Start menu entry and an Installed apps entry; it does not launch automatically. History/settings/trust are retained on update and uninstall. See [installer/build instructions](INSTALLER.md).

Open Devices, select a nearby device, compare the code and confirm on both computers. Offline closes networking; Manual sends a selected record via Send to…; Online shares newly copied text/PNG. Source filtering includes This device and sender names. Local file lists do not transfer over the network. The first-launch LAN wizard offers narrowly scoped firewall rules only after explicit consent.

- Win+V opens and closes history. Ctrl+Alt+V and the tray menu are fallbacks.
- Choose an entry and press Enter, double-click, or press Win+1–9 while the panel is open. If Windows blocks automatic paste into the target window, press Ctrl+V manually.
- Select Bottom strip from the tray to show horizontal cards. The same search, pin filter and Edit image action apply.
- Ctrl+P pins or unpins, Delete removes the selected item, and Esc closes the panel.
- Edit image opens the selected picture in Better Screenshot. Copy in the editor returns the edited PNG to history.
- The tray menu can pause history and temporarily give Win+V back to Windows. Exiting unhooks the shortcut.

History supports Unicode text, images and file lists. It is local to the Windows profile under %LOCALAPPDATA%\Better Clipboard. The alpha keeps up to 100 entries within a 96 MiB payload limit and honors Windows clipboard opt-out markers. It stores clipboard history unencrypted, so pause capture when handling secrets whose source does not mark them.

The beta installer is unsigned. It targets Windows 11 with .NET Framework 4.x. The local self-test covers text and PNG round trips. Global shortcuts and automatic paste may behave differently in elevated apps or RDP.
