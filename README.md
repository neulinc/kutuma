# Kutuma

Kutuma is a free, open-source app that sends files and messages between devices on your local network.
It needs no account and no internet connection. It is made by [Neulinc](https://neulinc.com).

Version 0.1.0 is for Windows 10 and 11 (64-bit).

## What it does

- Send files, folders, text and the clipboard to a nearby device.
- Receive with a confirmation, or save automatically from the devices you choose. A PIN can be required.
- Send to devices without the app through a link opened in their browser.
- Keep a history of received files.
- Encrypts transfers with HTTPS by default.
- Updates itself when you ask it to: **Check for updates** contacts GitHub, and nothing is checked before you click it.

Kutuma speaks the LocalSend protocol v2, so it can exchange files with LocalSend. Both use port 53317:
run only one of them at a time on the same PC.

## Install

Download the installer from the releases page of this repository and run it.

- The installer is not code-signed yet, so Windows SmartScreen shows "Windows protected your PC".
  Choose **More info**, then **Run anyway**, if you downloaded it from this repository.
- Smart App Control, a Windows 11 feature, may block the unsigned installer, with no "Run anyway" option.
- On first start, allow Kutuma through the Windows firewall on private networks. Otherwise other devices cannot reach it.

## Build from source

You need Git, [fvm](https://fvm.app) with the Flutter version in `.fvmrc`, rustup with the Rust version in
`rust-toolchain.toml`, Visual Studio Build Tools with "Desktop development with C++", and Windows Developer Mode.
The installer also needs [Inno Setup 6](https://jrsoftware.org/isinfo.php).

```
powershell -ExecutionPolicy Bypass -File support\scripts\kutuma_build_windows.ps1 -Release
powershell -ExecutionPolicy Bypass -File support\scripts\kutuma_installer.ps1
```

A release is made with `support\scripts\kutuma_release.ps1`, which builds, signs and uploads the installer to a
draft release; the script says what it needs.

Use the build script instead of `fvm flutter build windows`; the script explains why.
Tests run with `fvm flutter test` in `app/`.

The Android, iOS, macOS and Linux code from LocalSend is still in the repository. Kutuma does not build,
test or release it yet.

## License and credit

Kutuma is built on [LocalSend](https://github.com/localsend/localsend) by Tien Nam Do and the LocalSend
contributors, redesigned and modified by Neulinc LLC. It is licensed under the [Apache License 2.0](LICENSE).
See [NOTICE](NOTICE) for what was changed.

Kutuma is a separate project. It is not affiliated with or endorsed by LocalSend, so please do not report
Kutuma problems to them.
