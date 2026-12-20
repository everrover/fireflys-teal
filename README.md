# <img src="fileer-icon-bw.svg" width="32" alt=""> fileER

File sharing over a local network or hotspot, for files of many GB. No internet, cloud or account.

**Status:** working desktop host (Next.js + React on Node.js), packaged as a Windows app with Electron, and the iOS app. Android app (Kotlin) builds and sends both ways with the desktop on the emulator; not yet tested on a real phone. Browser guests are not built yet.

Using it: [USER_GUIDE.md](USER_GUIDE.md). Something broken: [TROUBLESHOOTING.md](TROUBLESHOOTING.md). Picking this up on another machine, or for Windows and Android? Start with [HANDOFF.md](HANDOFF.md).

## Running

Needs Node.js 24 (`.nvmrc`). The desktop app is a local web UI at http://localhost:3003; the peer server listens on port 53317 for other devices.

```bash
npm install
npm run dev
```

A second desktop instance on the same machine, for testing (UI on 3004, peer port 53318, own data in `data-b/`; works in PowerShell, cmd and bash):

```bash
npm run dev:b
```

### Windows app

The same React UI and Node engine in an Electron window (`desktop/`): the Next.js standalone server runs in an Electron utility process on 127.0.0.1, the window shows it, closing the window keeps fileER receiving from the tray, and incoming shares raise a Windows notification. The send dialog adds the system file and folder pickers and lists drives.

```bash
npm run desktop        # run from source (next dev inside Electron)
npm run desktop:dir    # build release/win-unpacked/fileER.exe
npm run desktop:build  # build the installers: release/fileER-Setup-<version>-x64.exe, -arm64.exe and a combined one
```

The installer is per-machine (asks for admin) so it can add a Windows Defender Firewall rule for fileER.exe on private and domain networks (peer port and mDNS); the uninstaller removes it. On a network Windows marks as Public, allow fileER when Windows asks, or switch the network to Private. Data lives in `%APPDATA%\fileER\data`, received files in `Downloads\fileER`. The installer is unsigned, so SmartScreen warns until it is code-signed; signing and the release checklist are in [RELEASING.md](RELEASING.md). The same commands build a dmg on macOS and an AppImage on Linux (untested).

### Android

Kotlin + Jetpack Compose in `android/` (min Android 10, target 16). Needs JDK 17+ and the Android SDK (Android Studio is simplest: open the `android/` folder). Without Android Studio, create `android/local.properties` with `sdk.dir=C:/path/to/Android/Sdk` (forward slashes).

```bash
cd android
./gradlew test          # protocol vectors, the same file the Node and Swift tests use
./gradlew installDebug  # build and install on a connected phone
```

Received files go to Downloads › fileER. Send from the Devices screen (files or a whole folder), or share files to fileER from any app.

Release builds (signed APK and the Play Store bundle) are in [RELEASING.md](RELEASING.md).

#### Testing on your own phone

There is no Play Store build yet; a test build is an APK signed with this PC's Android debug key. Build it (Windows PowerShell, from the repo root; on macOS/Linux use `./gradlew` and your own `JAVA_HOME`):

```powershell
$env:JAVA_HOME = "$env:USERPROFILE\.jdks\jdk-17.0.21.1+2"   # any JDK 17+
cd android; .\gradlew.bat assembleDebug; cd ..
Copy-Item android\app\build\outputs\apk\debug\app-debug.apk release\fileER-android-debug.apk
```

The APK is `release/fileER-android-debug.apk` (about 30 MB; `release/` and `*.apk` are git-ignored). Then install it in one of two ways:

**A. Over USB (adb)** — quickest for repeated builds.
1. On the phone: Settings › About phone › tap **Build number** 7 times to turn on Developer options. Then Settings › System › Developer options › turn on **USB debugging**.
2. Connect the phone with a USB cable and tap **Allow** on the "Allow USB debugging?" prompt on the phone.
3. On the PC: `adb devices` should list the phone as `device` (adb is in `%LOCALAPPDATA%\Android\Sdk\platform-tools`). Install with `adb install -r release\fileER-android-debug.apk`, or build and install in one step with `.\gradlew.bat installDebug` in `android/`.

**B. Copy the file** — no developer options needed.
1. Put `fileER-android-debug.apk` on the phone: USB file transfer into Download, Google Drive, or send it to yourself.
2. On the phone, open it from Files › Downloads. Android asks to allow installing from that app (Files, Drive, Chrome…): turn on **Allow from this source**, go back, tap **Install**.
3. Play Protect may warn that the app is unknown; choose **Install anyway** (it is your own build). Some phones ask to scan it first; either answer is fine.

