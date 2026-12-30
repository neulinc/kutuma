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

Full guidance for this repository lives in AGENTS.md:

@AGENTS.md

@neusend-kit/docs/neusend/SPEC.md
