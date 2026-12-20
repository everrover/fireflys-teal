# fileER: common issues and fixes

Problems people have actually hit, what causes them and how to fix them. The first part is for anyone using fileER. The second part is for building and developing it. For how to use the app, see [USER_GUIDE.md](USER_GUIDE.md).

## Using fileER

### A device does not appear in the list
- Both devices must be on the same Wi-Fi or hotspot. Guest networks, many office networks and some mesh routers block devices from seeing each other ("client isolation"). Try a phone hotspot to confirm.
- **iPhone / iPad:** fileER needs the Local Network permission. Check Settings › Privacy & Security › Local Network › fileER.
- **Windows:** allow fileER through Windows Defender Firewall on private networks. The installer adds this rule. If you run fileER without installing it, allow it when Windows asks. If the network is set to *Public*, change it to *Private*.
- **Mac (desktop app or the web version):** if macOS asks to allow incoming connections, choose Allow.
- Discovery can take up to half a minute after an app starts.
- If discovery still fails, use **Add by address**. Every device shows its address (for example `192.168.0.60:53317`) in the sidebar on wide screens, or at the top of the screen on phones. Type that address on the other device.

### "Saved, but … is not answering" / "Connection refused. Is fileER running on that device?"
The address was saved, but nothing answered at it.
- Make sure fileER is open on the other device. iPhone and Android only receive while the app is open.
- Check the port number. The default is `53317`, but it can be changed in Settings › Network. Use exactly what the other device shows.
- A firewall may be blocking the port (see above).
- The other device's address may have changed after it reconnected to Wi-Fi. Remove the old entry and add the new address.

### "NWError error -65569 - DefunctConnection" / "The receiving connection was closed … Reconnecting…" (iPhone, iPad, Mac app)
iOS closed fileER's receiving socket while the app was in the background or the phone was locked. fileER now restarts it by itself: when you come back to the app, and otherwise after 2, 4, 8 … up to 30 seconds. You can also tap **Retry ↻** on the notice. If the notice stays, check the Local Network permission (above) and that no other app uses the port.

### "Port 53317 is in use. Choose another in Settings › Network."
Another program, or another copy of fileER, already uses that port. fileER keeps trying again on its own (the notice shows when), so it starts receiving as soon as the port is free; **Retry ↻** tries at once. To fix it for good, pick a different port (1024–65535) in Settings › Network and save. Other devices then need the new address.

### The code did not match / "Too many failed checks. Try again in a few minutes."
- The receiver must type the 4 digits shown on the **sender's** screen for this share. Each share gets a new code.
- A wrong code stops the share on both devices. This is on purpose: a mismatch can mean someone is in between.
- After 3 wrong codes in 10 minutes, offers from that device are paused for 10 minutes. Wait, then send again.
- If codes keep failing although you type them correctly, stop and check that you are really connected to the device you think you are.

### Didn't need to type a code this time
After you type a correct code, the desktop app trusts that same device (same key) for 5 minutes. During that time its shares only need you to tap **Accept**. After 5 minutes, after restarting the app, or after you forget the device, the code is asked again. The iPhone, iPad and Android apps currently ask for the code every time (scanning the QR code is the quick way there).

### "The QR code did not match" / "That QR code belongs to another share"
- *Belongs to another share:* you scanned an old QR code, or one for a different share. Nothing happened; scan the code that is on the sender's screen now.
- *Did not match:* the code was for this share but the proof was wrong. The share is stopped on both devices, like a wrong 4-digit code. Send again; if it keeps happening, someone may be in between.
- *"That is not a fileER QR code."* The camera read some other QR code.

### "Scan QR code" is missing, or the camera stays black
- Scanning needs a camera. Without one (most desktop PCs), type the 4-digit code.
- The browser or system must allow camera access: in the browser's site settings, on iPhone/iPad in Settings › fileER › Camera, on Android in Settings › Apps › fileER › Permissions, on Mac in System Settings › Privacy & Security › Camera, on Windows in Settings › Privacy & security › Camera (also "Let desktop apps access your camera" for the Windows app).
- The page must be opened as `localhost`; browsers block the camera on plain-HTTP addresses.

