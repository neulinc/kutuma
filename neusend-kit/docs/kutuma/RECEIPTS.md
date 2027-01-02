# Transfer receipts (design)

Status: approved. Sections below include the review changes.

**Wire names.** The product was renamed from NeuSend to Kutuma before receipts were released. The names that devices exchange
or sign keep the earlier name: the path `/api/neusend/v1/receipt`, the info field `neusendReceipt`, the format value
`neusend-receipt` and the signing prefix `neusend-receipt-v1`. Changing them would change the protocol.

## Scope

- A receipt covers one file transfer between two devices.
- No receipt for text messages (nothing is written to disk), "receive via link" (the other side is a browser) or the command-line tool.
- A declined, busy or wrong-PIN request gets no signed receipt. A declined one gets a History line ("Not sent"); busy and wrong PIN get nothing.

## What exists today

| Area | Today | Change needed |
|---|---|---|
| History | Received files only, one line per file, last 30, kept in `settings.json` | Sent and received, one line per transfer, separate store |
| Hashing | Sender hashes before sending only if "create checksums" is on (off by default). Receiver hashes the incoming bytes only if a checksum was sent | Both sides always hash during the transfer |
| Device identity | RSA-2048 key and self-signed certificate. Device ID = SHA-256 of the certificate. Proven to the peer by mutual TLS | Reuse it for signing |

## Record format, version 1

Each device writes a **statement** holding only what it observed, and signs it. A receipt file
(`*.kutumareceipt`) holds one or two statements:

```json
{
  "format": "neusend-receipt",
  "version": 1,
  "soloReason": null,
  "statements": [
    { "statement": "<base64 of the statement's UTF-8 JSON bytes>", "alg": "rsa-pss-sha256",
      "certificate": "<base64 DER>", "signature": "<base64>" }
  ]
}
```

A statement:

```json
{
  "version": 1,
  "role": "receiver",
  "transferId": "<the upload session ID>",
  "senderId": "<64 hex>",
  "receiverId": "<64 hex>",
  "senderName": "Dapper Wolf",
  "receiverName": "Swift Falcon",
  "startedAt": "2026-12-31T14:14:05-05:00",
  "finishedAt": "2026-12-31T14:14:09-05:00",
  "acceptedBy": "person",
  "result": "complete",
  "files": [ { "id": "<file ID>", "name": "Exhibit A.pdf", "size": 8703000, "sha256": "<64 hex or null>", "status": "done" } ]
}
```

- `resumed`: present and `true` only for an interrupted transfer that was continued (0.3.0). See `RESUME.md`.
- `role`: `sender` or `receiver`. The sender's `sha256` is what it sent; the receiver's is what it read back from disk.
- `acceptedBy` (receiver only): `person`, `quickSave` or `quickSaveFavorite`.
- `result`: `complete`, `partial` or `cancelled`.
- `status` per file: `done`, `failed`, `notAccepted`, `notFinished`.
- "Verified" is never stored. It is worked out each time: two valid statements that agree on the transfer and both
  device IDs, the file `done` in both, and both hashes and sizes present and equal.
- `soloReason` is this device's unsigned note on why there is only one statement: `encryptionOff`,
  `peerUnsupported`, `exchangeFailed` or `waitingForPeer`.
- Times are each device's own clock, with its UTC offset. They are not reconciled.
- Names are relative file names. Local folder paths are never recorded.

## Hashing

- **Sent:** the sender hashes the bytes as it streams them into the request.
- **Written:** after the receiver closes the file, it reads it back from disk and hashes that. This costs one extra read per file.
- A failed or cancelled file has no hash.

## Signing and checking

- Each device signs its exact statement bytes, prefixed with `neusend-receipt-v1` and a zero byte, so the signature
  cannot be confused with any other use of the key. No JSON re-formatting is involved.
- The signature covers the session ID, both device IDs and every file hash that device observed.
- Algorithm: RSA-PSS with SHA-256, using `ring`.
- To check a file: verify each signature with the attached certificate, confirm the certificate's SHA-256 equals the
  device ID for that statement's role, and confirm both statements name the same session and devices.
- "Signed by both devices" needs all of that to pass.
- **Limit:** certificates are self-signed. Valid signatures show the statements were not changed after those keys
  signed them, not whose devices they are. So the check screen shows each device ID next to **this PC**, **paired**
  or **unknown**.

## Exchanging statements

Only over HTTPS. **With encryption off nothing is countersigned**: neither side can prove who the other is. Each
keeps its own statement and says that encryption was off.

1. A Kutuma receiver adds `"neusendReceipt": 1` to its `prepare-upload` answer. LocalSend ignores unknown fields.
2. When the transfer is final, the sender posts its signed statement to `/api/neusend/v1/receipt?sessionId=...`.
3. The receiver answers with its own signed statement. Each side stores both.

One call is enough, because neither side signs the other's data.

- The receiver accepts the call only from the certificate that opened that session, **once**, and only until 10
  minutes after the last activity. The statement must be signed by that same certificate and name this session and
  both devices.
- The sender accepts the answer only if its certificate is the one the connection is pinned to, and it names this
  session and both devices.
- "Final" means: all files sent, or cancelled, or (with failed files) when the sender closes the session, so that
  retries come first.

| Situation | Result |
|---|---|
| Other side is LocalSend (no `neusendReceipt`) | No call is made. "Only this device recorded it" |
| The call fails or times out | Each side keeps what it has. A transfer is never failed because of a receipt |
| The answer is lost | The receiver has both statements; the sender has its own only |

## When things go wrong

