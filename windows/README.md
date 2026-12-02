# Better Clipboard for Windows — Alpha

Unpack the complete Windows alpha ZIP into one folder and start BetterClipboard.exe. Start BetterScreenshot.exe from the same folder to enable the capture shortcut. The apps run in the notification area.

- Win+V opens and closes history. Ctrl+Alt+V and the tray menu are fallbacks.
- Choose an entry and press Enter, double-click, or press Win+1–9 while the panel is open. If Windows blocks automatic paste into the target window, press Ctrl+V manually.
- Select Bottom strip from the tray to show horizontal cards. The same search, pin filter and Edit image action apply.
- Ctrl+P pins or unpins, Delete removes the selected item, and Esc closes the panel.
- Edit image opens the selected picture in Better Screenshot. Copy in the editor returns the edited PNG to history.
- The tray menu can pause history and temporarily give Win+V back to Windows. Exiting unhooks the shortcut.

History supports Unicode text, images and file lists. It is local to the Windows profile under %LOCALAPPDATA%\Better Clipboard. The alpha keeps up to 100 entries within a 96 MiB payload limit and honors Windows clipboard opt-out markers. It stores clipboard history unencrypted, so pause capture when handling secrets whose source does not mark them.

The portable build is unsigned. It targets Windows 11 with .NET Framework 4.x. The local self-test covers text and PNG round trips. Global shortcuts and automatic paste may behave differently in elevated apps or RDP.
