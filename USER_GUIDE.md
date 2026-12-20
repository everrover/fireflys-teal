# fileER user guide

fileER sends files, folders and short messages directly between your own devices on the same Wi-Fi or hotspot. Nothing goes through the internet or a cloud service, and every share is checked with a short code so you know you are talking to the right device.

It runs on iPhone, iPad, Mac, Windows, Linux and Android.

Android test builds are not in the Play Store yet: see README › Android › [Testing on your own phone](README.md#testing-on-your-own-phone) to install the APK.

## 1. First start

1. Open fileER. It gives the device a random name and emoji, for example 🐙 Quick Octopus. You can change them in **Settings › Identity**.
2. **iPhone / iPad:** when iOS asks to find devices on your local network, tap **Allow**. Without it, other devices cannot see or send to this one.
3. **Windows / Mac:** if the system asks to allow incoming network connections, allow them on private networks.

The sidebar (or the top of the screen on phones) shows **this device**: its type, name and address, for example `192.168.0.60:53317`.

## 2. Find the other device

Open fileER on both devices, on the same network. Within a few seconds each shows up under **Devices**, with an icon for its type (iPhone, iPad, Mac, Windows PC, Android…) and an **Online** tag.

If a device does not appear, type its address under **Add by address** and tap **Add**. The address is shown on the other device in its sidebar or top bar.

## 3. Send files

1. On **Devices**, tap **Send files ↗** on the device you want to send to.
2. Choose files, a folder, or (on iPhone/iPad) photos and videos. Folders keep their structure.
3. Your screen now shows a **4-digit code**. Tell it to the other person.

Do not change files while they are being sent; fileER checks them before every chunk.

## 4. Receive files

1. An **Incoming share** window shows who is sending, the files and the total size.
2. Type the 4-digit code shown on the sender's screen and tap **Accept ↓**. Or tap **Decline**.
3. Follow progress under **Transfers**. Finished files are saved here:

| Device | Received files |
|---|---|
| Desktop (web app, Windows, Linux) | `Downloads/fileER` |
| Mac app | Downloads › fileER |
| iPhone | Files › On My iPhone › fileER › Received |
| iPad | Files › On My iPad › fileER › Received |
| Android | Download › fileER |

Existing files are never overwritten: a second `photo.jpg` is saved as `photo (1).jpg`. Files are not opened automatically.

**Why the code?** It proves both screens are connected to each other and nobody is in between. If the number on your screen and the sender's screen ever differ, decline the share. A wrong code stops the share on both devices.

**Code timer:** the code has to be entered within 5 minutes, otherwise the share stops and the sender sends again to get a new code. The receiver can change this under **Settings › Verification**: no timer, 2, 5 or 15 minutes. No countdown is shown.

**Sending several times in a row:** after you type a correct code on the desktop app, more shares from the same device need only **Accept** for the next 5 minutes. After that the code is asked again.

## 5. Send a message

To send a link, a password or a short note without making a file:

1. On **Devices**, tap **Send text ✎** (on iPhone/iPad: **Text ✎**) on the other device.
2. Type or paste the text (up to 65,536 characters) and tap **Send ↗**.
3. Read the 4-digit code to the other person, or let them scan the QR code.

The receiver sees only who is sending and how long the message is. The text appears after they confirm the code, with a **Copy** button. Messages are kept in **History** on both devices; nothing is saved as a file.

## 6. Scan the QR code instead of typing

The sender's screen shows a QR code next to the 4-digit code. On the receiving device, tap **Scan QR code instead ⌗** in the incoming window and point the camera at the sender's screen. A match accepts the share at once.

- Works on iPhone, iPad, Android, the Mac app and the Windows app, and the desktop web app in a browser, as long as the device has a camera. Without one, type the code.
- The first time, allow camera access when asked.
- A QR code from a different share is refused and you can try again. A QR code that does not match this share stops it, like a wrong code.

## 7. Transfers and history

- **Transfers** shows shares in progress: speed, progress per file, and **Cancel**.
- If the connection drops, the share shows as **Interrupted**. The sender taps **Resume**: only the missing parts are sent again, after a new confirmation.
- **History** lists finished, declined and failed shares.

## 8. Settings

| Section | What you can change |
|---|---|
| Display | Light or dark mode and the accent colour |
| Identity | Device name and emoji; shows this device's key fingerprint |
| Paired devices | Devices you have shared with. **Forget** one if it was reinstalled and now has a new key |
| Verification | How shares are confirmed: the 4-digit code, or scanning the QR code |
| Receiving and staging | Where received files are saved, and an optional separate folder for files still arriving |
| Network | The receiving port (default 53317) and whether to announce and discover devices automatically |

## 9. Privacy and safety

- Files go directly from one device to the other, encrypted with TLS. They are not uploaded anywhere.
- Each device has its own key that never leaves it. After the first successful share, the two devices remember each other's key. If a known device comes back with a different key, fileER blocks it until you choose **Forget** on purpose.
- Nothing is saved until you accept, and there is no auto-accept.
- Received files are not encrypted on disk, like any other download.

## 10. Something not working?

See [TROUBLESHOOTING.md](TROUBLESHOOTING.md) for devices that do not appear, code errors, firewall and permission issues, and where files went.
