import 'dart:async';
import 'dart:convert';

import 'package:localsend_app/kutuma/receipts/receipt_model.dart';
import 'package:logging/logging.dart';
import 'package:uuid/uuid.dart';

final _logger = Logger('ReceiptRecorder');

/// The signing done by the Rust core.
abstract class ReceiptSigner {
  /// Signs a statement of this device and returns the envelope as JSON.
  Future<String> sign(String statement);

  /// Throws unless [envelope] is signed by the certificate of [peerId] and names this session and both devices.
  Future<void> accept({
    required String envelope,
    required String peerId,
    required String ownId,
    required bool peerIsSender,
    required String transferId,
  });

  /// Signs the Windows account names for the statement [envelope] of this device and returns the note as JSON.
  Future<String> signAccounts({required String envelope, required String? senderAccount, required String? receiverAccount});

  /// The names in the peer's [note]. Throws unless it is signed for the peer's statement [envelope].
  Future<({String? sender, String? receiver})> readAccounts({required String note, required String envelope});
}

/// Why a receipt has this device's statement only.
abstract class SoloReason {
  static const encryptionOff = 'encryptionOff';
  static const peerUnsupported = 'peerUnsupported';
  static const exchangeFailed = 'exchangeFailed';
  static const waitingForPeer = 'waitingForPeer';
}

class RecordedFile {
  final String id;
  final String name;
  final int size;
  final bool accepted;

  RecordedFile({required this.id, required this.name, required this.size, required this.accepted});
}

class _File {
  final RecordedFile info;
  String? status;
  String? sha256;

  _File(this.info);
}

class _Transfer {
  final String localId;
  final String sessionId;

  /// The session ID of the first session of the transfer: what the statements name.
  final String transferId;
  final bool resumed;
  final bool outgoing;
  final String ownId;
  final String ownName;
  final String peerId;
  final String peerName;
  final bool encrypted;
  final bool peerSupports;
  final String? acceptedBy;
  final DateTime startedAt;
  DateTime? finishedAt;
  final Map<String, _File> files;
  final Map<String, String> paths = {};
  bool cancelled = false;

  /// A resumed attempt took over: nothing of this one is written anymore.
  bool superseded = false;
  bool exchangeStarted = false;
  String? peerEnvelope;

  /// The peer understands account notes. Only then is one sent to it.
  bool peerAccounts;

  /// The peer's Windows account, as it told it.
  String? peerAccount;
  String? peerNote;
  String? soloReason;

  /// Completes once every accepted file has a result, or the transfer is cancelled.
  final settled = Completer<void>();

  /// Serializes writes, so an older state never overwrites a newer one.
  Future<void> writing = Future.value();

  _Transfer({
    required this.localId,
    required this.sessionId,
    required this.transferId,
    required this.resumed,
    required this.outgoing,
    required this.ownId,
    required this.ownName,
    required this.peerId,
    required this.peerName,
    required this.encrypted,
    required this.peerSupports,
    required this.peerAccounts,
    required this.peerAccount,
    required this.acceptedBy,
    required this.startedAt,
    required List<RecordedFile> files,
  }) : files = {for (final file in files) file.id: _File(file)};

  bool get allReported => files.values.every((file) => !file.info.accepted || file.status != null);
}

/// Collects what this device observes of each transfer, signs it, and exchanges signed statements with the peer.
/// Nothing here may make a transfer fail: errors are logged.
class ReceiptRecorder {
  final ReceiptSigner Function() _signer;
  final Future<void> Function(StoredReceipt receipt) _save;
  final DateTime Function() _now;

  /// This user's Windows account, if it is to be included.
  final Future<String?> Function() _account;
  final Duration settleTimeout;
  final Map<String, _Transfer> _transfers = {};

  ReceiptRecorder({
    required ReceiptSigner Function() signer,
    required Future<void> Function(StoredReceipt receipt) save,
    DateTime Function() now = DateTime.now,
    this.settleTimeout = const Duration(seconds: 30),
    Future<String?> Function()? account,
  }) : _account = account ?? (() async => null),
       _signer = signer,
       _save = save,
       _now = now;