| Case | What is recorded | What the app says |
|---|---|---|
| Declined | History line only | "Send to X declined. Nothing was transferred" |
| Nothing selected | Nothing | |
| Cancelled mid-transfer | Finished files keep hashes; others `notFinished`. Statements exchanged if the peer can be reached | "Cancelled. 2 of 5 files arrived" |
| Some files fail | `partial`, failed files without a hash | "2 of 5 files arrived" |
| Sent and written hashes differ | Each statement keeps its own hash | "Did not match" for that file. Never "Verified" |
| Sender's up-front checksum differs (existing check) | `failed` | As a failed file |
| App closed or PC sleeps mid-transfer | Possibly nothing | |

## Storage, History, export

- Receipts are one file each in Kutuma's data folder, under `receipts\`. They are not uploaded anywhere.
- History lists transfers, grouped by day, with "View receipt". A transfer expands to its files, keeping "open" and "show in folder". Entries from before this change stay as they are, without a receipt.
- No automatic limit on stored receipts. Delete one, or "Delete all receipts", from History. This deletes this PC's
  copy only.
- **History off:** nothing is stored. The device still signs, so the other side's receipt can be complete. The setting moves out of the Receive group, since it now covers sending too.
- **PDF export** (Windows only) writes `name.pdf` and `name.kutumareceipt` side by side. If any character cannot be printed, it is
  shown as `[?]` and the PDF says, visibly, that the exact names are in the record file. The PDF says: "This PDF is not signed. The .kutumareceipt file saved with it is signed by both devices" (or "by this device only"). It shows full SHA-256 values and this sentence: "Records what two Kutuma devices exchanged, using each device's own clock. It does not show who was at the keyboard or whether a file was opened."
- **Check a receipt file:** a button in History opens a `.kutumareceipt` and shows the signature result, each device ID with **this PC**, **paired** or **unknown**, and the contents.
- **CSV export:** date, direction, other device, file name, size, SHA-256, result. Cells beginning with `=`, `+`, `-`, `@`, tab or carriage return (including full-width forms) get a leading `'`; all cells are quoted; UTF-8 with BOM.
- No wording about legal proof or compliance.

## Windows account names

Off by default. Statements are unchanged, because 0.2.0 to 0.3.1 reject unknown fields. Each side instead signs an
**account note** (prefix `kutuma-accounts-v1` and a zero byte): `version`, `role`, `transferId`, both device IDs,
`statementSha256` of its own statement, `senderAccount`, `receiverAccount`.

- In the file, `soloReason` holds `kutuma-accounts:{"reason": .., "notes": [{"note", "signature"}]}`. Older versions
  do not know that reason and show none. A note is checked with the certificate of the statement it names.
- A note can be removed without breaking the receipt. The README says so.
- On the wire, `neusendAccounts: 1` in the prepare-upload or resume request and answer says that a side understands
  notes. The receiver's name is in that answer (`neusendAccount`), the sender's in its note, which rides along with its
  statement as `accountNote`. Only over HTTPS, and only to a side that said it understands them.

## Untrusted input

Applies to the receipt call, its answer and opened receipt files.

- Size limits: 4 MB per statement, 6 MB per message, 10 MB per receipt file, 10,000 files.
- Lengths: names 64 characters, file names 1,024. Hashes exactly 64 hex characters. Sizes non-negative and below 2^53. Times must parse.
- Unknown `version` or `format`, unknown or duplicate fields in a statement: rejected.
- Control and text-direction characters in names are shown escaped, so a name cannot disguise itself.
- A certificate that does not parse, or an unexpected algorithm, is a failed signature.

## Code layout

- Rust: new `packages/core/src/receipt/` (format, signing, checking, limits), with small hooks in the client upload, server save and routes. New server events go through `ServerEventV2`.
- Flutter: `app/lib/kutuma/receipts/` (store, History screen, export). Small hooks in the send and receive controllers.
- Protocol v2 paths and fields are unchanged; only the optional field and one new path are added.

## New dependencies

| Package | Used for | License |
|---|---|---|
| `pdf` 3.12.0 (Dart) | Writing the PDF. Newer versions need a newer Dart than the project's | Apache-2.0 |
| `barcode` 2.2.9 (comes with `pdf`) | Not used directly | Apache-2.0 |
| `bidi` 2.0.13 (comes with `pdf`) | Not used: right-to-left text prints as `[?]` | MIT |
| `path_parsing` (comes with `pdf`) | Not used directly | MIT |
| `ring` 0.17 (Rust) | Signing and checking | Apache-2.0 and ISC; already built into the app |

**Version changes this forces:** `pdf` 3.12.0 needs `xml` 6, so `image` goes from 4.9.1 to 4.8.0 (used only to turn BMP
images into PNG), `xml` from 7.0.1 to 6.6.1 and `dbus` from 0.7.13 to 0.7.15.

Licenses for `pdf`, `barcode`, `bidi` and `path_parsing` were read from pub.dev; `ring`'s is to be confirmed by the installer's Rust license step.

**Build tool:** changing the Rust bridge needs `flutter_rust_bridge_codegen` 2.12.0, the version the project uses.

**Font:** the PDF uses Segoe UI read from Windows at export time, so no font is shipped. Characters it lacks (for example Chinese), and right-to-left text, print as `[?]` with a visible note; the `.kutumareceipt` file keeps the exact names.

## Tests

- Signing: two statements signed by two keys check out.
- Tampering: changing a byte of a statement, a signature, a certificate or a device ID fails the check.
- Hash mismatch: never "Verified".
- Peer without receipt support: transfer succeeds, no receipt calls, "Only this device recorded it".
- Limits: oversized and malformed input is rejected.
- CSV: formula-like file names are neutralized.
