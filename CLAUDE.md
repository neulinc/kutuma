# CLAUDE.md

Always use **`fvm flutter`** / **`fvm dart`**, never the bare `flutter` / `dart` binaries — this repo pins its
Flutter version in `.fvmrc` and the system-wide toolchain will not match it.

Build the Windows app with the script, not with `fvm flutter build windows`:

```
powershell -ExecutionPolicy Bypass -File support/scripts/neusend_build_windows.ps1            # debug
powershell -ExecutionPolicy Bypass -File support/scripts/neusend_build_windows.ps1 -Release
```

Flutter compares recorded build paths case-sensitively, so mixing `c:\` and `C:\` builds makes it delete the C++
client wrapper (`error C1083` in `cpp_client_wrapper`). After a build made without the script, delete `app/build`
and `app/.dart_tool/flutter_build` once.

Checks, from `app/`: `fvm dart format --set-exit-if-changed lib test` (150 columns), `fvm flutter analyze`,
`fvm flutter test`. After changing translations run `fvm dart run slang`. In `packages/core`, always build and test
with `--features full`.

@neusend-kit/docs/neusend/SPEC.md
