# Contributing to NeuSend

NeuSend is Neulinc's fork of [LocalSend](https://github.com/localsend/localsend). Bug reports and small, focused
pull requests are welcome.

## Build and check

The Flutter version is pinned in `.fvmrc`, so use `fvm flutter` and `fvm dart`. See [README.md](README.md) for
building the app and the installer.

```shell
cd app
fvm dart format --set-exit-if-changed lib test
fvm flutter analyze
fvm flutter test
```

For the Rust core, run `cargo test --features full` in `packages/core`.

## Rules

- Stay compatible with LocalSend protocol v2.
- Keep `LICENSE`, `NOTICE` and existing copyright notices.
- Contributions are licensed under Apache-2.0.

## Problems and security

Report bugs in this repository's issues. Please don't post security problems there: contact Neulinc privately at
<https://neulinc.com/contact/>.