After installing:
- Open fileER, allow notifications, and keep the phone on the same Wi-Fi as the other device. The desktop should appear under Devices within a few seconds; if the network blocks discovery, add it by the address shown in its top bar.
- The camera permission is asked only when you tap **Scan QR code instead**.
- Updating: install a newer APK over the old one (same PC = same debug key); the device key, paired devices and history are kept.
- An APK built on another PC has a different debug key, so Android refuses to update ("App not installed" / "package conflicts"). Uninstall first. That deletes fileER's data, including its device key, so other devices see a new key: forget the phone in their Settings › Paired devices before sharing again.

Tests: `npm test` (protocol vectors and end-to-end transfers between two in-process engines: folder, no overwrite, wrong code, drop and resume, changed key).

### iOS and iPadOS

Needs Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```bash
cd ios && xcodegen && open Deyli.xcodeproj
```

Received files go to Files › On My iPhone › fileER › Received.

Release build for iPhone and iPad (archive + signed `.ipa` in `ios/build/release/export/`; `INSTALL=1` also installs it on the connected device):

```bash
DEVELOPMENT_TEAM=<team id> ios/scripts/build-release.sh
```

`METHOD` picks the export: `debugging` (default; the only one a free Personal Team can use, profiles expire after 7 days and run only on registered devices), `release-testing` (Ad Hoc) or `app-store-connect` (TestFlight / App Store), both need a paid Apple Developer account.

#### Testing on your own iPhone, from the command line

No Xcode window needed. The signing team is already saved in `Deyli.xcodeproj`, so `DEVELOPMENT_TEAM` can be left out; set it only to sign with a different team.

1. Plug the iPhone in with a USB cable, unlock it, and tap **Trust** on the "Trust This Computer?" prompt.
2. Check the Mac sees it (it should be listed as connected):

```bash
xcrun devicectl list devices
```

3. Build, sign and install in one step. For everyday work use the debug script, which builds, installs and launches:

```bash
ios/scripts/build-device.sh
```

   For a signed `.ipa` to keep or pass on, archive and export instead (slower):

```bash
INSTALL=1 ios/scripts/build-release.sh
```

4. On the phone, the first launch of a development build needs the certificate trusted: Settings › General › **VPN & Device Management** › your developer account › **Trust**. Then open fileER, allow **Local Network** and notifications, and keep the phone on the same Wi-Fi as the other device.

Simulator: no signing and no device needed, so this is the quickest way to try a change on both idioms:

```bash
ios/scripts/build-sim.sh                                 # the default iPhone simulator
DEVICE='iPad Pro 11-inch (M5)' ios/scripts/build-sim.sh  # an iPad instead
```

`xcrun simctl list devices available` names the simulators. The simulator shares the Mac's network, so pass `PORT=53320` if a desktop instance already has 53317.

Notes:

- `build-device.sh` picks the one connected device; `DEVICE=` takes its name or either id. It refuses a paired-but-disconnected phone instead of letting `xcodebuild` time out.
- Do **not** run `xcodegen` before a release build: it rewrites `Deyli.xcodeproj` and drops the signing team saved in it. `xcodegen` is for the Xcode flow above only.
- Leave `INSTALL` out to only produce `ios/build/release/export/fileER.ipa`.
- If `devicectl` picks the wrong device or finds none, name it: `DEVICE=<udid> INSTALL=1 ios/scripts/build-release.sh` (the udid is the identifier column of `xcrun devicectl list devices`).
- The archive step is quiet by design; it prints only errors, signing warnings and `ARCHIVE SUCCEEDED`. On failure, re-run the `xcodebuild … archive` line from the script without the `grep` to see the full log.
- Updating: install a newer build over the old one; the device key, paired devices and history are kept. A `debugging` export stops launching 7 days after it is signed on a free Personal Team — rebuild to renew it.

MacBook: the same SwiftUI app runs natively on macOS 14+ through Mac Catalyst (sidebar layout, sandboxed, saves to `~/Downloads/fileER`). In Xcode pick the **My Mac (Mac Catalyst)** destination, or:

```bash
ios/scripts/build-mac.sh
```

