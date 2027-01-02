import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/kutuma/receipts/receipt_model.dart';
import 'package:localsend_app/kutuma/receipts/receipt_text.dart';
import 'package:localsend_app/model/persistence/receive_history_entry.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_isolates/util/file_size_helper.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// The list of History as CSV rows, header first.
List<List<String>> historyRows(List<StoredReceipt> receipts, List<ReceiveHistoryEntry> others) {
  final rows = <List<String>>[
    ['Date', 'Direction', 'Other device', 'File name', 'Size (bytes)', 'SHA-256', 'Result'],
  ];
  for (final receipt in receipts) {
    final date = receipt.time.toLocal().toIso8601String();
    final direction = receipt.outgoing ? 'Sent' : 'Received';
    final verdict = receipt.verdict;
    if (receipt.declined || verdict == null) {
      rows.add([date, direction, receipt.peerName, '', '', '', receipt.declined ? 'Declined' : 'Unreadable receipt']);
      continue;
    }
    for (final file in verdict.files) {
      final hash = (receipt.outgoing ? file.sentSha256 : file.writtenSha256) ?? '';
      rows.add([date, direction, receipt.peerName, file.name, '${file.size}', hash, fileCheck(file)]);
    }
  }
  for (final entry in others) {
    rows.add([entry.timestamp.toLocal().toIso8601String(), 'Received', entry.senderAlias, entry.fileName, '${entry.fileSize}', '', '']);
  }
  return rows;
}

/// Asks where to save [bytes] and writes them there. Returns `false` if the user cancelled.
Future<bool> saveBytes({required String fileName, required Uint8List bytes}) async {
  final mobile = checkPlatform([TargetPlatform.android, TargetPlatform.iOS]);
  final target = await FilePicker.saveFile(fileName: fileName, bytes: mobile ? bytes : null);
  if (target == null) {
    return false;
  }
  if (!mobile) {
    await File(target).writeAsBytes(bytes, flush: true);
  }
  return true;
}

Uint8List csvBytes(List<List<String>> rows) => Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(buildCsv(rows))]);

/// The PDF uses the font Windows ships, so none is redistributed.
bool get canExportPdf => checkPlatform([TargetPlatform.windows]);

/// Saves `name.pdf` and, next to it, `name.kutumareceipt`. Returns `false` if the user cancelled.
Future<bool> exportReceipt({
  required StoredReceipt? stored,
  required String receiptJson,
  required ReceiptVerdict verdict,
  required String fromLabel,
  required String toLabel,
}) async {
  final date = DateTime.tryParse(verdict.startedAt)?.toLocal() ?? DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final name = 'Kutuma receipt ${date.year}-${two(date.month)}-${two(date.day)} ${two(date.hour)}${two(date.minute)}';
  final target = await FilePicker.saveFile(fileName: '$name.pdf', type: FileType.custom, allowedExtensions: ['pdf']);
  if (target == null) {
    return false;
  }
  final base = target.toLowerCase().endsWith('.pdf') ? target.substring(0, target.length - 4) : target;
  final fonts = '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\Fonts';
  final pdf = await buildReceiptPdf(
    verdict: verdict,
    fromLabel: fromLabel,
    toLabel: toLabel,
    regular: ByteData.sublistView(await File('$fonts\\segoeui.ttf').readAsBytes()),
    bold: ByteData.sublistView(await File('$fonts\\segoeuib.ttf').readAsBytes()),
  );
  await File('$base.pdf').writeAsBytes(pdf, flush: true);
  await File('$base.kutumareceipt').writeAsString(receiptJson, flush: true);
  return true;
}

/// Replaces what the font cannot print, or what the PDF library would lay out wrongly (right-to-left text), with `[?]`.
(String, bool) printableText(String text, Set<int> glyphs) {
  final result = StringBuffer();
  var replaced = false;
  for (final rune in visibleText(text).runes) {
    final rightToLeft = (rune >= 0x0590 && rune <= 0x08FF) || (rune >= 0xFB1D && rune <= 0xFEFC) || (rune >= 0x10800 && rune <= 0x10FFF);
    if (!rightToLeft && glyphs.contains(rune)) {
      result.writeCharCode(rune);
    } else {
      result.write('[?]');
      replaced = true;
    }
  }
  return (result.toString(), replaced);
}