### "… has an older fileER that cannot receive messages yet."
The other device does not list `text` in its features (an older build of fileER). Update it, or send the text as a file.

### "This device name is known with a different key. Blocked."
You paired with this device before, and it now has a different key. This usually means the other app was reinstalled or its data was reset. It can also mean a different device is pretending to be it.
- If you know the other device was reinstalled: on the **receiving** device, open Settings › Paired devices and choose **Forget** for that device. Then send again; the code check pairs them again.
- If you do not know why the key changed, do not forget the pairing.

### "The other device speaks a different protocol version. Update both apps."
The two apps are too far apart in version. Update both to the latest build.

### "The code expired before it was entered." / "The receiver did not answer in time."
The receiver has a limited time to enter the code: 5 minutes unless they changed it under **Settings › Verification** (no timer, 2, 5 or 15 minutes). Send again when the other person is ready; you get a new code. An older fileER on either side still gives up after 10 minutes.

### "Not enough free space in the staging folder" / "… in the destination"
fileER checks for free space before it accepts a share. It needs room for the files plus about 64 MB.
- Free up space, or choose another **Save received files in** folder in Settings › Receiving and staging.
- If the staging folder is on a different drive from the destination, both drives need room. While a file is being received it sits in staging; once it is complete, it is copied to the destination.

### "Finish or cancel the files being received before changing the staging folder."
The staging folder cannot change while a share is being received. Wait for it to finish, or cancel it, then save the setting.

### A transfer stopped halfway ("Interrupted")
- Fix the connection, then choose **Resume** on the sender. Chunks that were already checked are kept, so only the missing parts are sent again. A resume asks for the code again, unless the 5-minute window applies on a desktop receiver.
- Partial files left over from abandoned shares are deleted after 7 days.
- On iPhone, keep fileER in the foreground for large transfers. iOS may pause apps that are in the background.

### Where are my received files?
| Device | Location |
|---|---|
| Mac / Windows / Linux desktop | `Downloads/fileER` (change it in Settings › Receiving and staging) |
| Mac app | Downloads › fileER |
| iPhone | Files › On My iPhone › fileER › Received |
| iPad | Files › On My iPad › fileER › Received |
| Android | Download › fileER |

Existing files are never overwritten. A second `note.txt` arrives as `note (1).txt`.

## Installing the iOS build

### "Untrusted Developer" when opening the app on iPhone
The build is signed with a personal developer certificate. On the iPhone, go to Settings › General › VPN & Device Management, tap the developer profile, then tap **Trust**.

### "Developer Mode required" / the app will not open
On iOS 16 and later, turn on Settings › Privacy & Security › Developer Mode, restart the phone, and confirm when it asks.

### The app stops opening after a week
Builds signed with a free Personal Team expire after 7 days. The current one expires on the date in `embedded.mobileprovision`. Rebuild and reinstall it:

```bash
DEVELOPMENT_TEAM=RSKJBC62KP INSTALL=1 ios/scripts/build-release.sh
```

A paid Apple Developer account gives 1-year profiles, and allows Ad Hoc (`METHOD=release-testing`) and TestFlight/App Store (`METHOD=app-store-connect`) exports.

### "Unable to install" / the device is not in the profile
Development and Ad Hoc builds only run on devices registered to the team. Connect the device to the Mac once with Xcode open (Window › Devices and Simulators) so it is registered, then build again. `-allowProvisioningUpdates` in the script refreshes the profile.

### Signing fails with "requires a development team" after running `xcodegen`
XcodeGen rewrites `ios/Deyli.xcodeproj` from `project.yml`, which does not hold a team, so the signing team saved in Xcode is dropped. Run `git checkout -- ios/Deyli.xcodeproj/project.pbxproj` to get it back, or pick the team again in Xcode › Signing & Capabilities. `ios/scripts/build-release.sh` does not run XcodeGen and reads the team from the project.

### The home screen icon is a black square
The app icon PNG must be opaque and rendered properly; converting the SVG with the wrong tool produced a solid black image. Regenerate `ios/Deyli/Assets.xcassets/AppIcon.appiconset/AppIcon.png` (1024×1024, no alpha) and rebuild.

## Developing

### Desktop: engine changes have no effect
The engine is a single object kept on `globalThis` that survives hot reload. Restart `npm run dev` (and `npm run dev:b`) after changing `src/engine.js`.