The script builds, signs with the team saved in the project and opens the app; `OPEN=0` builds only, `DEVELOPMENT_TEAM=ABCDE12345` signs with another team. The Mac build needs a real Apple team, because its device key lives in a keychain that ad-hoc signing cannot use, so the script passes `-allowProvisioningUpdates` to create the Mac Catalyst provisioning profile the first time. Plain `xcodebuild … build` without that flag fails with *No profiles for 'local.deyli.app' were found*. To give it to someone else, archive it with a paid team. On a simulator the app shares the Mac's network, so give it its own port if a desktop instance uses 53317: `xcrun simctl spawn booted defaults write local.deyli.app deyli-port -int 53320`.

### Code map

- `desktop/`: Electron shell for Windows (and macOS/Linux): `main.cjs` (server process, window, tray, notifications, file dialogs), `preload.cjs` (`window.fileer` for the UI), `installer.nsh` (firewall rule); built by `scripts/build-desktop.mjs`
- `android/app/src/main/java/local/deyli/app/`: `Protocol.kt` (vectors-tested), `Identity.kt` (Keystore key), `Tls.kt` and `Network.kt` (mutual TLS 1.3 server and client), `Discovery.kt` (NSD), `Engine.kt` (same state machine), `ui/` (Compose)
- `src/protocol.js`, `ios/Deyli/Protocol.swift`: commitment, comparison code, chunk math; both checked against `protocol/vectors.json`
- `src/engine.js`: desktop engine (peer HTTPS server, mDNS, send and receive, staging, resume, pinning)
- `app/api/[...path]/route.js`: local UI API (localhost only, enforced in `proxy.js`)
- `components/`: web UI
- `ios/Deyli/`: SwiftUI app; `Network.swift` (TLS server and client, Bonjour), `Engine.swift` (same state machine as the desktop)

### Peer protocol v1

HTTPS with mutual TLS 1.3; each device has a self-signed P-256 certificate, identified by the SHA-256 of its DER (the fingerprint). mDNS service `_deyli._tcp`, TXT `v id name emoji fp os` (`os` is the device type, optional).

| Request | Purpose |
| --- | --- |
| `GET /v1/info` | Device name, id, platform (`ios`, `ipados`, `android`, `macos`, `windows`, `linux`), and `features` (`["text","qr"]` on desktop, iOS and Android; a missing list means files only) |
| `POST /v1/offers` | File names and sizes, plus the commitment `SHA256("deyli-commit-v1" ‖ rA)`. A text message is an offer with `kind: "text"`, `text` (up to 65,536 UTF-16 code units) and no files; the receiver shows it only after the check, and the offer goes straight to `completed` on accept |
| `POST /v1/offers/:id/reveal` | Sender reveals rA after getting rB; both show the code. The desktop answers `codeNeeded: false` when the 5-minute window below applies (optional field; other senders may ignore it) |
| `GET /v1/offers/:id` | State; after accept, a bearer token and the chunks already held (resume) |
| `PUT /v1/offers/:id/files/:fid/chunks/:i` | 8 MB chunk, `X-Deyli-Sha256` header |
| `POST …/files/:fid/finish`, `POST /v1/offers/:id/cancel`, `…/abort` | End of file, cancel |

Code: `SHA256("deyli-code-v1" ‖ rA ‖ rB ‖ fpSender ‖ fpReceiver)`, first 4 bytes as a big-endian integer, mod 10000. Resume re-offers the same share id and needs a new code check. After the receiver types a correct code, further shares from the same device id with the same pinned key need only an Accept for 5 minutes (counted from that typed code, kept in memory only; forgetting the device ends it). Desktop receiver only for now. Three wrong codes in 10 minutes pause offers from that device.

QR: instead of typing the code, the receiver can scan the sender's QR code, `fileer-verify:1:<shareId>:<proof>` with proof `SHA256("deyli-qr-v1" ‖ rA ‖ rB ‖ fpSender ‖ fpReceiver)` in hex. The receiver compares it with its own value in constant time. A QR for another share is refused without stopping this one; a QR with the wrong proof fails the share like a wrong code. Test vectors are in `protocol/vectors.json`.

### Known limits

- Push only; no browsing or pulling from the other device
- Source files are not locked; a file changed during sending fails its chunk hash on the receiver
- No bundling of many tiny files; no FAT32 4 GB split
- Browser guests are not built; the Android app has only been tested on the emulator
- Scanning a QR code needs a camera: iPhone/iPad, Android, the Mac app, the Windows app, and the desktop web app in any current browser on `localhost` (BarcodeDetector where the browser has it, otherwise the bundled jsQR decoder)
- iOS stops receiving when the app is in the background
- Tested with two desktop instances and the iOS simulator on one Mac, plus a 20 MB drop-and-resume test; not yet on separate machines or with multi-GB files

