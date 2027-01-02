import 'dart:convert';

/// A History entry: a signed receipt, or a declined send.
class StoredReceipt {
  /// Local ID, also the file name. Never taken from the other device.
  final String id;
  final bool outgoing;
  final bool declined;
  final String peerName;

  /// The ID both devices know the transfer by, to replace the entry when it is resumed.
  final String? transferId;
  final DateTime time;
  final int fileCount;

  /// The content of the `.kutumareceipt` file; `null` for a declined send.
  final Map<String, dynamic>? receipt;

  /// Where received files were saved, by file ID. Stays on this PC: not part of the receipt.
  final Map<String, String> paths;

  /// The result of checking [receipt]; `null` if there is none or it cannot be read.
  final ReceiptVerdict? verdict;

  const StoredReceipt({
    required this.id,
    required this.outgoing,
    required this.declined,
    required this.peerName,
    required this.time,
    required this.fileCount,
    required this.receipt,
    required this.paths,
    this.transferId,
    this.verdict,
  });

  String get receiptJson => jsonEncode(receipt);

  Map<String, dynamic> toJson() => {
    'id': id,
    'outgoing': outgoing,
    'declined': declined,
    'peerName': peerName,
    'transferId': transferId,
    'time': time.toUtc().toIso8601String(),
    'fileCount': fileCount,
    'receipt': receipt,
    'paths': paths,
  };

  factory StoredReceipt.fromJson(Map<String, dynamic> json) => StoredReceipt(
    id: json['id'] as String,
    outgoing: json['outgoing'] as bool,
    declined: json['declined'] as bool,
    peerName: json['peerName'] as String,
    transferId: json['transferId'] as String?,
    time: DateTime.parse(json['time'] as String),
    fileCount: json['fileCount'] as int,
    receipt: json['receipt'] as Map<String, dynamic>?,
    paths: (json['paths'] as Map<String, dynamic>).cast<String, String>(),
  );

  StoredReceipt withVerdict(ReceiptVerdict? verdict) => StoredReceipt(
    id: id,
    outgoing: outgoing,
    declined: declined,
    peerName: peerName,
    transferId: transferId,
    time: time,
    fileCount: fileCount,
    receipt: receipt,
    paths: paths,
    verdict: verdict,
  );
}

class ReceiptFileVerdict {
  final String id;
  final String name;
  final int size;
  final String? sentSha256;
  final String? writtenSha256;
  final String? senderStatus;
  final String? receiverStatus;
  final bool verified;
  final bool mismatch;

  ReceiptFileVerdict.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      name = json['name'] as String,
      size = json['size'] as int,
      sentSha256 = json['sentSha256'] as String?,
      writtenSha256 = json['writtenSha256'] as String?,
      senderStatus = json['senderStatus'] as String?,
      receiverStatus = json['receiverStatus'] as String?,
      verified = json['verified'] as bool,
      mismatch = json['mismatch'] as bool;

  /// The receiver's word counts; a sender-only record says what the sender saw.
  bool get arrived => (receiverStatus ?? senderStatus) == 'done';
}

/// The result of checking a receipt, as computed by the Rust core.
class ReceiptVerdict {
  final bool signedByBoth;

  /// A signature does not match, or the statements are about different transfers.
  final bool broken;
  final String? soloRole;
  final String? soloReason;
  final String senderId;
  final String receiverId;
  final String senderName;
  final String receiverName;
  final String startedAt;
  final String finishedAt;
  final String? acceptedBy;
  final String result;

  /// The transfer was interrupted and continued.
  final bool resumed;
  final List<ReceiptFileVerdict> files;

  /// Windows account names as the devices reported them; more than one if the two records differ.
  final List<String> senderAccounts;
  final List<String> receiverAccounts;

  /// An account note was altered or belongs to another receipt. It is not shown.
  final bool accountNoteInvalid;

  ReceiptVerdict.fromJson(Map<String, dynamic> json)
    : signedByBoth = json['signedByBoth'] as bool,
      broken = json['broken'] as bool,
      soloRole = json['soloRole'] as String?,
      soloReason = json['soloReason'] as String?,
      senderId = json['senderId'] as String,
      receiverId = json['receiverId'] as String,
      senderName = json['senderName'] as String,
      receiverName = json['receiverName'] as String,
      startedAt = json['startedAt'] as String,
      finishedAt = json['finishedAt'] as String,
      acceptedBy = json['acceptedBy'] as String?,
      result = json['result'] as String,
      resumed = json['resumed'] == true,
      senderAccounts = [...?(json['senderAccounts'] as List?)?.cast<String>()],
      receiverAccounts = [...?(json['receiverAccounts'] as List?)?.cast<String>()],
      accountNoteInvalid = json['accountNoteInvalid'] == true,
      files = [for (final file in json['files'] as List) ReceiptFileVerdict.fromJson(file as Map<String, dynamic>)];

  int get totalSize => files.fold(0, (sum, file) => sum + file.size);
  int get arrivedCount => files.where((file) => file.arrived).length;
  bool get allVerified => files.isNotEmpty && files.every((file) => file.verified);
  bool get anyMismatch => files.any((file) => file.mismatch);
}
