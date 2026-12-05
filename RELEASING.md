# Production builds: Windows and Android

How to build the fileER apps you hand to other people. Test builds for your own phone are in README › Android › [Testing on your own phone](README.md#testing-on-your-own-phone).

Everything below runs on Windows in PowerShell from the repo root, with the toolchain from [HANDOFF.md](HANDOFF.md) (Node 24, JDK 17, Android SDK). Outputs land in `release/`, which git ignores.

## Before every release

1. Start from a clean, up-to-date `main`: `git status` shows nothing, `git pull`.
2. Run the tests:
   ```powershell
   npm test
   ```
   ```powershell
   cd android; .\gradlew.bat test; cd ..
   ```
3. Raise the version (users and Android both use it to tell builds apart):
   - Windows: `"version"` in `package.json` (for example `0.1.0` → `0.2.0`). It becomes the installer name and the version in Windows' Apps list.
   - Android: in `android/app/build.gradle.kts`, `versionName` (shown to people, keep it the same as the Windows version) and `versionCode` (a whole number that **must go up by at least 1 every release**; Android and Google Play refuse a build whose `versionCode` is not higher than the installed one).
4. Commit the version change, tag it after the builds work: `git tag v0.2.0`, `git push --tags`.

## Windows app (installer)

```powershell
npm ci
npm run desktop:build
```

This builds the Next.js standalone server, packs it into Electron and makes NSIS installers in `release/`:

| File | For |
| --- | --- |
| `fileER-Setup-<version>-x64.exe` (~120 MB) | Most Windows PCs (Intel/AMD) |
| `fileER-Setup-<version>-arm64.exe` (~115 MB) | Windows on Arm (Snapdragon laptops) |
| `fileER-Setup-<version>.exe` (~235 MB) | Both in one; picks the right one when it runs. Hand this out if you don't want people to choose |

`latest.yml` and the `.blockmap` files are for an auto-updater, which fileER doesn't have yet; you can ignore them. `npm run desktop:dir` builds only the unpacked app in `release/win-unpacked/` for a quick check.

The installer:
- installs for all users (asks for admin) into Program Files, with Start menu and desktop shortcuts;
- adds the Windows Defender Firewall rule `fileER` (inbound, `fileER.exe` only, private and domain networks), and the uninstaller removes it;
- keeps data in `%APPDATA%\fileER\data` (device key, paired devices, history, settings) and saves received files to `Downloads\fileER`. Uninstalling leaves both, so a reinstall keeps the same device key.

### Code signing

Unsigned installers work, but Windows SmartScreen shows "Windows protected your PC" (More info › Run anyway) until the file has a good reputation. To sign, get a code-signing certificate (an OV or EV certificate from a certificate authority, or Azure Trusted Signing) and give electron-builder the certificate through environment variables before building:

```powershell
$env:CSC_LINK = "C:\secure\fileer-codesign.pfx"        # path to the .pfx (never inside the repo)
$env:CSC_KEY_PASSWORD = Read-Host -AsSecureString "Certificate password" | ConvertFrom-SecureString -AsPlainText
npm run desktop:build
```

(On Windows PowerShell 5.1, which has no `-AsPlainText`, type the password into the variable yourself.) Check the result in the installer's Properties › Digital Signatures, or with `Get-AuthenticodeSignature release\fileER-Setup-*.exe`.

### Check before you hand it out

1. Run the installer on a clean Windows PC (or a fresh user account), start fileER from the Start menu.
2. `netsh advfirewall firewall show rule name=fileER` lists the rule.
3. Another device on the same Wi-Fi finds the PC, and a file and a message go both ways.
4. Close the window: fileER stays in the tray and still receives. Quit from the tray menu.
5. Uninstall from Settings › Apps: the firewall rule is gone.

## Android app

### One time: create the release key

Every update of an Android app must be signed with the **same key** as the first release. Lose the key (or its password) and installed copies can never be updated; people would have to uninstall, which also gives fileER a new device key. Create it once, keep it outside the repo, and back it up (password manager plus an offline copy).

```powershell
& "$env:USERPROFILE\.jdks\jdk-17.0.21.1+2\bin\keytool.exe" -genkeypair -v -keystore C:\secure\fileer-release.jks -alias fileer -keyalg RSA -keysize 4096 -validity 10000 -dname "CN=fileER"
```

keytool asks for the password. Then tell Gradle where the key is, in **`android/keystore.properties`** (git-ignored; never commit it):

```properties
storeFile=C:/secure/fileer-release.jks
storePassword=…
keyAlias=fileer
keyPassword=…
```

Use forward slashes in the path. Instead of the file you can set the environment variables `FILEER_KEYSTORE`, `FILEER_KEYSTORE_PASSWORD`, `FILEER_KEY_ALIAS` and `FILEER_KEY_PASSWORD` (handy on a build server). Without either, release builds still compile but come out unsigned (`app-release-unsigned.apk`), which no phone installs.

### Build

```powershell
$env:JAVA_HOME = "$env:USERPROFILE\.jdks\jdk-17.0.21.1+2"
cd android; .\gradlew.bat clean assembleRelease bundleRelease; cd ..
```

Release builds are shrunk with R8 (about 2.5 MB instead of 29 MB for the debug build). Two files come out:

| File | For |
| --- | --- |
| `android/app/build/outputs/apk/release/app-release.apk` | Installing directly: a download link, a USB copy, F-Droid-style hosting |
| `android/app/build/outputs/bundle/release/app-release.aab` | Uploading to Google Play (Play builds the per-phone APKs from it) |

Copy them next to the Windows installer with the version in the name:

```powershell
$v = "0.2.0"
Copy-Item android\app\build\outputs\apk\release\app-release.apk "release\fileER-$v.apk"
Copy-Item android\app\build\outputs\bundle\release\app-release.aab "release\fileER-$v.aab"
```

Check the signature (it must show your release certificate, not "Android Debug"):

```powershell
& "$env:USERPROFILE\.jdks\jdk-17.0.21.1+2\bin\java.exe" -jar "$env:LOCALAPPDATA\Android\Sdk\build-tools\36.0.0\lib\apksigner.jar" verify --print-certs "release\fileER-$v.apk"
```

### Installing the release APK

People install it the same way as a test build (README › [Testing on your own phone](README.md#testing-on-your-own-phone)): open the file, allow installing from that app, Install. A phone that has a **debug/test build** installed must uninstall it first, because the release key differs ("App not installed"); after that, release updates install over each other.

### Google Play

1. Create the app in the Play Console (package `local.deyli.app`; it cannot change later).
2. Turn on Play App Signing and upload `fileER-<version>.aab`. Your key becomes the upload key; Google signs what phones download. If you ever lose the upload key, Google can reset it, which is why Play App Signing is worth turning on.
3. Fill in the declarations Play asks for: the **foreground service** type `dataSync` (sending and receiving files the user started, with a visible notification), the **camera** (only to scan the sender's QR code), notifications, and the data safety form (fileER sends nothing to any server; files and messages go directly between the user's devices on the local network).
4. Start with an internal testing track, install from Play on a real phone, then promote to production.

### Check before you hand it out

1. Install the release APK on a real phone (uninstall any test build first).
2. It finds the desktop on the same Wi-Fi (or add it by address), and a file and a message go both ways, with the typed code and by scanning the QR code.
3. Share a photo to fileER from the Gallery, and receive while the screen is off (the notification stays while it moves).
4. Install the next version's APK over it: paired devices and history are kept.
