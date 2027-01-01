# Transfer receipts: manual test

Needs two Windows PCs (A sends, B receives) on the same network, both running a build of `phase-7-receipts`.
One LocalSend device is needed for step 9.

## A normal transfer

1. Send two or three files from A to B and accept on B.
2. On both, open History. Expect one line, "files verified", and "View receipt".
3. Open the receipt on both. Expect "Signed by both devices", "Verified" on every file, and each device ID
   marked **this PC**, **paired** or **unknown**. Pair the devices and reopen: the other one reads **paired**.
4. Compare one fingerprint with `Get-FileHash <file>` in PowerShell on B.

## Export and check

5. Export PDF. Expect a `.pdf` and a `.kutumareceipt` next to each other. The PDF says it is not signed.
6. History → Check a receipt file → open the `.kutumareceipt`. Expect the signatures to check out.
7. Copy the `.kutumareceipt`, change one character inside a long `statement` value, and check the copy. Expect
   "signatures do not match" or a refusal to open it. It must not say signed by both.
8. Send a file with a Chinese or Arabic name and export. Expect `[?]` in the PDF with a visible note, and the
   exact name in the app.

## When there is only one signature

9. Send to and from a LocalSend device. Expect the transfer to work and "Only this device recorded it".
10. Turn encryption off on both, send, and open the receipt. Expect "Encryption was off", and no "Verified".

## Things that go wrong

11. Decline on B. A's History shows "declined", "NOT SENT". B stores nothing.
12. Send a large file and cancel half way, once from A and once from B. Expect "Cancelled", never "Verified"
    for the unfinished file.
13. On A, unplug the network during a transfer. Note what each History shows.

## History and settings

14. Export list (CSV) with a file named `=1+1.txt` in the list. Open it in Excel: the name shows as text.
15. Delete one receipt, then "Delete all receipts". The other PC keeps its copies.
16. Turn off "Save to history" (Settings, General) on B and send. B stores nothing; A's receipt is still
    signed by both.
17. Send a text message and use "receive via link". Neither makes a receipt.

## Look

18. Check History and the receipt in light and dark theme, and in a narrow window.
