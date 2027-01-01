Kutuma <version> <what is new, in one sentence>. For Windows 11 (64-bit).

Kutuma sends files, folders and text between devices on your local network, without an account or an internet connection. It is built on [LocalSend](https://github.com/localsend/localsend) (Apache-2.0) and can exchange files with it.

## Before you install: this installer is not signed

- **Windows SmartScreen may warn you.** Choose **More info**, then **Run anyway**.
- **Smart App Control may block it.** This Windows 11 feature blocks some unsigned apps and offers no "Run anyway" button. If it is on and blocks Kutuma, this release may not run on that PC.

To check your download, compare its SHA-256 with the one below. In PowerShell:

```powershell
Get-FileHash .\Kutuma-<version>-windows-x86-64-setup.exe -Algorithm SHA256
```

`Kutuma-<version>-windows-x86-64-setup.exe`

```
{sha256}
```

## New: <title>

<What changed, in plain words, and its limits.>

## Updating

In Kutuma, click **Check for updates**. Your settings and paired devices are kept.

More about Kutuma: <https://neulinc.com/kutuma> (privacy: <https://neulinc.com/kutuma/privacy/>)
