import 'dart:io';
import 'dart:typed_data';

import 'package:localsend_app/kutuma/receipts/receipt_export.dart';
import 'package:localsend_app/kutuma/receipts/receipt_model.dart';
import 'package:localsend_app/kutuma/receipts/receipt_text.dart';
import 'package:test/test.dart';

ReceiptVerdict verdict({bool signedByBoth = true, bool broken = false, String? written, String name = 'a.txt'}) {
  final sent = 'a' * 64;
  final onDisk = written ?? sent;
  return ReceiptVerdict.fromJson({
    'signedByBoth': signedByBoth,
    'broken': broken,
    'soloRole': null,
    'soloReason': null,
    'senderId': 'A' * 64,
    'receiverId': 'B' * 64,
    'senderName': 'Dapper Wolf',
    'receiverName': 'Swift Falcon',
    'startedAt': '2026-12-31T14:14:05-05:00',
    'finishedAt': '2026-12-31T14:14:09-05:00',
    'acceptedBy': 'person',
    'result': 'complete',
    'files': [
      {
        'id': '1',
        'name': name,
        'size': 3,
        'sentSha256': sent,
        'writtenSha256': onDisk,
        'senderStatus': 'done',
        'receiverStatus': 'done',
        'verified': signedByBoth && onDisk == sent,
        'mismatch': onDisk != sent,
      },
    ],
  });
}

void main() {
  test('one matching file is worded in the singular', () {
    expect(resultSummary(verdict()), 'The file arrived and matched');
  });

  test('shows a recorded time with the offset of the clock that recorded it', () {
    expect(receiptTime('2026-12-31T14:14:05-05:00'), 'Dec 31, 2026, 2:14 PM (UTC-05:00)');
    expect(receiptTime('2027-01-01T00:30:00+05:30'), 'Jan 1, 2027, 12:30 AM (UTC+05:30)');
    expect(receiptTime('2026-12-31T19:14:05Z'), 'Dec 31, 2026, 7:14 PM (UTC+00:00)');
    expect(receiptTime('not a time'), 'not a time');
  });

  test('formula-like values are neutralized in CSV', () {
    for (final value in ['=1+1', '+1', '-1', '@cmd', '\tx', '\rx', '  =1', '＝1', '\uFEFF=1']) {
      expect(csvCell(value), startsWith('"\''), reason: value);
    }
    expect(csvCell('report "final", v2.pdf'), '"report ""final"", v2.pdf"');
    expect(
      buildCsv([
        ['a', '=b'],
      ]),
      '"a","\'=b"\r\n',
    );
  });

  test('a hash mismatch is never called verified', () {
    final bad = verdict(written: 'b' * 64);
    expect(listState(bad), isNot(contains('verified')));
    expect(fileCheck(bad.files.single), 'Did not match');
    expect(listState(verdict()), 'files verified');
    expect(listState(verdict(signedByBoth: false)), 'recorded by this device only');
  });

  test('"Signed by both devices" needs both signatures', () {
    expect(signatureSummary(verdict(), own: true), startsWith('Signed by both devices'));
    expect(signatureSummary(verdict(signedByBoth: false), own: true), 'Only this device recorded it.');
    expect(signatureSummary(verdict(signedByBoth: false, broken: true), own: false), startsWith('The signatures do not match'));
  });

  test('devices are recognized by ID', () {
    expect(recognize('ab', ownId: 'AB', pairedIds: []), DeviceRecognition.thisPc);
    expect(recognize('cd', ownId: 'AB', pairedIds: ['CD']), DeviceRecognition.paired);
    expect(recognize('ef', ownId: 'AB', pairedIds: ['CD']), DeviceRecognition.unknown);
  });

  test('a Windows account is labelled as reported, not as identity', () {
    expect(accountLine(const []), null);
    expect(accountLine([r'CORP\jsmith']), r'Windows account (reported by that device): CORP\jsmith');
    expect(accountLine([r'PC\a', r'PC\b']), endsWith(r'PC\a / PC\b (the two records differ)'));
    // A name cannot reorder or break the line it is on.
    expect(accountLine(['a\u202Eb\nc']), endsWith(r'a\u202eb\u000ac'));
  });

  test('names cannot disguise themselves', () {
    expect(visibleText('invoice\u202Efdp.exe'), r'invoice\u202efdp.exe');
    expect(visibleText('a\nb'), r'a\u000ab');
  });

  test('unprintable and right-to-left characters are marked, never dropped', () {
    final glyphs = {for (var c = 0x20; c < 0x7F; c++) c, 0x05D0};
    expect(printableText('a.txt', glyphs), ('a.txt', false));
    expect(printableText('a漢.txt', glyphs), ('a[?].txt', true));
    expect(printableText('א', glyphs), ('[?]', true));
  });

  test(
    'the PDF is built with the Windows font',
    () async {
      final fonts = '${Platform.environment['SystemRoot']}\\Fonts';
      final pdf = await buildReceiptPdf(
        verdict: verdict(name: '契約.pdf'),
        fromLabel: 'Dapper Wolf · device ID AAAA…AA · this PC',
        toLabel: 'Swift Falcon · device ID BBBB…BB · paired',
        regular: ByteData.sublistView(File('$fonts\\segoeui.ttf').readAsBytesSync()),
        bold: ByteData.sublistView(File('$fonts\\segoeuib.ttf').readAsBytesSync()),
      );
      expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
    },
    testOn: 'windows',
  );
}
