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

## Scope of v1
Windows only. Other platforms stay in the code, untouched and unreleased.

## Phases
| # | Prompt | Done when |
|---|---|---|
| 1 | `01-baseline.md` | Unmodified app builds, and sends a file to stock LocalSend |
| 2 | `02-rebrand.md` | No LocalSend name or icon in the UI; installs beside LocalSend |
| 3 | `03-ui.md` | Matches `design/` in light and dark |
| 4 | `04-setup-pack.md` | Old PC sends a pack; new PC shows the checklist |
| 5 | `05-install.md` | Ticked apps install on a clean Windows VM |
| 6 | `06-release.md` | Installer built and tested on a clean machine |

App settings transfer (wallpaper, VS Code and so on) is v1.1. It needs its own design, because some settings files can point to programs to run.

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
