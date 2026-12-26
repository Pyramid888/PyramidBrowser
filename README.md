# StrasseBrowser

**StrasseBrowser** is a web browser for Android, iOS, and Windows. It brings tabs, bookmarks, reading tools, and privacy protections together in an interface adapted to both phones and desktop computers.

## Downloads

- [StrasseBrowser releases and downloads](https://github.com/Pyramid888/StrasseBrowser/releases)
- [Latest builds and test artifacts](https://github.com/Pyramid888/StrasseBrowser/actions)

| Device | Package | Installation |
|---|---|---|
| Android | Universal APK | Download the file and open it on your device. Allow installation when Android prompts you. |
| iPhone and iPad | Unsigned IPA | Requires a signing and installation method compatible with iOS. An unsigned IPA cannot be installed directly from the App Store. |
| Windows | EXE installer | Download and run the installer. |
| Windows | ZIP archive | Extract the folder and launch `StrasseBrowser.exe`. |

Package availability depends on the latest published build. GitHub Actions artifacts are intended for testing; stable releases are published under Releases.

## Interface

### Windows

The desktop interface takes inspiration from selected visual ideas in Firefox Nova (Firefox 157), without copying its assets: rounded bubble-style tabs, a subtly raised active tab, a curved address field, circular buttons, discreet purple surfaces, and warm light and dark palettes. The sidebar, vertical tabs, tab groups, split view, and keyboard shortcuts remain available.

**Compact mode** reduces the height of the tabs and toolbar to leave more room for web pages. It can be enabled under Settings > Appearance.

### Android and iOS

The mobile interface prioritizes thumb-friendly controls, taking inspiration from Samsung Internet: a floating bottom navigation bar, quick access to Back, Forward, Home, Bookmarks, Tabs, and the menu, plus a grid-based tools panel. The actions shown in the bar and menu can be customized.

Under Settings > Appearance, the address bar can be kept at the bottom or moved to the top. Swipe horizontally across the bottom bar to switch tabs. The tab manager offers several layouts.

## Browsing features

- Tabs, groups, containers, and session restoration.
- Grid, list, and stack layouts in the mobile tab manager.
- Sidebar, vertical tabs, and split view on Windows.
- History, bookmarks, collections, notes, and downloads.
- Search suggestions, configurable search engines, and quick access.
- Reader Mode, translation, text-to-speech, printing, and PDF export.
- Desktop site mode, find-in-page, and video playback.
- Windows keyboard shortcuts and a customizable mobile toolbar.

## Privacy and security

- Ad and tracker filtering based on installed filter lists.
- HTTPS-only browsing and protections against several forms of fingerprinting.
- Website permissions and cookie management, subject to engine capabilities.
- Separate browsing profiles, containers, and non-persistent private sessions.
- StrasseVault automatically locks after five minutes of inactivity or when the app moves to the background.

### StrasseVault

StrasseBrowser separates standard storage from its private space:

- **Standard Mode**: regular browsing without a passphrase. Data uses a random key protected by the operating system's secure storage and an independent SQLCipher database.
- **StrasseVault**: a separate space for private tabs, passwords, secret bookmarks, and sealed downloads. Its master key is protected by a passphrase-derived key using Argon2id. Biometric or system authentication can also unlock it where the platform supports this.

Key-envelope writes are verified before replacement. StrasseVault temporarily retains the previous envelope to support rollback if a replacement is interrupted, as well as an exact copy of the newly verified document. If the main file is truncated or altered after writing, this copy can restore it without reactivating the previous passphrase. Recovery copies are deleted after a successful authenticated unlock. Locking closes private services, seals the database, and clears key copies retained in the application's memory.

Deleting a file does not guarantee physical erasure of every underlying storage block on an SSD, in backups, or in system snapshots.

### Isolation Mode

The Shield button enables Isolation Mode during standard browsing; StrasseVault enables it automatically. Restrictions depend on the browser engine:

- **Android — GeckoView**: restrictions on JavaScript JIT, WebGL, WebRTC, several sensor interfaces, and permissions granted to pages. The built-in Shield filter remains active in the vault.
- **iOS — WKWebView**: blocks several web interfaces, WebGL/WebRTC, and media access through scripts and WebKit rules. WKWebView does not expose a public command equivalent to disabling its JIT.
- **Windows — WebView2**: separate environments for private tabs, with startup restrictions on JIT, WebGL, remote fonts, and WebRTC UDP traffic. Some engine options can only be applied when an environment is created; page-level protections are applied separately.

The network filter rejects known local hostnames and many non-public IPv4/IPv6 ranges when they appear directly in a URL. For navigations started from the address bar, it also checks the system resolver's responses and blocks a hostname if any returned address is non-public. This is only a pre-check: it cannot pin the resolution subsequently used by WebView, or uniformly control redirects, links opened from a page, and subresources. It is therefore **not complete DNS rebinding protection** and does not replace a system firewall or network proxy that enforces the policy on every request.

## Extensions

Compatibility differs by engine:

| Platform | Supported formats and limitations |
|---|---|
| Android — GeckoView | Firefox WebExtensions and XPI add-ons supported by GeckoView, with permission controls. |
| Windows — WebView2 | Chromium Manifest V3 extensions from an unpacked folder or ZIP archive. CRX and XPI files cannot be imported directly. |
| iOS — WKWebView | User scripts (.js), WebKit rule lists, and a static subset of content scripts converted from ZIP archives. Background services, privileged APIs, pop-ups, and full Firefox/Chromium extensions are not supported. |

Third-party extensions are restricted to the standard space; they are not injected into StrasseVault tabs. The built-in Shield filter remains active in the vault. On Windows, WebView2 does not expose every native browser interface needed by extension buttons and pop-up windows.

## Platform limitations

The engines do not provide identical APIs. Some features are therefore limited or behave differently due to iOS WebKit, Windows WebView2 startup options, and mobile extension APIs. Automated builds validate compilation and software tests, but do not replace manual testing on every device model and operating-system version.

## Help and bug reports

- [Report a bug](https://github.com/Pyramid888/StrasseBrowser/issues/new)
- [View known issues](https://github.com/Pyramid888/StrasseBrowser/issues)
- [Open the repository](https://github.com/Pyramid888/StrasseBrowser)

When reporting an issue, include your device, operating-system version, StrasseBrowser version, and steps to reproduce the problem. Never publish a password, passphrase, token, or private key.

## Third-party software

StrasseBrowser uses Flutter, GeckoView, WebKit, WebView2, and several third-party libraries. Each component remains subject to its own license. Consult the repository files and dependency licenses for the applicable terms.

Copyright (c) Pyramid888.