### Desktop: signature pinning fails on the second connection
Node's TLS session resumption returns an empty peer certificate on resumed sessions. Keep `maxCachedSessions: 0` on the client agent and `SSL_OP_NO_TICKET` on the server.

### Mac app: "fileER could not start: … OSStatus error -34018"
Mac Catalyst always uses the data protection keychain (`kSecUseDataProtectionKeychain: false` is ignored there), so the app needs the `keychain-access-groups` entitlement in `ios/Deyli/Deyli-mac.entitlements`, which only works with a real signing team. Pick your team in Xcode › Signing & Capabilities and run once from Xcode so it creates the Mac provisioning profile. Ad-hoc signing ("Sign to Run Locally") cannot start the app.

### iPhone: "The developer disk image could not be mounted on this device"
The phone is paired but not actually connected, so `xcodebuild` waits for a destination that never appears and eventually reports a timeout. Plug it in (or put it on the same Wi-Fi) and unlock it; `xcrun devicectl list devices` has to show it as connected, not just paired. `ios/scripts/build-device.sh` checks this first and stops straight away.

### iPhone: a device id that xcodebuild does not recognise
A device has two ids and they are not interchangeable: `xcodebuild -destination` wants the hardware udid (`00008150-…`), while `devicectl` wants its own identifier (`4C9A304F-…`). `xcrun devicectl list devices` prints the second; the first is in `--json-output` under `hardwareProperties.udid`. `build-device.sh` resolves both, so `DEVICE=` accepts either one or the device's name.

### Mac app: "No profiles for 'local.deyli.app' were found"
Automatic signing has your certificate but no Mac Catalyst provisioning profile, and `xcodebuild` will not create one unless it is allowed to. Build with `ios/scripts/build-mac.sh`, which passes `-allowProvisioningUpdates`; a bare `xcodebuild … -destination 'platform=macOS,variant=Mac Catalyst' build` fails until the profile exists. If it still fails, check that the team in `ios/project.yml` matches your certificate: `security find-certificate -c "$(security find-identity -v -p codesigning | sed -n 's/.*"\(.*\)".*/\1/p' | head -1)" -p | openssl x509 -noout -subject` prints it as the OU.

### Mac app shows old behaviour after a rebuild
The old process was still running. Quit it (or `pkill -f Deyli.app/Contents/MacOS`) and open the new build from `ios/build/mac/Build/Products/Debug-maccatalyst/`.

### iOS Simulator: no devices, or a port clash with the desktop
The Simulator shares the Mac's network, so it collides with a desktop app on 53317. Give it its own port:

```bash
xcrun simctl spawn booted defaults write local.deyli.app deyli-port -int 53320
```

Bonjour browsing in the Simulator can take about 35 seconds after a relaunch.

### iOS: incoming connections drop silently
The listener must keep a strong reference to each `PeerConnection`, or the connection is released mid-request.

### Android emulator cannot see the desktop
The emulator is behind NAT, so discovery does not reach it. Add the desktop at `10.0.2.2:<port>` (`10.0.2.2:53318` for `npm run dev:b`). In the other direction, run `adb forward tcp:53340 tcp:53317` and add `127.0.0.1:53340` on the desktop.

### Android: SecurityException when testing the share sheet with adb
`adb shell am start` cannot grant access to a MediaStore URI it does not own. Test sharing from the system picker or a real app instead.

### Android: "App not installed" when installing a test APK
The installed fileER was built on another PC (different debug signing key). Uninstall it first, then install the new APK; other devices will then see a new key, so forget the phone in their Settings › Paired devices. If Play Protect blocks it, choose **Install anyway**; if the phone says installing from this source is not allowed, allow it for the app you opened the APK from (Files, Drive, Chrome).

### Android build on Windows: SDK not found
In `android/local.properties`, write the SDK path with forward slashes (or escaped backslashes).

### Windows: SmartScreen warns about the installer
The installer is not code-signed yet. Choose More info › Run anyway, or sign the installer.

### `git push`: "Could not resolve host: github.com"
This is a DNS problem on the machine, not a problem with the repository. Check the connection or DNS settings, then push again.
