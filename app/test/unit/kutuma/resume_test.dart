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

  @override
  Future<String> signAccounts({required String envelope, required String? senderAccount, required String? receiverAccount}) async =>
      jsonEncode({'for': envelope, 'sender': senderAccount, 'receiver': receiverAccount});

  @override
  Future<({String? sender, String? receiver})> readAccounts({required String note, required String envelope}) async {
    final json = jsonDecode(note) as Map<String, dynamic>;
    if (json['for'] != envelope) {
      throw Exception('note is about another statement');
    }
    return (sender: json['sender'] as String?, receiver: json['receiver'] as String?);
  }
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

    test('notice a changed or deleted source by its content', () async {
      final source = File('${temp.path}/a.bin')..writeAsStringSync('abc');
      final modified = source.statSync().modified.millisecondsSinceEpoch;
      Future<String> hash(String path) async => File(path).readAsStringSync();
      OutgoingFile accepted({String? sha256, int? at}) => OutgoingFile(
        id: '1',
        name: 'a.bin',
        path: source.path,
        size: 3,
        modified: at ?? modified,
        fileType: 'other',
        acceptedSha256: sha256,
      );

      // Only touched: the same content needs no new Accept.
      expect((await checkSource(accepted(sha256: 'abc', at: modified - 5000), hash))!.changed, false);
      // Same size and time, other content.
      expect((await checkSource(accepted(sha256: 'abd'), hash))!.changed, true);
      // Nothing to compare the content with.
      expect((await checkSource(accepted(), hash))!.changed, false);
      expect((await checkSource(accepted(at: modified - 5000), hash))!.changed, true);

      source.writeAsStringSync('abcd');
      final grown = await checkSource(accepted(sha256: 'abc'), hash);
      expect((grown!.changed, grown.size, grown.sha256), (true, 4, 'abcd'));
      source.deleteSync();
      expect(await checkSource(accepted(), hash), null);
    });

    test('remember a declined file, which no longer counts', () async {
      final store = OutgoingStore(Directory('${temp.path}/out'));
      final declined = file('x', size: 7).declinedAt(9);
      final other = OutgoingFile(id: '2', name: 'b', path: 'y', size: 5, modified: null, fileType: 'other');
      await store.put(OutgoingTransfer(transferId: 'abc', peerId: 'B', peerName: 'P', updatedAt: DateTime.now(), files: [declined, other]));

      final loaded = (await store.load()).single;
      expect((loaded.files.first.declined, loaded.files.first.size), (true, 9));
      expect((loaded.fileCount, loaded.totalBytes, loaded.complete), (1, 5, false));
      expect(loaded.withFile(other.finished('s'), DateTime.now()).complete, true);
    });
  });

  group('the receipt of a resumed transfer', () {
    late List<StoredReceipt> saved;
    late ReceiptRecorder recorder;

    setUp(() {
      saved = [];
      recorder = ReceiptRecorder(signer: _Signer.new, save: (receipt) async => saved.add(receipt));
    });

    void begin(String sessionId, {String? transferId, bool resumed = false, String? localId, Set<String> declined = const {}}) => recorder.begin(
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
        RecordedFile(id: '1', name: 'a.bin', size: 1, accepted: !declined.contains('1')),
        RecordedFile(id: '2', name: 'b.bin', size: 2, accepted: !declined.contains('2')),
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

    test('lists a declined file as not accepted', () async {
      begin('second', transferId: 'first', resumed: true, declined: {'2'});
      await recorder.restore(sessionId: 'second', fileId: '1', sha256: 'a' * 64);

      final last = statement(saved.last);
      expect([for (final f in last['files'] as List) (f as Map)['status']], ['done', 'notAccepted']);
      expect(last['result'], 'partial');
    });

    test('is written and countersigned when every remaining file was declined', () async {
      begin('second', transferId: 'first', resumed: true, declined: {'1', '2'});
      await recorder.settleIfReported('second');
      expect([for (final f in statement(saved.single)['files'] as List) (f as Map)['status']], ['notAccepted', 'notAccepted']);
      // Without waiting for results that will never come.
      expect(await recorder.onSenderStatement('second', '{}').timeout(const Duration(seconds: 2)), isNotNull);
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
