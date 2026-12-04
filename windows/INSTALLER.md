# Windows beta installer

Build in Windows PowerShell with Inno Setup 6, the .NET Framework compiler, and Go installed.

    .\windows\test-paired.ps1
    .\windows\build-installer.ps1

The installer reads the root VERSION. A development branch without that file can pass -Version explicitly.

The EXE in windows/dist installs for the Windows user. It registers Better Clipboard in Installed Apps and creates a Start menu shortcut with an optional desktop shortcut. The final page offers to launch Better Clipboard. The checkbox starts unchecked, and silent installation skips it. Setup does not request elevation or authorize LAN access. Use Permissions inside the app for the Windows network prompt. The installer does not overwrite the user history, settings, or paired-device data. Uninstall removes managed binaries and shortcuts and removes the login entry only if it points to this installation.

To update, quit Better Clipboard and run the next setup. The AppId stays stable and Setup remembers the install location. When moving from a portable build, close that build first. The ordinary Windows application remains unsigned unless signed separately for distribution.

The optional **Install Better Screenshot** checkbox starts unchecked. Setup bundles the official Windows Better Screenshot alpha 0.1.11 and its MIT notice. The build downloads the pinned release archive and checks the SHA-256 of both the archive and the extracted executable. To build offline, pass the same archive with -ScreenshotArchive.

If selected, Setup places Better Screenshot in the current user's Programs directory and adds a Start menu shortcut. It preserves any executable already at that location. Uninstalling Better Clipboard leaves Better Screenshot, its shortcut, and its MIT notice in place.
