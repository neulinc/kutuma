# Kutuma spec

Kutuma is Neulinc's fork of LocalSend. Windows is the first release; Android and iOS are planned for later phases. Domain: neulinc.com/kutuma. App ID on Android and iOS: `com.neulinc.kutuma`.

## Rules
- Stay wire-compatible with LocalSend protocol v2. Do not change port 53317 or the multicast group.
- Keep LICENSE and existing copyright notices. Mark changed files with a short "Modified by Neulinc" comment where the format allows. Show "Built on LocalSend (Apache-2.0). Redesigned and modified by Neulinc LLC." and the LocalSend copyright line in About.
- Keep upstream merges easy: do not rename Dart packages, Rust crates or internal classes. Put new code in new folders (`app/lib/kutuma/`).
- Keep the `[FOSS_REMOVE]` markers unless the code they wrap is being deleted.
- Use `fvm flutter` and `fvm dart`.
- PC Setup is Windows only. UI and setup code must not break Android or iOS builds: guard Windows-only code with a platform check and add no dependency that fails to build on mobile.

## Design
Reference images: `neusend-kit/design/`. Logo and icons: `neusend-kit/brand/`.

| Token | Light | Dark |
|---|---|---|
| background | #f6f6f5 | #19181b |
| sidebar | #efefee | #1d1c1f |
| card | #ffffff | #232226 |
| border | #e2e2df | #353439 |
| text | #18171a | #f1f0f3 |
| muted text | #5d5c63 | #aaa8b0 |
| selected nav | #e4e3e0 | #2e2d31 |
| primary button | #19181c on #ffffff text | #ececee on #19181c text |
| badge | #ebebe9 | #35343a |

Cards: radius 14, 1px border, no shadow. Buttons: radius 10, height 44. Sidebar: 208 wide. Font: Segoe UI.
Color appears only in the logo and, in the logo's blue (#0066ff), in the transfer animation.

Sidebar: Send, Receive, PC Setup, History, Settings, About. PC Setup is hidden until 0.2.

## PC Setup security rules (never relax these)
1. A setup pack is data only. It never contains commands, scripts, paths to run, installer URLs or arguments.
2. Accept packs only over HTTPS, from a sender whose certificate fingerprint (`senderFingerprint`) is a saved favorite. "Paired" means favorite.
3. Never install or apply anything without the user ticking it and pressing Install, even if quick save is on.
4. Install only from the `winget` source. Validate every package ID against `^[A-Za-z0-9][A-Za-z0-9._+-]{0,127}$`.
5. Start processes with an argument list, never through a shell.
6. Reject unknown schema versions and files over 1 MB. Ignore unknown fields.
7. Show text from a pack as plain text. Take app names from winget on the receiving PC where possible.
8. No passwords, tokens, licenses or browser data in a pack.

## Setup pack format (`*.neusetup`, JSON)
    {
      "schema": 1,
      "createdAt": "ISO-8601",
      "sourceName": "Office PC",
      "apps": [{ "id": "Git.Git", "name": "Git" }],
      "manual": [{ "name": "Company VPN client" }]
    }
