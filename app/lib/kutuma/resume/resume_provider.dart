// Added by Neulinc
import 'dart:io';

import 'package:localsend_app/kutuma/resume/outgoing_store.dart';
import 'package:localsend_app/provider/persistence_provider.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:refena_flutter/refena_flutter.dart';

final _logger = Logger('Resume');

/// Resume needs sources and destinations that are plain files, which rules out Android (SAF, gallery) and iOS.
bool resumeSupported() => checkPlatformIsDesktop();

/// `<data>/resume/<in|out>`, next to the receipts.
Future<String> resumeDirectory(Ref ref, String direction) async {
  final String base;
  if (ref.read(persistenceProvider).isPortableMode()) {
    base = File(Platform.resolvedExecutable).parent.path;
  } else if (Platform.isWindows) {
    base = path.join(Platform.environment['APPDATA']!, 'Kutuma');
  } else {
    base = (await getApplicationSupportDirectory()).path;
  }
  return path.join(base, 'resume', direction);
}

/// The unfinished transfers of this device as a sender. Errors are logged: resume must never make a transfer fail.
final outgoingProvider = NotifierProvider<OutgoingNotifier, List<OutgoingTransfer>>((ref) => OutgoingNotifier());

class OutgoingNotifier extends Notifier<List<OutgoingTransfer>> {
  Future<OutgoingStore>? _store;

  /// Serializes writes.
  Future<void> _writing = Future.value();

  @override
  List<OutgoingTransfer> init() => [];

  Future<OutgoingStore> _open() => _store ??= () async {
    final store = OutgoingStore(Directory(await resumeDirectory(ref, 'out')));
    final loaded = await store.load();
    final known = state.map((t) => t.transferId).toSet();
    state = [...state, ...loaded.where((t) => !known.contains(t.transferId))];
    return store;
  }();

  Future<void> load() => _run((_) async {});

  Future<void> put(OutgoingTransfer transfer) {
    state = [transfer, ...state.where((t) => t.transferId != transfer.transferId)];
    return _run((store) => store.put(transfer));
  }

  /// The receiver has the whole file. The record goes once it has all of them.
  Future<void> fileDone(String transferId, String fileId, String? sha256) async {
    final transfer = state.where((t) => t.transferId == transferId).firstOrNull;
    final file = transfer?.files.where((f) => f.id == fileId).firstOrNull;
    if (transfer == null || file == null) {
      return;
    }
    await update(transferId, [file.finished(sha256)]);
  }

  /// Replaces files of a transfer. The record goes once nothing is left to send.
  Future<void> update(String transferId, List<OutgoingFile> files) async {
    var next = state.where((t) => t.transferId == transferId).firstOrNull;
    if (next == null) {
      return;
    }
    for (final file in files) {
      next = next!.withFile(file, DateTime.now());
    }
    await (next!.complete ? remove(transferId) : put(next));
  }

  Future<void> remove(String transferId) {
    state = state.where((t) => t.transferId != transferId).toList();
    return _run((store) => store.remove(transferId));
  }

  Future<void> _run(Future<void> Function(OutgoingStore store) action) {
    return _writing = _writing.then((_) async {
      try {
        await action(await _open());
      } catch (e) {
        _logger.warning('Could not update the unfinished transfers', e);
      }
    });
  }
}