  bool isTracking(String sessionId) => _transfers.containsKey(sessionId);

  /// A transfer starts: the request was accepted.
  void begin({
    required String sessionId,
    required bool outgoing,
    required String ownId,
    required String ownName,
    required String peerId,
    required String peerName,
    required bool encrypted,
    bool peerSupports = false,
    bool peerAccounts = false,
    String? peerAccount,
    String? acceptedBy,
    required List<RecordedFile> files,
    String? transferId,
    bool resumed = false,
    String? localId,
  }) {
    final transfer = transferId ?? sessionId;
    if (resumed) {
      // The interrupted attempt gives way to this one: one History entry per transfer.
      for (final old in _transfers.values.where((t) => t.transferId == transfer).toList()) {
        localId = old.localId;
        old.superseded = true;
        _transfers.remove(old.sessionId);
      }
    }
    if (_transfers.length >= 32) {
      _transfers.remove(_transfers.keys.first);
    }
    _transfers[sessionId] = _Transfer(
      localId: localId ?? const Uuid().v4(),
      sessionId: sessionId,
      transferId: transfer,
      resumed: resumed,
      outgoing: outgoing,
      ownId: _deviceId(ownId),
      ownName: _limit(ownName, 64),
      peerId: _deviceId(peerId),
      peerName: _limit(peerName, 64),
      encrypted: encrypted,
      peerSupports: peerSupports,
      peerAccounts: peerAccounts,
      peerAccount: _accountName(peerAccount),
      acceptedBy: acceptedBy,
      startedAt: _now(),
      files: files,
    );
  }

  /// A file was sent, or received and saved. [sha256] is what was sent, or what was read back from disk.
  Future<void> fileResult({
    required String sessionId,
    required String fileId,
    required bool success,
    String? sha256,
    String? path,
  }) async {
    final transfer = _transfers[sessionId];
    final file = transfer?.files[fileId];
    if (transfer == null || file == null) {
      return;
    }
    file.status = success ? 'done' : 'failed';
    file.sha256 = success ? sha256 : null;
    if (success && path != null) {
      transfer.paths[fileId] = path;
    }
    if (transfer.allReported) {
      _settle(transfer);
      // An outgoing receipt is written when the send session reports it (see [finishOutgoing]).
      if (!transfer.outgoing) {
        await _write(transfer);
      }
    }
  }

  /// A file that arrived in an earlier session of a resumed transfer.
  Future<void> restore({required String sessionId, required String fileId, String? sha256, String? path}) =>
      fileResult(sessionId: sessionId, fileId: fileId, success: true, sha256: sha256, path: path);

  /// For a resumed transfer with nothing left to wait for, e.g. because every remaining file was declined.
  Future<void> settleIfReported(String sessionId) async {
    final transfer = _transfers[sessionId];
    if (transfer == null || !transfer.allReported) {
      return;
    }
    _settle(transfer);
    if (!transfer.outgoing) {
      await _write(transfer);
    }
  }

  Future<void> cancel(String sessionId) async {
    final transfer = _transfers[sessionId];
    if (transfer == null || transfer.allReported) {
      return;
    }
    transfer.cancelled = true;
    _settle(transfer);
    if (!transfer.outgoing) {
      await _write(transfer);
    }
  }

  /// The send session is over, or all its files are done. With [isFinal], no retry can follow and the statements are
  /// exchanged through [send], once.
  Future<void> finishOutgoing({
    required String sessionId,
    required bool isFinal,
    required Future<String> Function(String envelope) send,
  }) async {
    final transfer = _transfers[sessionId];
    if (transfer == null || !transfer.outgoing || transfer.exchangeStarted) {
      return;
    }
    if (!transfer.allReported) {
      if (!isFinal) {
        return;
      }
      transfer.cancelled = true;
    }
    if (!isFinal) {
      await _write(transfer);
      return;
    }

    transfer.exchangeStarted = true;
    if (!transfer.encrypted) {
      transfer.soloReason = SoloReason.encryptionOff;
    } else if (!transfer.peerSupports) {
      transfer.soloReason = SoloReason.peerUnsupported;
    } else {
      try {
        final statement = await _sign(transfer);
        final note = transfer.peerAccounts ? await _accountNote(transfer, statement) : null;
        final (answer, peerNote) = _split(await send(_join(statement, note)));
        await _signer().accept(
          envelope: answer,
          peerId: transfer.peerId,
          ownId: transfer.ownId,
          peerIsSender: false,
          transferId: transfer.transferId,
        );
        transfer.peerEnvelope = answer;
        await _takeNote(transfer, peerNote, answer);
      } catch (e) {
        _logger.warning('Could not exchange the receipt', e);
        transfer.soloReason = SoloReason.exchangeFailed;
      }
    }
    await _write(transfer);
  }

