// Added by Neulinc
import 'package:flutter_test/flutter_test.dart';
import 'package:localsend_app/kutuma/update/transfer_running.dart';
import 'package:localsend_app/model/state/send/send_session_state.dart';
import 'package:localsend_app/model/state/server/receive_session_state.dart';
import 'package:localsend_app/model/state/server/server_state.dart';
import 'package:localsend_app/model/state/server/web_share_state.dart';
import 'package:localsend_isolates/model/session_status.dart';

class _Send extends Fake implements SendSessionState {
  @override
  final SessionStatus status;
  _Send(this.status);
}

class _Receive extends Fake implements ReceiveSessionState {
  @override
  final SessionStatus status;
  _Receive(this.status);
}

void main() {
  Map<String, SendSessionState> sending(SessionStatus status) => {'1': _Send(status)};

  ServerState server({SessionStatus? receiving, WebShareState? web}) =>
      ServerState(alias: 'PC', port: 53317, https: true, session: receiving == null ? null : _Receive(receiving), web: web);

  test('is running while sending or receiving, or waiting to', () {
    for (final status in [SessionStatus.waiting, SessionStatus.sending]) {
      expect(isTransferRunning(sending(status), null), true);
      expect(isTransferRunning({}, server(receiving: status)), true);
    }
  });

  test('is running while a link is shared', () {
    expect(isTransferRunning({}, server(web: const WebShareUpload(pin: null))), true);
  });

  test('is not running when idle or when sessions are over', () {
    const running = {SessionStatus.waiting, SessionStatus.sending};
    expect(isTransferRunning({}, null), false);
    expect(isTransferRunning({}, server()), false);
    for (final status in SessionStatus.values.where((s) => !running.contains(s))) {
      expect(isTransferRunning(sending(status), server(receiving: status)), false, reason: status.name);
    }
  });
}
