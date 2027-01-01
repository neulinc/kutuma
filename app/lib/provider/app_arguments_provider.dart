import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:localsend_app/pages/home_page.dart';
import 'package:localsend_app/pages/home_page_controller.dart';
import 'package:localsend_app/provider/network/send_provider.dart';
import 'package:localsend_app/provider/network/server/server_provider.dart';
import 'package:localsend_app/provider/selection/selected_sending_files_provider.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_app/widget/dialogs/loading_dialog.dart';
import 'package:localsend_isolates/model/session_status.dart';
import 'package:refena_flutter/addons.dart';
import 'package:refena_flutter/refena_flutter.dart';

/// Contains the arguments with which the app was started.
final appArgumentsProvider = Provider(
  (ref) => <String>[],
  debugLabel: 'appArgumentsProvider',
);

class HandleAppStartArgumentsAction extends AsyncGlobalAction {
  final List<String> args;

  HandleAppStartArgumentsAction({required this.args});

  @override
  Future<void> reduce() async {
    if (args.isEmpty) {
      return;
    }

    // Kutuma: a file handed over by another app has to be visible on the Send tab. Done before it is added, because
    // closing a finished send can clear the selection.
    if (checkPlatformIsDesktop() && args.any(isExistingPath)) {
      _leaveFinishedPages();
    }

    DialogRoute<void>? progress;
    final timer = Timer(const Duration(milliseconds: 300), () {
      final navigator = ref.read(navigationProvider).key.currentState;
      if (navigator != null) {
        final route = DialogRoute<void>(context: navigator.context, builder: (_) => const LoadingDialog(), barrierDismissible: false);
        progress = route;
        unawaited(navigator.push(route));
      }
    });
    try {
      final filesAdded = await ref.redux(selectedSendingFilesProvider).dispatchAsyncTakeResult(LoadSelectionFromArgsAction(args));
      if (filesAdded) {
        ref.redux(homePageControllerProvider).dispatch(ChangeTabAction(HomeTab.send));
      }
    } finally {
      timer.cancel();
      final route = progress;
      if (route != null && route.isActive) {
        route.navigator!.removeRoute(route);
      }
    }
  }

  /// Closes what is on top of the tabs, unless a transfer is running or waiting for an answer.
  void _leaveFinishedPages() {
    final receive = ref.read(serverProvider)?.session;
    final sends = ref.read(sendProvider).values.toList();
    if (isTransferOnScreen(receive?.status, sends.map((s) => (status: s.status, background: s.background)))) {
      return;
    }

    if (receive != null) {
      ref.notifier(serverProvider).closeSession();
    }
    for (final session in sends) {
      // A send that runs in the background has no page and carries on.
      if (!_active.contains(session.status)) {
        ref.notifier(sendProvider).closeSession(session.sessionId);
      }
    }
    ref.read(navigationProvider).key.currentState?.popUntil((route) => route.isFirst);
  }
}

const _active = {SessionStatus.waiting, SessionStatus.sending};

/// Whether an argument of the app start names a file or folder, as opposed to a flag.
bool isExistingPath(String arg) => !arg.startsWith('-') && FileSystemEntity.typeSync(arg) != FileSystemEntityType.notFound;

/// Whether a transfer page is open that must not be closed: something is being received or asked about, or a send
/// that is not in the background is waiting or running.
bool isTransferOnScreen(SessionStatus? receiving, Iterable<({SessionStatus status, bool background})> sends) =>
    (receiving != null && _active.contains(receiving)) || sends.any((send) => !send.background && _active.contains(send.status));
