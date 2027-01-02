import 'dart:convert';

import 'package:localsend_app/kutuma/receipts/receipt_model.dart';
import 'package:localsend_app/kutuma/receipts/receipt_recorder.dart';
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

  group('Windows account names', () {
    String? mine;
    late List<String> wire;

    setUp(() {
      mine = null;
      wire = [];
      recorder = ReceiptRecorder(
        signer: () => signer,
        save: (receipt) async => saved.add(receipt),
        settleTimeout: const Duration(milliseconds: 100),
        account: () async => mine,
      );
    });

    void start({required bool outgoing, bool peerAccounts = true, String? peerAccount, bool encrypted = true}) => recorder.begin(
      sessionId: 's',
      outgoing: outgoing,
      ownId: ownId,
      ownName: 'Me',
      peerId: peerId,
      peerName: 'Peer',
      encrypted: encrypted,
      peerSupports: true,
      peerAccounts: peerAccounts,
      peerAccount: peerAccount,
      files: [RecordedFile(id: '1', name: 'a.txt', size: 1, accepted: true)],
    );

    final peerStatement = jsonEncode({'statement': 'peer'});
    Map<String, dynamic> peerNote({String? sender, String? receiver}) => {'for': peerStatement, 'sender': sender, 'receiver': receiver};

    Future<void> send({Map<String, dynamic>? answerNote}) => recorder.finishOutgoing(
      sessionId: 's',
      isFinal: true,
      send: (message) async {
        wire.add(message);
        return jsonEncode({'statement': 'peer', 'accountNote': ?answerNote});
      },
    );

    List<Map<String, dynamic>> notes() {
      final packed = reason()!;
      expect(packed, startsWith('kutuma-accounts:'));
      return ((jsonDecode(packed.substring('kutuma-accounts:'.length)) as Map)['notes'] as List).cast();
    }

    Map<String, dynamic>? sentNote() => (jsonDecode(wire.single) as Map<String, dynamic>)['accountNote'] as Map<String, dynamic>?;

    test('with the setting off and none from the other side, nothing changes', () async {
      start(outgoing: true);
      await result();
      await send();

      expect(sentNote(), null);
      expect(reason(), null);
      expect(statements(), hasLength(2));
    });

    test('a sender covers both names and keeps both notes', () async {
      mine = r'PC1\ann';
      start(outgoing: true, peerAccount: r'CORP\bo');
      await result();
      await send(
        answerNote: peerNote(sender: r'PC1\ann', receiver: r'CORP\bo'),
      );

      expect((sentNote()!['sender'], sentNote()!['receiver']), (r'PC1\ann', r'CORP\bo'));
      expect(notes(), hasLength(2));
      // The statements themselves are as older versions know them.
      expect(statements().every((s) => (s as Map).keys.single == 'statement'), true);
    });

    test('an older receiver is sent no note, and the sender keeps its own', () async {
      mine = r'PC1\ann';
      start(outgoing: true, peerAccounts: false);
      await result();
      await send();

      expect(sentNote(), null);
      expect(notes().single['sender'], r'PC1\ann');
    });

    test('a receiver answers a note with its own', () async {
      mine = r'CORP\bo';
      start(outgoing: false);
      await result();
      final answer = await recorder.onSenderStatement('s', jsonEncode({'statement': 'peer', 'accountNote': peerNote(sender: r'PC1\ann')}));

      final note = (jsonDecode(answer!) as Map<String, dynamic>)['accountNote'] as Map<String, dynamic>;
      expect((note['sender'], note['receiver']), (r'PC1\ann', r'CORP\bo'));
      expect(notes(), hasLength(2));
    });

    test('an older sender gets a plain answer, which it can read', () async {
      mine = r'CORP\bo';
      start(outgoing: false);
      await result();
      final answer = await recorder.onSenderStatement('s', peerStatement);

      expect((jsonDecode(answer!) as Map).keys, ['statement']);
      expect(notes().single['receiver'], r'CORP\bo');
    });

    test('a note that does not check out is dropped', () async {
      start(outgoing: false);
      await result();
      await recorder.onSenderStatement(
        's',
        jsonEncode({
          'statement': 'peer',
          'accountNote': {'for': 'something else', 'sender': 'X'},
        }),
      );

      expect(reason(), null);
      expect(statements(), hasLength(2));
    });

    test('with encryption off the name is recorded but not sent', () async {
      mine = r'PC1\ann';
      start(outgoing: true, encrypted: false);
      await result();
      await send();

      expect(wire, isEmpty);
      expect(notes().single['sender'], r'PC1\ann');
    });
  });

  test('times carry their offset', () {
    expect(isoWithOffset(DateTime.now()), matches(RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d\d:\d\d$')));
  });
}
