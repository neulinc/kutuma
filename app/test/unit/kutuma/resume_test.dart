// Added by Neulinc
import 'dart:convert';
import 'dart:io';

import 'package:localsend_app/kutuma/receipts/receipt_model.dart';
import 'package:localsend_app/kutuma/receipts/receipt_recorder.dart';
import 'package:localsend_app/kutuma/resume/outgoing_store.dart';
import 'package:test/test.dart';

class _Signer implements ReceiptSigner {
  @override
  Future<String> sign(String statement) async => jsonEncode({'statement': statement});

  @override
  Future<void> accept({
    required String envelope,
    required String peerId,
    required String ownId,
    required bool peerIsSender,
    required String transferId,
  }) async {}
}

void main() {
  late Directory temp;

  setUp(() async => temp = await Directory.systemTemp.createTemp('kutuma_resume'));
  tearDown(() async => temp.delete(recursive: true));

  OutgoingFile file(String path, {int size = 3, int? modified}) =>
      OutgoingFile(id: '1', name: 'a.bin', path: path, size: size, modified: modified, fileType: 'other');

  OutgoingTransfer transfer(DateTime updatedAt) =>
      OutgoingTransfer(transferId: 'abc-1', peerId: 'B', peerName: 'Peer', updatedAt: updatedAt, files: [file('x')]);

  group('outgoing transfers', () {
    test('survive a restart until they are 7 days old', () async {
      var now = DateTime.utc(2027, 1, 1);
      final directory = Directory('${temp.path}/out');
      await OutgoingStore(directory, now: () => now).put(transfer(now));

      now = now.add(const Duration(days: 6, hours: 23));
      final loaded = await OutgoingStore(directory, now: () => now).load();
      expect(loaded.single.transferId, 'abc-1');
      expect(loaded.single.files.single.name, 'a.bin');
      expect(loaded.single.complete, false);

      now = now.add(const Duration(hours: 2));
      expect(await OutgoingStore(directory, now: () => now).load(), isEmpty);
      expect(directory.listSync(), isEmpty);
    });

    test('do not become files outside of their folder', () async {
      final store = OutgoingStore(Directory('${temp.path}/out'));
      await store.put(OutgoingTransfer(transferId: '../x', peerId: 'B', peerName: 'P', updatedAt: DateTime.now(), files: const []));
      expect(temp.listSync(recursive: true), isEmpty);
    });

    test('notice a changed or deleted source', () async {
      final source = File('${temp.path}/a.bin')..writeAsStringSync('abc');
      final modified = source.statSync().modified.millisecondsSinceEpoch;

      expect(await sourceUnchanged(file(source.path, modified: modified)), true);
      expect(await sourceUnchanged(file(source.path, modified: modified - 5000)), false);
      expect(await sourceUnchanged(file(source.path, size: 4, modified: modified)), false);
      source.deleteSync();
      expect(await sourceUnchanged(file(source.path, modified: modified)), null);
    });
  });

  group('the receipt of a resumed transfer', () {
    late List<StoredReceipt> saved;
    late ReceiptRecorder recorder;

    setUp(() {
      saved = [];
      recorder = ReceiptRecorder(signer: _Signer.new, save: (receipt) async => saved.add(receipt));
    });

    void begin(String sessionId, {String? transferId, bool resumed = false, String? localId}) => recorder.begin(
      sessionId: sessionId,
      transferId: transferId,
      resumed: resumed,
      localId: localId,
      outgoing: false,
      ownId: 'A' * 64,
      ownName: 'Me',
      peerId: 'B' * 64,
      peerName: 'Peer',
      encrypted: true,
      files: [
        RecordedFile(id: '1', name: 'a.bin', size: 1, accepted: true),
        RecordedFile(id: '2', name: 'b.bin', size: 2, accepted: true),
      ],
    );

    Map<String, dynamic> statement(StoredReceipt receipt) =>
        jsonDecode((receipt.receipt!['statements'] as List).first['statement'] as String) as Map<String, dynamic>;

    test('replaces the one of the interrupted attempt and names the first session', () async {
      begin('first');
      await recorder.fileResult(sessionId: 'first', fileId: '1', success: true, sha256: 'a' * 64);
      await recorder.fileResult(sessionId: 'first', fileId: '2', success: false);
      expect(statement(saved.last).containsKey('resumed'), false);

      begin('second', transferId: 'first', resumed: true);
      await recorder.restore(sessionId: 'second', fileId: '1', sha256: 'a' * 64);
      await recorder.fileResult(sessionId: 'second', fileId: '2', success: true, sha256: 'b' * 64);

      expect(saved.map((r) => r.id).toSet(), hasLength(1));
      expect(saved.last.transferId, 'first');
      final last = statement(saved.last);
      expect(last['transferId'], 'first');
      expect(last['resumed'], true);
      expect(last['result'], 'complete');
      expect(recorder.isTracking('first'), false);
    });

    test('keeps its History entry after a restart', () async {
      begin('second', transferId: 'first', resumed: true, localId: 'stored');
      await recorder.restore(sessionId: 'second', fileId: '1', sha256: 'a' * 64);
      await recorder.cancel('second');
      expect(saved.single.id, 'stored');
    });

    test('is not overwritten by the attempt it replaced', () async {
      begin('first');
      await recorder.fileResult(sessionId: 'first', fileId: '1', success: true);
      // The old session ends while the new one is already under way.
      final old = recorder.cancel('first');
      begin('second', transferId: 'first', resumed: true);
      await old;
      expect(saved, isEmpty);
    });
  });
}
