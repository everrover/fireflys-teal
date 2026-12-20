# Handoff: continuing fileER on Windows and Android

User-facing docs: [USER_GUIDE.md](USER_GUIDE.md) and [TROUBLESHOOTING.md](TROUBLESHOOTING.md) (add new traps there too).

Notes for picking this project up on another machine (or in a new Claude session). `README.md` covers how to run things and the protocol; this file covers decisions and traps that are not obvious from the code.

## Where things stand

- **Desktop host** (Next.js 16 + Node 24, `src/`, `app/`, `components/`): working on macOS and Windows. Local web UI on `localhost:3003`, peer server on `53317`. 13 Node tests pass on Windows (`npm test`).
- **Windows app** (`desktop/`, Electron 45 = Node 24.23): working. `npm run desktop:dir` builds `release/win-unpacked/fileER.exe`; checked on Windows 11: engine starts, mDNS discovery finds and is found by another instance (TXT `os=windows`), a 19 MB folder arrived byte-identical. The NSIS installer (`npm run desktop:build`, firewall rule) has not been run yet.
- **Android** (`android/`, Kotlin + Compose): builds, 7 protocol tests pass (`./gradlew test`). Checked on an Android 16 emulator against the Windows desktop: mutual TLS with the Keystore key works in both roles, a folder desktop→phone and a 9 MB file phone→desktop arrived byte-identical, both with the code check. Not yet checked: NSD discovery on a real Wi-Fi network (the emulator sits behind NAT, so devices were added by address), iOS↔Android, resume, the share sheet from another app.
- **iOS / iPadOS** (`ios/`, SwiftUI, XcodeGen): working. Sent and received with the desktop in both directions, hashes matched. 5 XCTest protocol tests.
- **Mac** (same SwiftUI app via Mac Catalyst): builds and starts. Screens after the first-run intro have not been checked by hand.
- **Text messages and QR verification** (desktop/web, Windows app, iOS, iPad, Mac, Android): built. `/v1/info` lists `features: ["text","qr"]`; senders refuse to send text to a peer without `text`. Checked web↔iPad simulator both ways (typed code one way, QR decoded from a screenshot the other). Not checked: a real camera scan (the simulator has none) and BarcodeDetector in the browser. Android↔desktop checked on the emulator: text both ways (typed code; and the phone's QR decoded with jsQR from a screenshot and accepted on the desktop), history, the camera-refused path. Not checked: a real camera scan on Android or in the Windows app.
- **QR scanning on Windows:** Chromium on Windows has no `BarcodeDetector`, so the web UI (and the Electron app) falls back to `jsqr` on video frames; `desktop/main.cjs` grants the local page camera-only `media` and clipboard-write permissions and refuses everything else. Android scans with `zxing-android-embedded` (ZXing's camera screen, no Play services) after fileER asks for the camera itself, and draws the QR with ZXing core.
- **Recovery on Android:** a receiving port that cannot be opened is retried after 2, 4 … 30 s, with a Retry button; discovery restarts when the Wi-Fi addresses change; **Re-scan** restarts discovery and re-checks devices added by address.
- **Not built:** browser guests.

## Decisions to keep

- **The product is called fileER, but wire names stay "Deyli".** `_deyli._tcp`, `X-Deyli-Sha256`, the `deyli-commit-v1` / `deyli-code-v1` hash labels, `DEYLI_*` env vars, the `.deyli-staging` folder, the iOS bundle id `local.deyli.app` and the keychain label. Changing any of them breaks compatibility with existing installs, the shared test vectors, or each device's saved key (a new key looks like an impostor to paired devices). Rename them only as one deliberate protocol version bump.
- **Device type** is the optional TXT key `os` and `platform` in `GET /v1/info`, one of `ios`, `ipados`, `android`, `macos`, `windows`, `linux`. The desktop now sends `windows`/`macos`/`linux` (it used to send Node's raw `win32`/`darwin`, which the iOS app still accepts) and publishes `os` in its TXT record. Android sends `android`; iOS (`DeviceKind`) and the web device cards show it.
- **Code timer** (all apps): `codeTimeout` minutes, one of 0 (none), 2, 5 (default), 15; chosen by the receiver and enforced there, with no countdown in the UI. The clock starts at the reveal step and the setting is read then, so changing it does not affect a share already waiting. The expired state goes on the wire as `failed` so older senders stop too. The reveal answer adds `codeTtl` (ms) for the sender's own give-up time. Before the reveal, offers still expire after 10 minutes. Android's part was written without an Android SDK on hand: build it and run `./gradlew test` before relying on it.
- **Every share needs the receiver's OK, resumes included.** No auto-accept, even for paired devices. The 4-digit code is asked every time except for 5 minutes after a correctly typed code from the same device id and pinned key (`CODE_WINDOW` in `src/engine.js`, memory only, not extended by shares accepted without a code). The receiver tells the sender with `codeNeeded: false` in the reveal answer. Only the desktop receiver does this so far; iOS and Android still ask every time and ignore the field as senders.
- **Staging** always lives in a `.deyli-staging` subfolder of the chosen folder, so the 7-day cleanup can never delete user files.

## Traps already hit

- **Node TLS session resumption** returns an empty peer certificate on resumed sessions, which breaks fingerprint pinning. Client agent uses `maxCachedSessions: 0`, server sets `SSL_OP_NO_TICKET`. Keep both.
- **iOS listener** must hold a strong reference to each `PeerConnection`, or connections are dropped silently.
- **Mac Catalyst keychain:** Catalyst always uses the data protection keychain, so the Mac build needs the `keychain-access-groups` entitlement and a real Apple team (a free one counts) with a provisioning profile. Ad-hoc signing fails with -34018.
- **iOS Simulator shares the Mac's network,** so it collides with a desktop on 53317. Give it its own port: `xcrun simctl spawn booted defaults write local.deyli.app deyli-port -int 53320`. Its Bonjour browsing can take ~35 s after a relaunch.
- **App icon PNG** must be opaque and rendered properly; an earlier SVG conversion produced a solid black square.

## Windows: done and still open

Done: `npm run dev:b` is a Node launcher (`scripts/dev-b.mjs`); `~\` expansion; the folder picker hides Windows system folders and lists drives; received names already drop forbidden characters and reserved names (`safeSegments`, covered by the shared vectors); Electron packaging with tray, notifications and native pickers; NSIS installer with a firewall rule.

How the app is put together: `scripts/build-desktop.mjs` runs `next build` with `FILEER_STANDALONE=1` (turns on `output: 'standalone'` in `next.config.mjs`), copies `public/` and `.next/static`, and deletes everything else the tracer copied (it copies the whole repo because `src/store.js` resolves from `process.cwd()`). electron-builder's `extraResources` silently drops `node_modules`, so `desktop/after-pack.cjs` copies the server into `resources/server` instead. `desktop/main.cjs` forks `server.js` with `utilityProcess` (no `ELECTRON_RUN_AS_NODE` fuse needed), picks the first free UI port from 3003, and sets `DEYLI_DATA_DIR` to `%APPDATA%\fileER\data`.

Open:
1. Run the installer once (`npm run desktop:build` builds it; see [RELEASING.md](RELEASING.md)) and confirm the firewall rule appears and another device can connect.
2. Test with an iPhone and a Mac on the same Wi-Fi, not only two instances on one PC.
3. Code-sign the installer (SmartScreen warns on unsigned apps). Needs a certificate; electron-builder picks it up from `CSC_LINK`/`CSC_KEY_PASSWORD` (RELEASING.md).
4. Start at login (optional): `app.setLoginItemSettings` in `desktop/main.cjs`, behind a setting.

## Android: built, checked on the emulator

What is there (`android/app/src/main/java/local/deyli/app/`):
- `Protocol.kt` + `src/test/.../ProtocolTest.kt`: reads `protocol/vectors.json` (`org.json` from Maven in unit tests, since Android's is a stub).
- `Identity.kt`: P-256 key generated in the Android Keystore with a self-signed certificate (`CN=deyli`, 20 years). Id, name and emoji in `files/identity.json`; if either the key or that file is missing both are recreated, so a key never pairs with an old id.
- `Tls.kt`: one `SSLContext` with a custom key manager (Keystore key) and an accept-any trust manager; the fingerprint is checked by the callers. The client factory forces TLS 1.3 and invalidates cached sessions before each connection (the resumption trap from the Node side).
- `Network.kt`: hand-written HTTP/1.1 server over `SSLServerSocket` (keep-alive, Content-Length bodies streamed, `wantClientAuth`, 401 without a client certificate) and an `HttpsURLConnection` client.
- `Discovery.kt`: NsdManager announce + browse, TXT `v id name emoji fp os=android`, resolves one at a time (`registerServiceInfoCallback` on Android 14+).
- `Engine.kt`: port of `src/engine.js`. Receiving writes chunks straight into **pending MediaStore Downloads entries** (`Download/fileER/<folders>`, `IS_PENDING=1`), so there is no second copy and other apps cannot see partial files; finishing clears `IS_PENDING` and MediaStore renames on a clash. The resume manifest (chunks + entry URI) is in `files/.deyli-staging/<shareId>/`; Android itself deletes pending entries after 7 days, which matches the partial expiry. Sending reads Storage Access Framework URIs (files or a folder tree) and re-checks size and modified time before each chunk.
- `TransferService.kt`: `dataSync` foreground service with Wi-Fi and wake locks while anything is moving; notification for incoming shares when the app is in the background.
- `ui/`: Compose screens matching the web/iOS layout (bottom bar on phones, 210dp sidebar from 700dp, numbered settings accordion, same palette and accents).

Toolchain on this Windows machine (no admin, all per-user): JDK 17 in `%USERPROFILE%\.jdks\jdk-17.0.21.1+2`, Android SDK in `%LOCALAPPDATA%\Android\Sdk` (platform 36, build-tools 36, emulator, `google_apis` x86_64 image), Gradle 8.14.3 in `%LOCALAPPDATA%\Programs`. AVD `fileer_test` (Pixel 7). `android/local.properties` points at the SDK and is git-ignored. Build with `JAVA_HOME` set to that JDK: `./gradlew.bat installDebug test`.

Emulator test recipe: the emulator reaches the PC at `10.0.2.2`, so add the desktop by address there (`10.0.2.2:53318` for `npm run dev:b`). For the other direction run `adb forward tcp:53340 tcp:53317` and add `127.0.0.1:53340` on the desktop.

Traps hit:
- `adb shell am start` with a MediaStore URI cannot grant read access (shell does not own it), so a share-intent test from adb fails with SecurityException. Use the system picker or share from a real app.
- `local.properties` needs forward slashes (or escaped backslashes) on Windows.

Next steps:
1. Two real devices on one Wi-Fi: NSD discovery both ways with the desktop and an iPhone.
2. Resume after turning Wi-Fi off, a multi-GB file, the share sheet from Photos/Files.
3. Android 15 caps `dataSync` foreground services at 6 hours a day; very long transfers may need another service type.
4. Not handled yet: receiving while the app process is not running (no persistent listener), choosing another destination than Downloads. Release signing is wired up (`android/keystore.properties` or `FILEER_*` variables, RELEASING.md), but the release key itself has not been created.
5. Android: the 5-minute code window (desktop-only so far) is not ported; Android asks for the code (or a QR scan) every time, like iOS.
