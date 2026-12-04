# Handoff: continuing fileER on Windows and Android

Notes for picking this project up on another machine (or in a new Claude session). `README.md` covers how to run things and the protocol; this file covers decisions and traps that are not obvious from the code.

## Where things stand

- **Desktop host** (Next.js 16 + Node 24, `src/`, `app/`, `components/`): working. Local web UI on `localhost:3003`, peer server on `53317`. 11 Node tests pass (`npm test`).
- **iOS / iPadOS** (`ios/`, SwiftUI, XcodeGen): working. Sent and received with the desktop in both directions, hashes matched. 5 XCTest protocol tests.
- **Mac** (same SwiftUI app via Mac Catalyst): builds and starts. Screens after the first-run intro have not been checked by hand.
- **Not built:** Android, browser guests, QR verification, Windows installer.

## Decisions to keep

- **The product is called fileER, but wire names stay "Deyli".** `_deyli._tcp`, `X-Deyli-Sha256`, the `deyli-commit-v1` / `deyli-code-v1` hash labels, `DEYLI_*` env vars, the `.deyli-staging` folder, the iOS bundle id `local.deyli.app` and the keychain label. Changing any of them breaks compatibility with existing installs, the shared test vectors, or each device's saved key (a new key looks like an impostor to paired devices). Rename them only as one deliberate protocol version bump.
- **Device type** is the optional TXT key `os` and `platform` in `GET /v1/info`, one of `ios`, `ipados`, `macos`, `windows`, `linux`. Android should send `android` (and the iOS/desktop UIs need an Android icon and label added: `DeviceKind` in `ios/Deyli/Brand.swift`, device cards in `components/devices.js`).
- **Every share needs the 4-digit code check, resumes included.** No auto-accept, even for paired devices. Paired = key pinned, not trusted to skip the code.
- **Staging** always lives in a `.deyli-staging` subfolder of the chosen folder, so the 7-day cleanup can never delete user files.

## Traps already hit

- **Node TLS session resumption** returns an empty peer certificate on resumed sessions, which breaks fingerprint pinning. Client agent uses `maxCachedSessions: 0`, server sets `SSL_OP_NO_TICKET`. Keep both.
- **iOS listener** must hold a strong reference to each `PeerConnection`, or connections are dropped silently.
- **Mac Catalyst keychain:** an ad-hoc signed build has no keychain-access-groups entitlement, so the data protection keychain fails with -34018. On Mac the identity uses the login keychain (`kSecUseDataProtectionKeychain: false`, see `ios/Deyli/Identity.swift`). With a real Apple team this workaround can go.
- **iOS Simulator shares the Mac's network,** so it collides with a desktop on 53317. Give it its own port: `xcrun simctl spawn booted defaults write local.deyli.app deyli-port -int 53320`. Its Bonjour browsing can take ~35 s after a relaunch.
- **App icon PNG** must be opaque and rendered properly; an earlier SVG conversion produced a solid black square.

## Windows next steps

1. Install Git, Node 24 and the Claude desktop app, then `git clone https://github.com/everrover/fireflys-teal.git`, `npm install`, `npm test`, `npm run dev`.
2. `npm run dev:b` uses POSIX `VAR=value` syntax and will not run in PowerShell or cmd. Use `cross-env` or a small Node launcher for the second instance.
3. Check path handling on Windows: `~` expansion and folder browsing in `src/engine.js` assume `/` separators; received file names must also drop characters Windows forbids (`<>:"/\|?*`, trailing dots and spaces, reserved names like `CON`).
4. Allow the peer port through Windows Defender Firewall on private networks, and check mDNS discovery with an iPhone and a Mac on the same Wi-Fi.
5. Package it: choose an installer approach (for example Electron or a Node bundle with a tray icon) that starts the engine and opens the UI.

## Android next steps

1. New Kotlin app (Android Studio works on Mac or Windows), in an `android/` folder; `.gitignore` already covers Android build output.
2. Implement protocol v1 exactly: HTTPS with mutual TLS 1.3, self-signed P-256 certificate, fingerprint = SHA-256 of the DER certificate, commit/reveal code, 8 MB chunks with `X-Deyli-Sha256`, at most 3 parallel streams, resume by re-offering the same share id.
3. Pass the shared vectors in `protocol/vectors.json` first (the same file the Node and Swift tests use).
4. Discovery with NSD (`_deyli._tcp`), TXT keys `v id name emoji fp os`, `os=android`.
5. Store the key in Android Keystore; save received files through MediaStore/Downloads; run long transfers in a foreground service.
6. Match the theme: tokens in `styles/tokens.css` and `lib/accents.js`, bottom bar on phones, sidebar from 700dp.