Future<Uint8List> buildReceiptPdf({
  required ReceiptVerdict verdict,
  required String fromLabel,
  required String toLabel,
  required ByteData regular,
  required ByteData bold,
}) {
  // A character must exist in both weights.
  final glyphs = TtfParser(regular).charToGlyphIndexMap.keys.toSet().intersection(TtfParser(bold).charToGlyphIndexMap.keys.toSet());
  var missing = false;
  String clean(String text) {
    final (printable, replaced) = printableText(text, glyphs);
    missing |= replaced;
    return printable;
  }

  final r = t.kutuma.receipts;
  // Cleaned line by line: a line break is not a character of the font.
  String party(String label, List<String> accounts) => [clean(label), if (accountLine(accounts) case final String line) clean(line)].join('\n');
  final details = [
    (r.sentAt, clean(receiptTime(verdict.startedAt))),
    (r.from, party(fromLabel, verdict.senderAccounts)),
    (r.to, party(toLabel, verdict.receiverAccounts)),
    (r.acceptedBy, clean(acceptedByText(verdict))),
    (r.result, clean(resultSummary(verdict))),
  ];
  final files = [
    for (final file in verdict.files)
      [
        clean(file.name),
        file.size.asReadableFileSize,
        fileCheck(file),
        [
          if (file.sentSha256 != null) 'sent     ${file.sentSha256}',
          if (file.writtenSha256 != null) 'written ${file.writtenSha256}',
        ].join('\n'),
      ],
  ];
  final signatures = clean(signatureSummary(verdict, own: false));
  final pdfNote = verdict.broken
      ? r.pdfSignedBroken
      : verdict.signedByBoth
      ? r.pdfSignedBoth
      : r.pdfSignedOne;

  final document = pw.Document(
    theme: pw.ThemeData.withFont(base: pw.Font.ttf(regular), bold: pw.Font.ttf(bold)),
  );
  document.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      maxPages: 1000,
      footer: (context) => pw.Text('${r.disclaimer}  ${context.pageNumber}/${context.pagesCount}', style: const pw.TextStyle(fontSize: 8)),
      build: (context) => [
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(r.title, style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
            pw.Text('kutuma', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          ],
        ),
        pw.SizedBox(height: 12),
        if (missing) ...[
          pw.Container(
            padding: const pw.EdgeInsets.all(8),
            decoration: pw.BoxDecoration(border: pw.Border.all(width: 1.5)),
            child: pw.Text(r.pdfMissing, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10)),
          ),
          pw.SizedBox(height: 10),
        ],
        for (final (label, value) in details)
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 3),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.SizedBox(width: 90, child: pw.Text(label, style: const pw.TextStyle(fontSize: 10))),
                pw.Expanded(child: pw.Text(value, style: const pw.TextStyle(fontSize: 10))),
              ],
            ),
          ),
        pw.SizedBox(height: 10),
        for (final [name, size, check, hashes] in files) ...[
          pw.Divider(height: 8, thickness: 0.5),
          pw.Text(name, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10)),
          pw.Text('$size · $check', style: const pw.TextStyle(fontSize: 9)),
          if (hashes.isNotEmpty) pw.Text(hashes, style: pw.TextStyle(font: pw.Font.courier(), fontSize: 8)),
        ],
        pw.SizedBox(height: 12),
        pw.Text(signatures, style: const pw.TextStyle(fontSize: 10)),
        pw.SizedBox(height: 4),
        pw.Text(pdfNote, style: const pw.TextStyle(fontSize: 10)),
        if (verdict.accountNoteInvalid) pw.Text(r.accountNoteInvalid, style: const pw.TextStyle(fontSize: 10)),
      ],
    ),
  );
  return document.save();
}