## Scope

- Installed apps: Android, iOS/iPadOS, Windows, macOS, Linux
- Browser page for guests, served by an installed app
- Discover devices, send files and folders, accept or reject, resume, verify integrity
- Text messages (links, passwords, notes) with the same code check
- Later: browsing a shared folder
- Out of scope: internet transfer, continuous folder sync

## Architecture

```
App A  <-- mDNS discovery, HTTPS transfer -->  App B
                                                 ^
                                                 | HTTP (QR code or address)
                                               Browser guest
```

Every app is both client and server. Parts: UI, discovery, transfer engine, security, storage adapter per OS.
Two browsers can share only through an app host.

## Platform constraints

| Platform | Constraint | Handling |
| --- | --- | --- |
| Browser | Cannot listen or discover | Connects to an app that serves the page |
| Browser | No secure-context APIs over HTTP | Ordinary downloads, chunked uploads |
| iOS | Raw multicast needs an entitlement | Bonjour/mDNS with declared service type |
| iOS | Background execution can expire | Resumable transfers; keep app open for very large ones |
| iOS, macOS | Local network permission | Explain before the prompt |
| Android | Background limits | Foreground service with notification |
| Windows, Linux | Firewall | Add rule at install or show the port |

## Security

- Each device has its own key and self-signed certificate
- TLS 1.3 between apps, certificates on both sides
- Each device or browser session gets a random two-word name and emoji; installed apps keep theirs
- Names are labels, not identity
- Both users confirm every share, including resumes; no auto-accept
- Paired devices pin fingerprints; a known name with a changed key is blocked
- mDNS data is untrusted
- Strip paths from file names, never overwrite silently, never auto-open
- Files are not encrypted at rest by the app

### Share verification

**Comparison code (default)**

1. Sender sends a hash of a random number.
2. Receiver sends its own random number.
3. Sender reveals its number; receiver checks the hash.
4. Both hash the two numbers and both certificate fingerprints into a 4-digit code.
5. Receiver types the code shown by the sender (not needed for 5 minutes after a correct code from the same device and key).

**QR code (optional)**

- The sender shows a QR code next to the 4-digit code; the receiver scans it with fileER instead of typing
- It carries the share id and a 256-bit proof derived from the same two random numbers and both certificate fingerprints, so it is only valid for this share between these two keys
- The proof is checked on the receiver only and is not sent back over the network
- A wrong proof aborts the share like a wrong code; there is no automatic fallback

A failed check aborts the share, warns both users and rate-limits retries.

**Code timer**

- The code, and the QR code with it, expires 5 minutes after it appears. The receiver can change this in Settings › Verification: no timer, 2, 5 or 15 minutes. No countdown is shown
- The receiver enforces its own setting; an expired share is reported to the sender as failed and does not count as a failed check
- The reveal answer carries `codeTtl` in milliseconds (0 = no timer) so the sender waits as long as the receiver does. Senders without it, and senders talking to an older receiver, stop after 10 minutes

### Browser guests

Off by default. One-time PIN, expiring session, access only to chosen files.
Plain HTTP is readable and alterable by others on the network. Trusted networks only.

## Transfer protocol

1. **Offer:** files, sizes, relative paths
2. **Agree:** verify and confirm on both sides
3. **Accept:** check free space, issue a token for this share only
4. **Status:** which chunks the receiver already has
5. **Send:** missing chunks, hashed, about 8 MB each
6. **Finish:** verify all chunks, move to final name

- Push and pull
- Lock source files against writes where the OS allows it
- If a source changes or is deleted: stop that file, show an error, discard its partial data
- HTTP range requests for browser downloads
- Bundle many tiny files; handle the FAT32 4 GB limit
- Protocol version in discovery and offer

## Staging and memory

| Platform | Staging location |
| --- | --- |
| Windows, macOS, Linux | Hidden folder on the destination drive |
| Android | App-specific storage, or a pending entry at the destination |
| iOS/iPadOS | Non-purgeable app folder, excluded from backup |
| Browser | None; browser handles downloads, uploads read in slices |

