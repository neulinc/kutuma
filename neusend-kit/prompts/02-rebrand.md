Rebrand the Windows app to Kutuma, following SPEC.md. First search the repo and show me the list of places to change, then change them.

Cover at least:
- display name and window title, including the strings in app/assets/i18n/*.json (then run `dart run slang`)
- app/windows/runner/Runner.rc and app/windows/CMakeLists.txt (product, company "Neulinc LLC", exe name kutuma)
- data folder path in app/lib/provider/persistence_provider.dart (must not share settings with LocalSend)
- autostart registry value (autostart_helper.dart), context menu name (context_menu_helper.dart), tray (tray_helper.dart)
- any single-instance identifier, so Kutuma and LocalSend do not mistake each other for themselves
- icons: replace app/assets/img/* and app/windows/runner/resources icons using neusend-kit/brand/
- local_send_logo.dart and the title in home_page.dart: use the Kutuma logo, with no color filter tinting it
- About page links to https://neulinc.com/kutuma, plus "Based on LocalSend (Apache-2.0)"
- remove donation and in-app purchase UI (see support/scripts/remove_proprietary_dependencies.sh)
- privacy link in settings_tab.dart: point to https://neulinc.com/kutuma/privacy/
- list any remaining calls to localsend.org servers and tell me what each does

Finish with analyze, tests, a Windows build, and a final search for "LocalSend" in user-visible text. Commit.
