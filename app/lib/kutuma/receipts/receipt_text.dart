import 'package:intl/intl.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/kutuma/receipts/receipt_model.dart';

/// Whose certificate a device ID is, as far as this PC knows.
enum DeviceRecognition {
  thisPc,
  paired,
  unknown
  ;

  String get label => switch (this) {
    DeviceRecognition.thisPc => t.kutuma.receipts.thisPc,
    DeviceRecognition.paired => t.kutuma.receipts.paired,
    DeviceRecognition.unknown => t.kutuma.receipts.unknown,
  };
}

DeviceRecognition recognize(String deviceId, {required String ownId, required Iterable<String> pairedIds}) {
  final id = deviceId.toUpperCase();
  if (id == ownId.toUpperCase()) {
    return DeviceRecognition.thisPc;
  }
  return pairedIds.any((paired) => paired.toUpperCase() == id) ? DeviceRecognition.paired : DeviceRecognition.unknown;
}

/// A recorded time as the recording device's clock showed it, with that clock's UTC offset.
/// It is not converted to this PC's time zone.
String receiptTime(String iso) {
  final match = RegExp(r'^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(?::\d{2}(?:\.\d+)?)?)(Z|[+-]\d{2}:\d{2})$').firstMatch(iso);
  final wallClock = match == null ? null : DateTime.tryParse('${match[1]}Z');
  if (wallClock == null) {
    return visibleText(iso);
  }
  final offset = match![2] == 'Z' ? '+00:00' : match[2]!;
  return '${DateFormat('MMM d, y, h:mm a').format(wallClock)} (UTC$offset)';
}

/// Control and text direction characters in names from another device are shown escaped,
/// so a name cannot disguise itself.
String visibleText(String text) {
  return text.replaceAllMapped(
    RegExp('[\\x00-\\x1F\\x7F-\\x9F\u061C\u200B\u200E\u200F\u2028-\u202E\u2060\u2066-\u2069\uFEFF]'),
    (match) => '\\u${match[0]!.codeUnitAt(0).toRadixString(16).padLeft(4, '0')}',
  );
}

String shortId(String id) => id.length < 8 ? id : '${id.substring(0, 4)}…${id.substring(id.length - 2)}';

String shortHash(String? hash) => hash == null || hash.length < 12 ? '-' : '${hash.substring(0, 6)}…${hash.substring(hash.length - 4)}';

String fileCheck(ReceiptFileVerdict file) {
  if (file.mismatch) {
    return t.kutuma.receipts.fileMismatch;
  }
  if (file.verified) {
    return t.kutuma.receipts.fileVerified;
  }
  return file.arrived ? t.kutuma.receipts.fileNotVerified : t.kutuma.receipts.fileMissing;
}

String resultSummary(ReceiptVerdict verdict) {
  final summary = _filesSummary(verdict);
  return verdict.resumed ? '$summary. ${t.kutuma.resume.resumed}' : summary;
}

String _filesSummary(ReceiptVerdict verdict) {
  final total = verdict.files.length;
  if (verdict.anyMismatch) {
    return t.kutuma.receipts.mismatchCount(count: verdict.files.where((f) => f.mismatch).length, total: total);
  }
  if (verdict.result == 'cancelled') {
    return t.kutuma.receipts.cancelled(arrived: verdict.arrivedCount, total: total);
  }
  if (verdict.allVerified) {
    return total == 1 ? t.kutuma.receipts.oneMatched : t.kutuma.receipts.allMatched(count: total);
  }
  return t.kutuma.receipts.arrived(arrived: verdict.arrivedCount, total: total);
}

/// The short state shown in the History list. "Files verified" only when every file is.
String listState(ReceiptVerdict verdict) {
  if (verdict.broken) {
    return t.kutuma.receipts.broken;
  }
  if (verdict.anyMismatch) {
    return t.kutuma.receipts.didNotMatch;
  }
  if (verdict.allVerified) {
    return t.kutuma.receipts.filesVerified;
  }
  if (verdict.result != 'complete') {
    return resultSummary(verdict);
  }
  return verdict.signedByBoth ? t.kutuma.receipts.signedByBoth : t.kutuma.receipts.onlyThisDevice;
}

/// [own] is a receipt stored on this PC, as opposed to an opened file.
String signatureSummary(ReceiptVerdict verdict, {required bool own}) {
  if (verdict.broken) {
    return t.kutuma.receipts.signaturesBroken;
  }
  if (verdict.signedByBoth) {
    return t.kutuma.receipts.signaturesBoth;
  }
  final reason = switch (verdict.soloReason) {
    'encryptionOff' => t.kutuma.receipts.reasonEncryptionOff,
    'peerUnsupported' => t.kutuma.receipts.reasonPeerUnsupported,
    'exchangeFailed' => t.kutuma.receipts.reasonExchangeFailed,
    'waitingForPeer' => t.kutuma.receipts.reasonWaiting,
    _ => null,
  };
  return [own ? t.kutuma.receipts.signaturesOwn : t.kutuma.receipts.signaturesOne, ?reason].join(' ');
}

/// The line under a device that names its Windows account, or `null` without one. The label says who says so:
/// nothing verifies the name.
String? accountLine(List<String> accounts) {
  if (accounts.isEmpty) {
    return null;
  }
  final names = accounts.map(visibleText).join(' / ');
  final line = '${t.kutuma.receipts.windowsAccount}: $names';
  return accounts.length > 1 ? '$line (${t.kutuma.receipts.accountsDiffer})' : line;
}

String acceptedByText(ReceiptVerdict verdict) {
  final name = visibleText(verdict.receiverName);
  return switch (verdict.acceptedBy) {
    'quickSave' => t.kutuma.receipts.acceptedQuickSave(name: name),
    'quickSaveFavorite' => t.kutuma.receipts.acceptedFavorite(name: name),
    'person' => name,
    _ => '-',
  };
}

/// One cell of the CSV export. A value a spreadsheet would read as a formula is prefixed with `'`.
String csvCell(String value) {
  final safe = RegExp('^[\\s\uFEFF]*[=+\\-@＝＋－＠\t\r]').hasMatch(value) ? "'$value" : value;
  return '"${safe.replaceAll('"', '""')}"';
}

/// UTF-8 with a byte order mark is added when writing.
String buildCsv(List<List<String>> rows) => rows.map((row) => '${row.map(csvCell).join(',')}\r\n').join();