- Network → 256 KB–1 MB buffer → disk; hash while streaming
- One partial file per file, with a record of verified chunks
- Backpressure when disk is slower than network
- At most 3 parallel streams to start
- Staging folder is changeable on desktop (Settings › 04, or `DEYLI_STAGING`); partials always go in its `.deyli-staging` subfolder, and a staging folder on another drive means each finished file is copied across
- Delete on cancel; expire abandoned partials after 7 days
- Senders read originals in place

## Stack

| Target | Technology |
| --- | --- |
| Web | Next.js (static export for guest pages served by apps) |
| iPhone, iPad | Swift (SwiftUI) |
| Android | Kotlin |
| Windows, macOS, Linux | Next.js + React on local Node.js, in an Electron window (or the browser at localhost) |

Protocol is a standalone spec with shared test cases. iOS builds need a Mac and Apple developer signing.

## Theme

ERs Book & Quill theme, as is (`harry-potter-minalima` project). Dark default, light mode available.

| Token | Dark | Light |
| --- | --- | --- |
| canvas | #101317 | #f3f3ed |
| paper | #171c22 | #ffffff |
| surface | #1e252d | #eaeae3 |
| input | #12171d | #ffffff |
| ink | #e8edf3 | #111111 |
| muted | #a1adbb | #62675f |
| subtle | #8493a5 | #72786f |
| line | #35404d | #cecec5 |
| emphasis | #ff7a2b | #006b96 |
| emphasis hover | #ff9454 | #005475 |
| primary fill | #ff7a2b | #00b8ff |
| button ink | #101317 | #101317 |
| blue | #00b8ff | #00b8ff |
| highlight / line | #30231b / #885334 | #e7f6ff / #9bd8f1 |
| danger / bg / line | #ffb1a1 / #351e1a / #8c4c40 | #a43108 / #fff0e7 / #e6ae97 |

- Sources: `styles/tokens.css`, `lib/accents.js`, `ios/Deyli/Theme.swift`
- Accents: Auto, Pink, Yellow, Blue, Orange, Green, Gray, White (Settings > Display)
- Fonts: Arial; Consolas (web) / Menlo (iOS) labels; Georgia italic quotes; system fallback where missing
- Radius: 5px buttons and inputs, 7px cards; 1px borders; 44pt minimum button height on iOS
- 3px focus outline, thin scrollbars, reduced motion, phone to desktop layouts

### Accent palette

Fixed set, available in both modes. Light mode uses darker shades for text.

| Accent | Dark | Light fill | Light text |
| --- | --- | --- | --- |
| Auto | #ff7a2b | #00b8ff | #006b96 |
| Pink | #ff5fa8 | #ff6fb0 | #b0246a |
| Yellow | #ffd23f | #ffd23f | #8a6a00 |
| Blue | #4cc3ff (fill #00b8ff) | #00b8ff | #006b96 |
| Orange | #ff7a2b | #ff8a3d | #b4500f |
| Green | #3ddc84 | #3ddc84 | #1a7a43 |
| Gray | #b8c2cf | #c5ccd5 | #4b5563 |
| White | #ffffff (fill #f4f6f8) | #e3e6ea | #1f2328 |

## Layout and settings

- Web: left sidebar 224px (190px <=1150; icons only 74px <=950; 58px <=440), top bar, main content
- iOS: 210pt sidebar at regular width >=700pt, else bottom bar
- Sidebar: primary views, divider, Settings and secondary items
- Settings: numbered accordion, one open at a time; number chip, title, hint, chevron; unsaved input kept
- Display applies immediately; other settings use a sticky Save bar
- 00 Display: Dark/Light switch, accent swatches, per device
- Settings width capped at 1000px (web) / 900pt (iOS); one-column forms when narrow

Proposed for fileER:

- Navigation: Devices, Transfers, History | Settings
- Top bar: device name and emoji
- Settings: 00 Display, 01 Identity, 02 Paired devices, 03 Verification, 04 Receiving and staging, 05 Browser guests, 06 Network

## Roadmap

- [x] Core: two desktops, manual IP, resume (20 GB over a real network drop not yet tested)
- [x] Discovery and security
- [ ] Android (builds; both directions checked on the emulator; real-device and NSD test still open)
- [ ] Browser guest
- [x] iOS
- [x] Windows app and installer (Electron)
- [x] Text messages and QR verification (desktop, web, Windows app, iOS, Mac, Android)
- [ ] Polish: folders, queue, history, signed installers

Early spikes: iOS background limits; TLS library exposes the peer's self-signed certificate on both sides.

## Open questions

- Personal use or public release?
- Must two browsers share with no app running?
- Is plain HTTP acceptable for guests?
