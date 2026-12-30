Prepare NeuSend 0.1.0 for Windows.

- Set the version in app/pubspec.yaml, support/scripts/compile_windows_exe-inno.iss and cli/Cargo.toml (CI checks they match).
- In the .iss file: new AppId GUID (it must differ from LocalSend's), NeuSend names, publisher Neulinc LLC, URL, run value and icons. Remove LocalSend's signing and MSIX steps from this build path.
- Turn off or repoint any update or release workflow in .github/ that targets LocalSend's accounts.
- Build the installer. Include LICENSE and an open-source licenses screen.
- Give me a test checklist: install beside LocalSend, send both ways, uninstall cleanly.

Do not publish anything. Commit.