  /// The sender's statement arrived. Returns this device's signed statement, or `null` to refuse.
  Future<String?> onSenderStatement(String sessionId, String envelope) async {
    final transfer = _transfers[sessionId];
    // Without encryption nothing is countersigned.
    if (transfer == null || transfer.outgoing || !transfer.encrypted || transfer.peerEnvelope != null) {
      return null;
    }
    try {
      final (statement, note) = _split(envelope);
      await _signer().accept(
        envelope: statement,
        peerId: transfer.peerId,
        ownId: transfer.ownId,
        peerIsSender: true,
        transferId: transfer.transferId,
      );
      // A sender that sends a note understands one in the answer.
      transfer.peerAccounts = note != null;
      await _takeNote(transfer, note, statement);
      // The result of the last file may still be on its way.
      await transfer.settled.future.timeout(settleTimeout, onTimeout: () {});
      final answer = await _sign(transfer);
      transfer.peerEnvelope = statement;
      await _write(transfer, own: answer);
      return _join(answer, transfer.peerAccounts ? await _accountNote(transfer, answer) : null);
    } catch (e) {
      _logger.warning('Could not countersign the receipt', e);
      return null;
    }
  }

  /// This device's signed note on the account names, if it knows any.
  Future<String?> _accountNote(_Transfer t, String envelope) async {
    try {
      final own = _accountName(await _account());
      final sender = t.outgoing ? own : t.peerAccount;
      final receiver = t.outgoing ? t.peerAccount : own;
      if (sender == null && receiver == null) {
        return null;
      }
      return await _signer().signAccounts(envelope: envelope, senderAccount: sender, receiverAccount: receiver);
    } catch (e) {
      // The receipt goes without names.
      _logger.warning('Could not sign the account names', e);
      return null;
    }
  }

  /// Keeps the peer's note if it checks out.
  Future<void> _takeNote(_Transfer t, String? note, String envelope) async {
    if (note == null) {
      return;
    }
    try {
      final names = await _signer().readAccounts(note: note, envelope: envelope);
      t.peerAccount = _accountName(t.outgoing ? names.receiver : names.sender) ?? t.peerAccount;
      t.peerNote = note;
    } catch (e) {
      _logger.warning('Ignoring the account note of the other device', e);
    }
  }

  void _settle(_Transfer transfer) {
    transfer.finishedAt ??= _now();
    if (!transfer.settled.isCompleted) {
      transfer.settled.complete();
    }
  }

  Future<String> _sign(_Transfer transfer) => _signer().sign(jsonEncode(_statement(transfer)));

  Map<String, dynamic> _statement(_Transfer t) {
    final files = [
      for (final file in t.files.values)
        {
          'id': file.info.id,
          'name': _limit(file.info.name, 1024),
          'size': file.info.size,
          'sha256': file.sha256,
          'status': !file.info.accepted ? 'notAccepted' : file.status ?? 'notFinished',
        },
    ];
    return {
      'version': 1,
      'role': t.outgoing ? 'sender' : 'receiver',
      'transferId': t.transferId,
      'senderId': t.outgoing ? t.ownId : t.peerId,
      'receiverId': t.outgoing ? t.peerId : t.ownId,
      'senderName': t.outgoing ? t.ownName : t.peerName,
      'receiverName': t.outgoing ? t.peerName : t.ownName,
      'startedAt': isoWithOffset(t.startedAt),
      'finishedAt': isoWithOffset(t.finishedAt ?? _now()),
      'acceptedBy': t.outgoing ? null : t.acceptedBy,
      'result': t.cancelled
          ? 'cancelled'
          : files.every((file) => file['status'] == 'done')
          ? 'complete'
          : 'partial',
      'files': files,
      // Left out otherwise, so that older versions can still read the receipt.
      if (t.resumed) 'resumed': true,
    };
  }

