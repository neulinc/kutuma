Add installing to the PC Setup review page, following SPEC.md security rules.

- One process per ticked app: `winget install --id <id> --exact --source winget --silent --accept-package-agreements --accept-source-agreements --disable-interactivity`, passed as an argument list.
- Before Install, tell the user this accepts each package's license terms on their behalf, and that Windows may ask for admin permission.
- Run one at a time. Show queued, installing, done, already installed, failed. Allow cancel between apps. Keep a log.
- Handle winget missing or out of date with a clear message.

Put the process runner behind an interface and unit test the exact arguments with a fake. Then give me a manual test checklist for a clean Windows VM. Commit.
