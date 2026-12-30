Read neusend-kit/PLAN.md and neusend-kit/docs/neusend/SPEC.md. Add the line `@neusend-kit/docs/neusend/SPEC.md` to CLAUDE.md.

Goal: build the unmodified app on this Windows PC. Check the toolchain against .fvmrc and rust-toolchain.toml, and tell me exactly what is missing before installing anything. Then run pub get, `flutter run -d windows`, `flutter analyze`, `flutter test`, and `cargo test --features full` in packages/core.

Do not change app code. Report failures that exist before our changes, then commit the CLAUDE.md change and the kit.
