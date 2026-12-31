# NeuSend build plan

## Decision: fork, don't rewrite
NeuSend is a fork of LocalSend (Apache-2.0). Discovery, encryption and transfer already work, so the new work is branding, UI and PC Setup.

## What it's written in
| Part | Language |
|---|---|
| App and UI (`app/`) | Dart with Flutter |
| Protocol, HTTPS server and client, crypto, discovery (`packages/core/`) | Rust |
| Bridge between them (`packages/localsend_isolates/`) | flutter_rust_bridge |

Checked against upstream commit `0ec50e5` (Dec 25, 2026), app version 1.19.2.

## Scope of 0.1
0.1.0 is file and text transfer on Windows. PC Setup (phases 4 and 5) moves to 0.2; until then its page is hidden from the navigation and its code stays.

Windows is the first and only v1 release. Android and iOS are planned for later phases, after v1. Phase 2 already gives them the NeuSend name, icons and IDs (`com.neulinc.neusend`), but they are not built or released yet. Other platforms stay in the code, untouched and unreleased.

PC Setup is Windows only. UI and setup work in phases 3 to 5, including 0.2, must not break the Android or iOS builds: put Windows-only code behind a platform check and add no dependency that fails to build on mobile.

## Transfer receipts (0.2)

Signed records of what was sent and received, shown in History with PDF, record-file and CSV export. Design:
`docs/neusend/RECEIPTS.md`. Prompt: `prompts/07-receipts.md` at the repo root. Branch: `phase-7-receipts`.

## Phases
| # | Prompt | Done when |
|---|---|---|
| 1 | `01-baseline.md` | Unmodified app builds, and sends a file to stock LocalSend |
| 2 | `02-rebrand.md` | No LocalSend name or icon in the UI; installs beside LocalSend |
| 3 | `03-ui.md` | Matches `design/` in light and dark |
| 6 | `06-release.md` | Installer built and tested on a clean machine. Done before 4 and 5, releases 0.1.0 |
| 4 (0.2) | `04-setup-pack.md` | Old PC sends a pack; new PC shows the checklist |
| 5 (0.2) | `05-install.md` | Ticked apps install on a clean Windows VM |
| Later | not written yet | Android and iOS build, tested and released |

Later, with the phase 6 release work: add NeuSend to the Windows share window, using our own package identity and code-signing certificate. Phase 2 removed LocalSend's share package from the Windows build.

App settings transfer (wallpaper, VS Code and so on) is v1.1. It needs its own design, because some settings files can point to programs to run.

## Phase 6: going open source
NeuSend will be fully open source under Apache-2.0. The repo stays private until the first release, then goes public. Before that, in this order:

1. Scan the full git history, all branches and tags, for secrets and personal details, including commit authors and messages. Report what is found. Deleting a file does not remove it from history.
2. Review which internal files should be public (`neusend-kit/`, `CLAUDE.md`, `AGENTS.md`, `.github/` and so on).
3. Restore "free, open-source" in the About text in every language. Commit `050a3995` shows the wording it removed; keep that commit's Gujarati name fix.
4. The owner makes the repo public. Claude does not change its visibility.

## You need on the build PC
- Git
- fvm, with Flutter 3.41.9 (pinned in `.fvmrc`)
- rustup, with Rust 1.97.1 (pinned in `rust-toolchain.toml`)
- Visual Studio Build Tools with "Desktop development with C++"
- Windows Developer Mode on (Flutter plugins need symlinks)
- Inno Setup (phase 6)

## Get the code
A GitHub fork of a public repo is public. To start private, create an empty private repo `neulinc/neusend`, then:

    git clone https://github.com/localsend/localsend.git neusend
    cd neusend
    git remote rename origin upstream
    git remote add origin https://github.com/neulinc/neusend.git
    git push -u origin main

Then copy this kit into the repo as `neusend-kit/` and run `claude` from the repo root.

## How to run the prompts
Paste one prompt per session, in order. Test what it reports before moving on.

## Watch for
- Don't send pull requests upstream from this work. LocalSend's AGENTS.md restricts AI-generated contributions.
- NeuSend and LocalSend both use port 53317. Keep it so they can talk, but don't run both on one PC.
- An unsigned installer triggers a Windows SmartScreen warning. Get a code-signing certificate before public release.
- Run the USPTO and store checks on the name before publishing.
