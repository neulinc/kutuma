Build PC Setup export, transfer and review, following the security rules and pack format in SPEC.md. No installing yet.

Plan first and wait for my OK. Then:
- app/lib/neusend/setup/: model, strict parser, exporter.
- Export: use `winget export` with a temp file for installed apps in the winget source. Use `winget list` to find installed apps winget cannot supply, and list them under "manual". The user ticks what to include.
- Send: write *.neusetup and send it through the existing send flow, to favorites only.
- Receive: when a completed transfer is a *.neusetup from a favorite fingerprint over HTTPS, offer "Review setup". Otherwise treat it as an ordinary file and never open it.
- Review page: checklist as in design/. Nothing runs.

Write unit tests for the parser and trust check, including: bad IDs, extra "command" fields, oversized file, wrong schema, non-favorite sender, encryption off. Commit.
