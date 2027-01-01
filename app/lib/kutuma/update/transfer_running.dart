// Added by Neulinc
import 'package:localsend_app/model/state/send/send_session_state.dart';
import 'package:localsend_app/model/state/server/server_state.dart';
import 'package:localsend_isolates/model/session_status.dart';

/// Whether quitting now would cut off a transfer.
bool isTransferRunning(Map<String, SendSessionState> sends, ServerState? server) {
  // Waiting: the request is being prepared, or waits for an answer.
  bool isRunning(SessionStatus? status) => status == SessionStatus.waiting || status == SessionStatus.sending;

  // A shared link serves a browser, whose downloads and uploads have no session status. Count it while it is open.
  return sends.values.any((s) => isRunning(s.status)) || isRunning(server?.session?.status) || server?.web != null;
}
