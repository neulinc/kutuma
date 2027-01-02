# CLAUDE.md

Always use **`fvm flutter`** / **`fvm dart`**, never the bare `flutter` / `dart` binaries — this repo pins its
Flutter version in `.fvmrc` and the system-wide toolchain will not match it.

Build the Windows app with the script, not with `fvm flutter build windows`:

```
powershell -ExecutionPolicy Bypass -File support/scripts/kutuma_build_windows.ps1            # debug
powershell -ExecutionPolicy Bypass -File support/scripts/kutuma_build_windows.ps1 -Release
```

Flutter compares recorded build paths case-sensitively, so mixing `c:\` and `C:\` builds makes it delete the C++
client wrapper (`error C1083` in `cpp_client_wrapper`). After a build made without the script, delete `app/build`
and `app/.dart_tool/flutter_build` once.

Checks, from `app/`: `fvm dart format --set-exit-if-changed lib test` (150 columns), `fvm flutter analyze`,
`fvm flutter test`. After changing translations run `fvm dart run slang`. In `packages/core`, always build and test
with `--features full`.

## Platforms

Linux is planned for 0.5.0, shipping as both a `.deb` (Ubuntu-based distros) and an AppImage, each with signed updates.

Keep new features platform-neutral. If something has to be Windows-only, guard it with a platform check, add it to the
list below and say so when handing over the work.

Windows-only by nature:
- PC Setup.
- Title bar colors (`app/lib/kutuma/title_bar.dart` and its channel in the Windows runner).
- Reading the Windows "Animation effects" setting (`app/lib/kutuma/flow/reduced_motion.dart`, same channel). Elsewhere
  Flutter's own reduced motion flag is used.
- Reading the Windows proxy setting (`app/lib/kutuma/update/update_proxy.dart`; the proxy environment variables work
  everywhere).
- Letting the running app come to the front when another app opens a file with it (`app/windows/runner/main.cpp`).
- Reading the Windows account name for receipts (`app/lib/kutuma/receipts/windows_account.dart`, same channel). The
  setting is shown only on Windows; names on a receipt are shown everywhere.
- The Inno Setup installer and the `kutuma_*.ps1` build and release scripts.

Windows-only for now, needs a Linux version for 0.5.0:
- In-app updates: the update line is shown only on Windows, and the installer name and the install step are Windows ones.
- The release script builds and signs only the Windows installer.
- `update.log`: its path comes from `%APPDATA%`, so nothing is written on Linux.
- PDF export of receipts: it reads the Segoe UI font from Windows.

@neusend-kit/docs/kutuma/SPEC.md
