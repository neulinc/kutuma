# Kutuma

Kutuma is a free, open-source app that sends files and messages between devices on your local network.
It needs no account and no internet connection. It is made by [Neulinc](https://neulinc.com).

Version 0.3.1 is for Windows 11 (64-bit).

## What it does

- Send files, folders, text and the clipboard to a nearby device.
- Receive with a confirmation, or save automatically from the devices you choose. A PIN can be required.
- Send to devices without the app through a link opened in their browser.
- Keep a history of sent and received files, with a receipt for each transfer (see below).
- Continue an interrupted transfer where it stopped (see "Resuming").
- Show the data moving between the two devices on the transfer screen, with the current speed.
- Encrypts transfers with HTTPS by default.
- Updates itself when you ask it to: **Check for updates** contacts GitHub, and nothing is checked before you click it.

Kutuma speaks the LocalSend protocol v2, so it can exchange files with LocalSend. Both use port 53317:
run only one of them at a time on the same PC.

## Opening Kutuma from another app

Other apps can hand Kutuma a file, and this is a supported way to open it:

```
kutuma.exe "<full path>"
```

The file is selected on the **Send** tab and the window comes to the front. **Nothing is sent** until you choose a
device and click it.

- It works whether Kutuma is closed, open, minimized or hidden in the tray. If it is already running, the running
  window takes the file and the new process exits.
- Give the full path, quoted, as one argument. Spaces and non-English characters work. A folder works too; leave
  out a trailing backslash.
- The file is added to what is already selected. Opening the same file again replaces its entry.
- If a transfer is running or waiting for an answer, its screen stays; the file is on the Send tab behind it.
- To find `kutuma.exe`, read `InstallLocation` under
  `Software\Microsoft\Windows\CurrentVersion\Uninstall\{2F4B9AB7-37F7-4C43-AF6F-A4A0581E6183}_is1`, first in
  `HKEY_CURRENT_USER` (installed for one user), then in `HKEY_LOCAL_MACHINE` (installed for all users).

## Transfer receipts

After a file transfer, Kutuma keeps a receipt: who sent what to whom, when, and a fingerprint (SHA-256) of each file.
When both devices run Kutuma 0.2.0 or later and encryption is on, both sign it.

- **Receipts are stored on each PC**, in `%APPDATA%\Kutuma\receipts` (next to the program in portable mode). They are
  not uploaded anywhere. Deleting a receipt removes this PC's copy only.
- **Check a receipt file** (in History) shows whether a `.kutumareceipt` file was changed after it was signed.
- **PDF exports are not signed.** The `.kutumareceipt` file saved next to the PDF holds the signatures.
- A receipt does not show who was at the keyboard or whether a file was opened. Times come from each PC's own clock.
  The signatures do not prove whose a device is: compare the device ID, which is marked "this PC", "paired" or "unknown".
- With LocalSend on the other side, or with encryption off, only your own device records the transfer.
- Text messages and "receive via link" transfers get no receipt. Turn off **Save to history** to store none.

### Windows account names on receipts

**Include my Windows account name on receipts** (in Settings, off by default) adds your account, as `DOMAIN\user` or
`PC\user`, to the receipts of your transfers. The other device will see it, and so will anyone you give a receipt to.
Receipts label it **Windows account (reported by that device)**.

It is not a verified identity. A name on a receipt shows that the holder of that device's key claimed it for this
transfer, and that the claim was not altered afterwards. It **cannot** show:

- **That the name is true.** A device reports its own name. Anyone can pick one: a PC named `CORP` with a local user
  `jsmith` reports `CORP\jsmith`. A changed build of Kutuma, or anyone who can read its settings file (which holds the
  signing key), can sign any name.
- **Who was at the keyboard.**
- **The other side's account, independently.** What your signature says about the other device is only what that device
  told yours.
- **Anything by being absent.** The names are in a separately signed note that **can be removed** from a receipt file,
  and the receipt still checks out. A missing account proves nothing.

Setting the name needs Windows. Kutuma 0.3.1 and older exchange files and check these receipts as before, but show no
account names.

## Resuming

If a transfer breaks off (network, closed app, sleep, restart), open **History** on the sending PC and click
**Resume**. Finished files are not sent again, and a half-sent file continues where it stopped.

- The receiving PC is not asked again, unless a file changed since it was accepted. Declining leaves that file out
  and deletes its unfinished copy.
- Only the device that started a transfer can resume it.
- Until a file is complete and checked, it is named `.kutumapart`. Existing files are never overwritten.
- Unfinished files are deleted after 7 days; you can discard them sooner in History.

Limits:

- Both devices need Kutuma 0.3.0 or later. With LocalSend or an older Kutuma, transfers work without resume.
- Encryption has to be on.
- Desktop only: not Android or iOS.
- Text messages, "receive via link" transfers and the command-line tool cannot resume.
- Kutuma 0.2.0 cannot check the receipt of a resumed transfer.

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
