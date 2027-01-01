// Added by Neulinc
import 'dart:collection';

import 'package:localsend_isolates/model/file_status.dart';
import 'package:localsend_isolates/model/session_status.dart';

/// What the line between the two devices shows.
enum FlowPhase {
  /// Nothing has moved yet.
  idle,
  moving,

  /// Bytes stopped arriving while the transfer is still on.
  stalled,

  /// A file is being checked and nothing else is moving.
  verifying,
  done,

  /// Ended without everything: canceled, failed or broken off.
  broken,
}

/// Decides the phase and the current speed from the byte count over time.
class FlowTracker {
  /// Without a byte for this long, the transfer counts as stalled.
  static const stallAfter = Duration(seconds: 2);

  /// Shorter pauses between files are not worth announcing.
  static const verifyAfter = Duration(milliseconds: 300);

  static const _window = Duration(seconds: 3);

  final _samples = Queue<(DateTime, int)>();
  int? _bytes;
  DateTime? _started;
  DateTime? _moved;

  void update(int bytes, DateTime now) {
    _started ??= now;
    final previous = _bytes;
    _bytes = bytes;
    if (previous == null || bytes < previous) {
      // The first value may be what an earlier attempt already sent: not movement.
      _samples
        ..clear()
        ..add((now, bytes));
    } else if (bytes > previous) {
      if (!_movedWithin(stallAfter, now)) {
        _samples
          ..clear()
          ..add((_moved == null ? _started! : now, previous));
      }
      _moved = now;
      _samples.add((now, bytes));
    }
    while (_samples.length > 2 && now.difference(_samples.elementAt(1).$1) >= _window) {
      _samples.removeFirst();
    }
  }

  bool _movedWithin(Duration duration, DateTime now) => _moved != null && now.difference(_moved!) < duration;

  FlowPhase phase({required SessionStatus status, required bool checking, required DateTime now}) {
    switch (status) {
      case SessionStatus.finished:
        return FlowPhase.done;
      case SessionStatus.sending:
        if (checking && !_movedWithin(verifyAfter, now)) {
          return FlowPhase.verifying;
        }
        if (_movedWithin(stallAfter, now)) {
          return FlowPhase.moving;
        }
        final since = _moved ?? _started;
        return since != null && now.difference(since) >= stallAfter ? FlowPhase.stalled : FlowPhase.idle;
      case SessionStatus.waiting:
        return FlowPhase.idle;
      default:
        return FlowPhase.broken;
    }
  }

  /// Bytes per second over the last few seconds; `null` while there is too little to tell.
  int? speed(DateTime now) {
    if (_samples.length < 2 || !_movedWithin(stallAfter, now)) {
      return null;
    }
    final millis = _samples.last.$1.difference(_samples.first.$1).inMilliseconds;
    return millis < 200 ? null : (_samples.last.$2 - _samples.first.$2) * 1000 ~/ millis;
  }
}

/// Whether the files being transferred are all being checked rather than moved: every byte of them is there, or, for a
/// file that resumes, none has moved again yet.
bool isChecking(Iterable<({FileStatus status, double progress, bool resumed})> files) {
  final active = files.where((file) => file.status == FileStatus.sending);
  return active.isNotEmpty && active.every((file) => file.progress >= 1 || (file.resumed && file.progress == 0));
}
