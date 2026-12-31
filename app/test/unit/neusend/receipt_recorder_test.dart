import 'dart:convert';

import 'package:localsend_app/neusend/receipts/receipt_model.dart';
import 'package:localsend_app/neusend/receipts/receipt_recorder.dart';
import 'package:test/test.dart';

/// The real signing and checking is tested in the Rust core; this one only marks who signed what.
class FakeSigner implements ReceiptSigner {
  int accepted = 0;
  bool reject = false;

  @override
  Future<String> sign(String statement) async => jsonEncode({'statement': statement});

  @override
  Future<void> accept({
    required String envelope,
    required String peerId,
    required String ownId,
    required bool peerIsSender,
    required String transferId,
  }) async {
    if (reject) {
      throw Exception('signature does not match');
    }
    accepted++;
  }
}

final ownId = 'A' * 64;
final peerId = 'B' * 64;

void main() {
  late FakeSigner signer;
  late List<StoredReceipt> saved;
  late ReceiptRecorder recorder;
  late int sends;

  setUp(() {
    signer = FakeSigner();
    saved = [];
    sends = 0;
    recorder = ReceiptRecorder(
      signer: () => signer,
      save: (receipt) async => saved.add(receipt),
      settleTimeout: const Duration(milliseconds: 100),
    );
  });

  void begin({required bool outgoing, bool encrypted = true, bool peerSupports = true}) => recorder.begin(
    sessionId: 's',
    outgoing: outgoing,
    ownId: ownId,
    ownName: 'Me',
    peerId: peerId,
    peerName: 'Peer',
    encrypted: encrypted,
    peerSupports: peerSupports,
    files: [
      RecordedFile(id: '1', name: 'a.txt', size: 1, accepted: true),
      RecordedFile(id: '2', name: 'b.txt', size: 2, accepted: false),
    ],
  );

  Future<void> finish({bool isFinal = true, bool fail = false}) => recorder.finishOutgoing(
    sessionId: 's',
    isFinal: isFinal,
    send: (envelope) async {
      sends++;
      if (fail) {
        throw Exception('offline');
      }
      return jsonEncode({'statement': 'peer'});
    },
  );

  Future<void> result({bool success = true}) => recorder.fileResult(sessionId: 's', fileId: '1', success: success, sha256: 'c' * 64);

  List<dynamic> statements() => saved.last.receipt!['statements'] as List;
  String? reason() => saved.last.receipt!['soloReason'] as String?;
  Map<String, dynamic> own() => jsonDecode((statements().first as Map)['statement'] as String) as Map<String, dynamic>;

  test('a sender exchanges statements once and keeps both', () async {
    begin(outgoing: true);
    await result();
    await finish();
    await finish();

    expect(sends, 1);
    expect(statements(), hasLength(2));
    expect(reason(), null);
    expect(own()['role'], 'sender');
    expect(own()['senderId'], ownId);
    expect(own()['receiverId'], peerId);
    expect((own()['files'] as List).map((f) => (f as Map)['status']), ['done', 'notAccepted']);
  });

  test('a peer without receipt support gets no call', () async {
    begin(outgoing: true, peerSupports: false);
    await result();
    await finish();

    expect(sends, 0);
    expect(statements(), hasLength(1));
    expect(reason(), SoloReason.peerUnsupported);
  });

  test('with encryption off nothing is sent or countersigned', () async {
    begin(outgoing: true, encrypted: false);
    await result();
    await finish();
    expect(sends, 0);
    expect(reason(), SoloReason.encryptionOff);

    begin(outgoing: false, encrypted: false);
    await result();
    expect(await recorder.onSenderStatement('s', '{"statement":"peer"}'), null);
    expect(signer.accepted, 0);
    expect(statements(), hasLength(1));
    expect(reason(), SoloReason.encryptionOff);
  });

  test('a failed or rejected exchange leaves this device only', () async {
    begin(outgoing: true);
    await result();
    await finish(fail: true);
    expect(statements(), hasLength(1));
    expect(reason(), SoloReason.exchangeFailed);

    signer.reject = true;
    begin(outgoing: true);
    await result();
    await finish();
    expect(statements(), hasLength(1));
    expect(reason(), SoloReason.exchangeFailed);
  });

  test('a sender waits for retries before exchanging', () async {
    begin(outgoing: true);
    await result(success: false);
    await finish(isFinal: false);
    expect(sends, 0);
    expect(own()['result'], 'partial');

    await result();
    await finish();
    expect(sends, 1);
    expect((own()['files'] as List).first, containsPair('status', 'done'));
  });

  test('a receiver records what it has and countersigns only once', () async {
    begin(outgoing: false);
    await result();
    expect(reason(), SoloReason.waitingForPeer);

    expect(await recorder.onSenderStatement('s', '{"statement":"peer"}'), isNotNull);
    expect(await recorder.onSenderStatement('s', '{"statement":"peer"}'), null);
    expect(statements(), hasLength(2));
    expect(reason(), null);
    expect(own()['role'], 'receiver');
    expect(own()['senderId'], peerId);
  });

  test('a receiver refuses a statement it cannot accept, and unknown sessions', () async {
    signer.reject = true;
    begin(outgoing: false);
    await result();
    expect(await recorder.onSenderStatement('s', '{"statement":"peer"}'), null);
    expect(await recorder.onSenderStatement('other', '{"statement":"peer"}'), null);
    expect(statements(), hasLength(1));
  });

  test('a cancelled transfer keeps what arrived', () async {
    begin(outgoing: false);
    await recorder.cancel('s');
    expect(own()['result'], 'cancelled');
    expect((own()['files'] as List).first, containsPair('status', 'notFinished'));
  });

  test('a decline has no receipt', () async {
    await recorder.declined(peerName: 'Peer', fileCount: 2);
    expect(saved.single.declined, true);
    expect(saved.single.receipt, null);
  });

  test('times carry their offset', () {
    expect(isoWithOffset(DateTime.now()), matches(RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d\d:\d\d$')));
  });
}
