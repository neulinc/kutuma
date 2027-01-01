// Added by Neulinc
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:localsend_app/kutuma/update/transfer_running.dart';
import 'package:localsend_app/kutuma/update/update_backend.dart';
import 'package:localsend_app/kutuma/update/update_log.dart';
import 'package:localsend_app/provider/network/send_provider.dart';
import 'package:localsend_app/provider/network/server/server_provider.dart';
import 'package:logging/logging.dart';
import 'package:refena_flutter/refena_flutter.dart' show Provider;

final _logger = Logger('Update');

/// Kept outside of the widget, so that a download goes on when the window layout changes.
final updateControllerProvider = Provider(
  (ref) {
    final file = updateLogFile();
    return UpdateController(
      GitHubUpdateBackend(),
      isBusy: () => isTransferRunning(ref.read(sendProvider), ref.read(serverProvider)),
      log: file == null ? null : (message) => writeUpdateLog(file, '$message (${describeConnection()})'),
    );
  },
);

sealed class UpdateState {
  const UpdateState();
}

class UpdateIdle extends UpdateState {
  const UpdateIdle();
}

class UpdateChecking extends UpdateState {
  const UpdateChecking();
}

class UpdateUpToDate extends UpdateState {
  const UpdateUpToDate();
}

class UpdateCheckFailed extends UpdateState {
  const UpdateCheckFailed();
}

class UpdateAvailable extends UpdateState {
  final UpdateRelease release;

  const UpdateAvailable(this.release);
}

class UpdateDownloading extends UpdateState {
  /// 0 to 100.
  final int percent;

  const UpdateDownloading(this.percent);
}

class UpdateDownloadFailed extends UpdateState {
  final UpdateRelease release;

  const UpdateDownloadFailed(this.release);
}

class UpdateReady extends UpdateState {
  final UpdateRelease release;
  final File installer;

  const UpdateReady(this.release, this.installer);
}

class UpdateInstallFailed extends UpdateState {
  final UpdateRelease release;
  final File installer;

  const UpdateInstallFailed(this.release, this.installer);
}

class UpdateController extends ChangeNotifier {
  final UpdateBackend backend;
  final Duration upToDateDuration;

  /// Whether a transfer is running, which installing would cut off.
  final bool Function() isBusy;

  /// Keeps what happened, and why something failed, where it can be read later.
  final void Function(String message)? log;

  UpdateController(this.backend, {required this.isBusy, this.log, this.upToDateDuration = const Duration(seconds: 4)});

  UpdateState _state = const UpdateIdle();
  UpdateState get state => _state;

  Timer? _timer;
  bool _installing = false;

  void _set(UpdateState state) {
    _timer?.cancel();
    _state = state;
    notifyListeners();
  }

  Future<void> check(String currentVersion) async {
    if (_state is! UpdateIdle && _state is! UpdateCheckFailed && _state is! UpdateUpToDate) {
      return;
    }
    _set(const UpdateChecking());
    try {
      final release = await backend.check(currentVersion);
      log?.call('Checked from $currentVersion: ${release == null ? 'up to date' : '${release.version} is available'}');
      if (release != null) {
        _set(UpdateAvailable(release));
        return;
      }
      _set(const UpdateUpToDate());
      _timer = Timer(upToDateDuration, () => _set(const UpdateIdle()));
    } catch (e, st) {
      _logger.warning('Update check failed', e, st);
      log?.call('Update check from $currentVersion failed: $e');
      _set(const UpdateCheckFailed());
    }
  }

  Future<void> download(UpdateRelease release) async {
    if (_state is UpdateDownloading) {
      return;
    }
    _set(const UpdateDownloading(0));
    try {
      final installer = await backend.download(release, (progress) {
        final percent = (progress * 100).floor().clamp(0, 100);
        final state = _state;
        if (state is UpdateDownloading && state.percent != percent) {
          _set(UpdateDownloading(percent));
        }
      });
      _set(UpdateReady(release, installer));
    } catch (e, st) {
      _logger.warning('Update download failed', e, st);
      log?.call('Download of ${release.version} failed: $e');
      _set(UpdateDownloadFailed(release));
    }
  }

  Future<void> install(UpdateRelease release, File installer) async {
    if (_installing || isBusy()) {
      return;
    }
    _installing = true;
    try {
      await backend.install(release, installer, isBusy: isBusy);
    } on UpdateBusyException {
      // Stays as it is; the line is disabled until the transfer is done.
    } on UpdateVerificationException catch (e, st) {
      _logger.warning('The installer changed after it was downloaded', e, st);
      log?.call('Installer of ${release.version} no longer verifies: $e');
      _set(UpdateDownloadFailed(release));
    } catch (e, st) {
      _logger.warning('The installer could not be started', e, st);
      log?.call('Installer of ${release.version} could not be started: $e');
      _set(UpdateInstallFailed(release, installer));
    } finally {
      _installing = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
