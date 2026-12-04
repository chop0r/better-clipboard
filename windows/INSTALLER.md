# Windows beta installer

Build in Windows PowerShell with Inno Setup 6, the .NET Framework compiler, and Go installed.

    .\windows\test-paired.ps1
    .\windows\build-installer.ps1

The installer reads the root VERSION. A development branch without that file can pass -Version explicitly.

The EXE in windows/dist installs for the Windows user. It registers Better Clipboard in Installed Apps and creates a Start menu shortcut with an optional desktop shortcut. It does not start the app, request elevation, or authorize LAN access. Use Permissions inside the app for the Windows network prompt. The installer does not overwrite the user history, settings, or paired-device data. Uninstall removes managed binaries and shortcuts and removes the login entry only if it points to this installation.

To update, quit Better Clipboard and run the next setup. The AppId stays stable and Setup remembers the install location. When moving from a portable build, close that build first. The ordinary Windows application remains unsigned unless signed separately for distribution.
