import 'package:intl/intl.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/neusend/receipts/receipt_model.dart';

/// Whose certificate a device ID is, as far as this PC knows.
enum DeviceRecognition {
  thisPc,
  paired,
  unknown
  ;

  String get label => switch (this) {
    DeviceRecognition.thisPc => t.neusend.receipts.thisPc,
    DeviceRecognition.paired => t.neusend.receipts.paired,
    DeviceRecognition.unknown => t.neusend.receipts.unknown,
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
    return t.neusend.receipts.fileMismatch;
  }
  if (file.verified) {
    return t.neusend.receipts.fileVerified;
  }
  return file.arrived ? t.neusend.receipts.fileNotVerified : t.neusend.receipts.fileMissing;
}

String resultSummary(ReceiptVerdict verdict) {
  final total = verdict.files.length;
  if (verdict.anyMismatch) {
    return t.neusend.receipts.mismatchCount(count: verdict.files.where((f) => f.mismatch).length, total: total);
  }
  if (verdict.result == 'cancelled') {
    return t.neusend.receipts.cancelled(arrived: verdict.arrivedCount, total: total);
  }
  if (verdict.allVerified) {
    return total == 1 ? t.neusend.receipts.oneMatched : t.neusend.receipts.allMatched(count: total);
  }
  return t.neusend.receipts.arrived(arrived: verdict.arrivedCount, total: total);
}

/// The short state shown in the History list. "Files verified" only when every file is.
String listState(ReceiptVerdict verdict) {
  if (verdict.broken) {
    return t.neusend.receipts.broken;
  }
  if (verdict.anyMismatch) {
    return t.neusend.receipts.didNotMatch;
  }
  if (verdict.allVerified) {
    return t.neusend.receipts.filesVerified;
  }
  if (verdict.result != 'complete') {
    return resultSummary(verdict);
  }
  return verdict.signedByBoth ? t.neusend.receipts.signedByBoth : t.neusend.receipts.onlyThisDevice;
}

/// [own] is a receipt stored on this PC, as opposed to an opened file.
String signatureSummary(ReceiptVerdict verdict, {required bool own}) {
  if (verdict.broken) {
    return t.neusend.receipts.signaturesBroken;
  }
  if (verdict.signedByBoth) {
    return t.neusend.receipts.signaturesBoth;
  }
  final reason = switch (verdict.soloReason) {
    'encryptionOff' => t.neusend.receipts.reasonEncryptionOff,
    'peerUnsupported' => t.neusend.receipts.reasonPeerUnsupported,
    'exchangeFailed' => t.neusend.receipts.reasonExchangeFailed,
    'waitingForPeer' => t.neusend.receipts.reasonWaiting,
    _ => null,
  };
  return [own ? t.neusend.receipts.signaturesOwn : t.neusend.receipts.signaturesOne, ?reason].join(' ');
}

String acceptedByText(ReceiptVerdict verdict) {
  final name = visibleText(verdict.receiverName);
  return switch (verdict.acceptedBy) {
    'quickSave' => t.neusend.receipts.acceptedQuickSave(name: name),
    'quickSaveFavorite' => t.neusend.receipts.acceptedFavorite(name: name),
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