  Future<void> _write(_Transfer transfer, {String? own}) {
    return transfer.writing = transfer.writing.then((_) async {
      try {
        if (transfer.superseded) {
          return;
        }
        final mine = own ?? await _sign(transfer);
        final peer = transfer.peerEnvelope;
        final reason = peer != null ? null : transfer.soloReason ?? (!transfer.encrypted ? SoloReason.encryptionOff : SoloReason.waitingForPeer);
        final ownNote = await _accountNote(transfer, mine);
        final notes = [
          if (ownNote != null) jsonDecode(ownNote),
          if (transfer.peerNote case final String note) jsonDecode(note),
        ];
        await _save(
          StoredReceipt(
            id: transfer.localId,
            outgoing: transfer.outgoing,
            declined: false,
            peerName: transfer.peerName,
            transferId: transfer.transferId,
            time: transfer.startedAt,
            fileCount: transfer.files.length,
            receipt: {
              'format': 'neusend-receipt',
              'version': 1,
              // Older versions reject unknown fields, so the notes travel in this free text.
              'soloReason': notes.isEmpty ? reason : 'kutuma-accounts:${jsonEncode({'reason': reason, 'notes': notes})}',
              'statements': [jsonDecode(mine), if (peer != null) jsonDecode(peer)],
            },
            paths: {...transfer.paths},
          ),
        );
      } catch (e) {
        _logger.warning('Could not write the receipt', e);
      }
    });
  }

  /// A send was declined: a History line without a signed receipt.
  Future<void> declined({required String peerName, required int fileCount}) async {
    try {
      await _save(
        StoredReceipt(
          id: const Uuid().v4(),
          outgoing: true,
          declined: true,
          peerName: _limit(peerName, 64),
          time: _now(),
          fileCount: fileCount,
          receipt: null,
          paths: const {},
        ),
      );
    } catch (e) {
      _logger.warning('Could not write the history entry', e);
    }
  }
}

/// On the wire an account note rides along with a statement envelope. This splits them again.
(String, String?) _split(String message) {
  try {
    final json = jsonDecode(message);
    if (json is Map<String, dynamic> && json.containsKey('accountNote')) {
      final note = json.remove('accountNote');
      return (jsonEncode(json), jsonEncode(note));
    }
  } on FormatException {
    // Not an envelope: checking it will say so.
  }
  return (message, null);
}

String _join(String envelope, String? note) =>
    note == null ? envelope : jsonEncode({...jsonDecode(envelope) as Map<String, dynamic>, 'accountNote': jsonDecode(note)});

/// An account name from Windows or from the other device, within what can be signed.
String? _accountName(String? name) => name == null || name.isEmpty ? null : _limit(name, 256);

/// A device ID is the SHA-256 of a certificate. Without encryption a peer may claim anything else; that is recorded as zeros.
String _deviceId(String id) => RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(id) ? id.toUpperCase() : '0' * 64;

String _limit(String text, int max) => text.runes.length <= max ? text : String.fromCharCodes(text.runes.take(max));

/// ISO 8601 in local time with its UTC offset, e.g. `2026-12-31T14:14:05-05:00`.
String isoWithOffset(DateTime time) {
  final local = time.toLocal();
  final offset = local.timeZoneOffset;
  String two(int n) => n.abs().toString().padLeft(2, '0');
  final sign = offset.isNegative ? '-' : '+';
  return '${local.year}-${two(local.month)}-${two(local.day)}T${two(local.hour)}:${two(local.minute)}:${two(local.second)}'
      '$sign${two(offset.inHours)}:${two(offset.inMinutes.remainder(60))}';
}
