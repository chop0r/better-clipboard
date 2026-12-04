# Optional Better Screenshot component

Both installers expose an unchecked Install Better Screenshot option. No editor is
launched and no screen-capture/microphone permission is granted by installation.
Existing editor installations and user data are not removed during Clipboard cleanup.

macOS bundles the official Better Screenshot0.6.1-beta.1 application extracted from its native installer DMG, identifier
com.chopor.snappy, SHA256
c2b5a23f329c0bef41bf1f1f9c97a3b5be9dc1dc39faccfc48753f7a5cf9128d.
The build verifies its digest, bundle identifier, version and signature before
creating an independent optional component package. The app installs into
/Applications; bundle version checking remains enabled and relocation is disabled.
If you already have the editor, leave its checkbox off. The installer does not
remove separately installed editor copies or their data. No install-time network
request is used. The pinned source is
https://github.com/chop0r/better-screenshot/releases/tag/v0.6.1-beta.1.

The upstream MIT notice is included in the DMG; see licenses/BetterScreenshot-MIT.txt.
Windows component packaging and preservation rules are in windows/INSTALLER.md.
