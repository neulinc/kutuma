import 'dart:convert';
import 'dart:io';

import 'package:localsend_app/kutuma/receipts/receipt_model.dart';
import 'package:localsend_app/kutuma/receipts/receipt_recorder.dart';
import 'package:localsend_app/kutuma/receipts/windows_account.dart';
import 'package:localsend_app/provider/persistence_provider.dart';
import 'package:localsend_app/provider/security_provider.dart';
import 'package:localsend_isolates/model/stored_security_context.dart';
import 'package:localsend_isolates/rust/api/receipt.dart' as rust;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:refena_flutter/refena_flutter.dart';

final _logger = Logger('ReceiptStore');

/// The receipts stored on this device, newest first. One file each, never uploaded.
final receiptStoreProvider = NotifierProvider<ReceiptStore, List<StoredReceipt>>((ref) => ReceiptStore());

class ReceiptStore extends Notifier<List<StoredReceipt>> {
  Future<void>? _loading;

  @override
  List<StoredReceipt> init() => [];

  Future<Directory> _directory() async {
    final String base;
    if (ref.read(persistenceProvider).isPortableMode()) {
      base = File(Platform.resolvedExecutable).parent.path;
    } else if (Platform.isWindows) {
      base = path.join(Platform.environment['APPDATA']!, 'Kutuma');
    } else {
      base = (await getApplicationSupportDirectory()).path;
    }
    return Directory(path.join(base, 'receipts'));
  }

  /// Reads the stored receipts once.
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    final loaded = <StoredReceipt>[];
    try {
      final directory = await _directory();
      if (await directory.exists()) {
        await for (final file in directory.list()) {
          if (file is! File || !file.path.endsWith('.json')) {
            continue;
          }
          try {
            loaded.add(await _checked(StoredReceipt.fromJson(jsonDecode(await file.readAsString()) as Map<String, dynamic>)));
          } catch (e) {
            _logger.warning('Skipping an unreadable receipt', e);
          }
        }
      }
    } catch (e) {
      _logger.warning('Could not load the receipts', e);
    }
    final known = state.map((r) => r.id).toSet();
    state = _sorted([...state, ...loaded.where((r) => !known.contains(r.id))]);
  }

  Future<void> put(StoredReceipt receipt) async {
    final directory = await _directory();
    await directory.create(recursive: true);
    final target = path.join(directory.path, '${receipt.id}.json');
    final temporary = File('$target.tmp');
    await temporary.writeAsString(jsonEncode(receipt.toJson()), flush: true);
    await temporary.rename(target);
    final checked = await _checked(receipt);
    state = _sorted([checked, ...state.where((r) => r.id != receipt.id)]);
  }

  Future<void> delete(String id) async {
    final file = File(path.join((await _directory()).path, '$id.json'));
    if (await file.exists()) {
      await file.delete();
    }
    state = state.where((r) => r.id != id).toList();
  }

  Future<void> deleteAll() async {
    final directory = await _directory();
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
    state = [];
  }

  Future<StoredReceipt> _checked(StoredReceipt receipt) async {
    if (receipt.receipt == null) {
      return receipt;
    }
    try {
      return receipt.withVerdict(await checkReceiptFile(receipt.receiptJson));
    } catch (e) {
      _logger.warning('Could not check a receipt', e);
      return receipt;
    }
  }

  List<StoredReceipt> _sorted(List<StoredReceipt> receipts) => receipts..sort((a, b) => b.time.compareTo(a.time));
}

/// Checks the content of a `.kutumareceipt` file. Throws if it is not a readable receipt.
Future<ReceiptVerdict> checkReceiptFile(String content) async {
  return ReceiptVerdict.fromJson(jsonDecode(await rust.checkReceipt(file: content)) as Map<String, dynamic>);
}

class _RustSigner implements ReceiptSigner {
  final StoredSecurityContext _context;

  _RustSigner(this._context);

  @override
  Future<String> sign(String statement) => rust.signReceipt(statement: statement, privateKey: _context.privateKey, certificate: _context.certificate);

  @override
  Future<void> accept({
    required String envelope,
    required String peerId,
    required String ownId,
    required bool peerIsSender,
    required String transferId,
  }) => rust.acceptReceipt(envelope: envelope, peerId: peerId, ownId: ownId, peerIsSender: peerIsSender, transferId: transferId);

  @override
  Future<String> signAccounts({required String envelope, required String? senderAccount, required String? receiverAccount}) =>
      rust.signAccountNote(envelope: envelope, senderAccount: senderAccount, receiverAccount: receiverAccount, privateKey: _context.privateKey);

  @override
  Future<({String? sender, String? receiver})> readAccounts({required String note, required String envelope}) async {
    final json = jsonDecode(await rust.readAccountNote(note: note, envelope: envelope)) as Map<String, dynamic>;
    return (sender: json['senderAccount'] as String?, receiver: json['receiverAccount'] as String?);
  }
}

final receiptRecorderProvider = Provider(
  (ref) => ReceiptRecorder(
    signer: () => _RustSigner(ref.read(securityProvider)),
    account: () => ownReceiptAccount(ref),
    save: (receipt) async {
      // History off means no receipts are stored. Signing still happens, so the other side's record can be complete.
      if (ref.read(persistenceProvider).isSaveToHistory()) {
        await ref.notifier(receiptStoreProvider).load();
        await ref.notifier(receiptStoreProvider).put(receipt);
      }
    },
  ),
);
