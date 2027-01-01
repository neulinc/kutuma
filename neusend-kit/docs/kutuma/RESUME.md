# Resuming interrupted transfers (design, 0.3.0)

An interrupted file transfer continues where it stopped, with one click on the sending PC.

## Rules
- Only over HTTPS. The receiver remembers the certificate that started a transfer; only that certificate can resume it.
- Resume is started by the sender and survives a restart of either app.
- Finished files are skipped. A half-sent file continues from the last byte the receiver flushed to disk.
- A file that is not complete and checked is named `<name>.kutumapart`. It gets its real name only after the SHA-256 of
  the whole file on disk equals the SHA-256 of the whole source. An existing file is never replaced.
- A partial file that was altered or deleted restarts that file and says why.
- The receiver does not ask again for unchanged files.
- A source whose size or content changed since it was accepted needs a new Accept, also with Quick Save on. The receiver
  sees the file name, the old and new size and that it changed. Declined: that file's partial is deleted, the other
  files continue, and the file is "not accepted" in History and the receipt. It stays declined.
- Unfinished transfers are forgotten, and their partial files deleted, 7 days after the last activity. The user can
  discard one earlier.
- LocalSend and older Kutuma: unchanged, no resume.

## Behaviour worth knowing
- The sender takes a SHA-256 of each accepted file before the first byte goes out, so that a change is noticed even
  if size and time are the same. Large files start later for it, and resuming reads the unfinished files once more.
- A transfer broken off during that first read cannot be resumed; nothing was sent yet.
- A changed file that is declined keeps nothing: its partial is gone. Until the receiver answers, nothing is touched.
- A file that changes while it is being sent is not completed. The next resume asks about it.
- The receiver learns of a change of content (same size) from the sender, the same device that offered the file.
- A source file that is gone is listed as failed in the resumed receipt.
- A finished file is skipped even if it was since moved or deleted on the receiving PC.
- Resume records are kept even with "Save to history" off; they hold file names and paths until the transfer is
  complete, discarded or 7 days old.
- The partial file is checked up to the last point written down, which moves every 8 MB: after the app is killed, up
  to 8 MB is sent again.
- Discarding on the sending PC does not delete the partial on the receiving PC.

## Wire (added to protocol v2, nothing changed)
1. The sender adds `"neusendResume": 1` to `prepare-upload`. A receiver that will keep partials answers with the same field.
2. `upload` takes an extra query parameter `offset`: the body starts at that byte.
3. `POST /api/neusend/v1/finish?sessionId&fileId&token&sha256` after the body: the receiver reads the partial back,
   compares, renames. 200, or 422 and the partial is emptied.
4. `POST /api/neusend/v1/resume` `{transferId, files:[{id,size,changed}]}`: 200 with a new `sessionId` and, per file,
   `done`, `declined`, or `token`, `offset`, `prefixSha256` and `restartReason`. With a changed file, the answer waits
   for the receiving user. 403 unknown transfer or other certificate, 409 busy.
   The sender compares `prefixSha256` with the same bytes of its source, and the hash of the whole file with the
   accepted one; if either differs it stops without finishing.

## State
- Receiver (Rust core): one JSON file per transfer in `<data>/resume/in/`: certificate, files, partial path, the
  offset and hash of the last checkpoint, whether the file was declined. Written every 8 MB, after the file data is flushed.
- Sender (app): one JSON file per transfer in `<data>/resume/out/`: receiver fingerprint, source paths, sizes,
  modification times, accepted hashes, which files are done or declined.

## Receipts
`transferId` stays the ID of the first session. Both statements of a resumed transfer carry `"resumed": true`
(left out otherwise). The History entry of the interrupted transfer is replaced, not duplicated.
Kutuma 0.2.0 cannot read a receipt file with that field.

## Not resumable
Encryption off; content that is only in memory after the sender restarts; destinations that are not plain files
(Android SAF, gallery); text messages; "receive via link"; the command-line tool.
