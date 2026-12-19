# Volti for iPad

Read PDF sheet music, mark it up with Apple Pencil, and put scores in performance order with setlists. Volti also includes bookmarks, a metronome, a tuner and editable PDF export.

**[Download Volti.ipa](https://github.com/macaquedev/Volti/releases/download/v1.0.0-beta.2/Volti.ipa)** · [Release notes and checksum](https://github.com/macaquedev/Volti/releases/tag/v1.0.0-beta.2)

This beta requires **iPadOS 17 or later** and a **Mac or Windows PC** for installation. Scores stay on your device. Dropbox sign-in is disabled in this build. Keep a separate copy of your music, especially before trying the beta or reinstalling it.

## Install on iPad

The IPA is the app package. A computer signs it for your iPad using your own Apple Account. Opening the file in Safari alone won’t install it.

1. On your computer, download **[Volti.ipa](https://github.com/macaquedev/Volti/releases/download/v1.0.0-beta.2/Volti.ipa)**. Leave it as an `.ipa` file. GitHub’s “Source code” downloads are for developers.
2. Install **[Sideloadly](https://sideloadly.io/)**, a third-party signing app. On Windows, follow its instructions for the web versions of iTunes and iCloud.
3. Connect the unlocked iPad over USB. Tap **Trust** on the iPad if prompted. Select the iPad in Sideloadly.
4. Drag `Volti.ipa` into Sideloadly. Use your own Apple Account, start the installation and follow the sign-in prompts. You never need to send your password or verification codes to anyone.
5. Open **Volti** on the iPad. If prompted to trust the developer, go to **Settings → General → VPN & Device Management** and select the profile for your own account. If iPadOS requests [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device), enable it under **Settings → Privacy & Security**, restart and confirm.

**Try a score.** In the iPad Files app, select a PDF, tap **Share**, then choose **Volti**. Look under **More** if needed.

### Keeping it installed

With a free Apple Account, [Apple’s signing profiles expire after seven days](https://developer.apple.com/support/compare-memberships/). [Sideloadly’s automatic refresh](https://sideloadly.io/) can renew the app while the computer is running and the iPad is reachable. If Volti stops opening, reconnect the iPad and sign the IPA again using the same account and app identifier. Avoid deleting the app, which can remove your local library.

## Build from source

Volti builds with Swift 6.4.3 and [xtool](https://xtool.sh/) 1.24.0 on Linux with an iPhoneOS SDK. Complete xtool’s SDK setup first. From the repository root, run

```sh
swift package resolve --only-use-versions-from-resolved-file
xtool dev build -c release --ipa
./scripts/stamp-sdk xtool/Volti.ipa
```

The last command records the installed SDK version in the unsigned Linux-built executable. It expects xtool’s default Swift SDK location. To make a smaller package, run `./scripts/package-ipa` with LLVM’s `llvm-otool`, `llvm-install-name-tool` and `llvm-strip` on your PATH. It removes local symbols and host search paths, then writes `Volti.ipa` and its SHA-256 checksum. Both packages need signing before installation. Release builds exclude the local debugging server. To enable Dropbox sign-in, add your own `DropboxAppKey` to `Info.plist`.

## Run the tests

The host checks use Swift 6, Bash, Python 3.10 or newer, PyMuPDF, qpdf and zlib development headers. Run `swift package resolve` first to fetch the pinned GRDB checkout.

```sh
./scripts/check-host --list
./scripts/check-host -j 2
python3 Tests/test_check_host.py
```

The checks exercise score storage, imports, setlists, reader logic, PDF export and other app code with local fixtures. They do not install an app or test iPad gestures and hardware.

## Licence

Volti is copyright © 2026 Alex Pylypenko and licensed under the [GNU General Public License, version 3](LICENSE).

## Third-party notices

Volti uses [GRDB.swift](https://github.com/groue/GRDB.swift) under its [MIT licence](Sources/Volti/Resources/GRDB-LICENSE.txt). The Bravura and Leland fonts are distributed under the [SIL Open Font License](Sources/Volti/Resources/Fonts/OFL.txt).

This independent iPad app is unaffiliated with forScore.
