// Added by Neulinc
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/kutuma/receipts/receipt_text.dart';
import 'package:localsend_isolates/util/file_size_helper.dart';
import 'package:routerino/routerino.dart';

/// A file of a resumed transfer that is no longer what was accepted.
class ChangedFile {
  final String id;
  final String name;
  final int oldSize;
  final int size;

  const ChangedFile({required this.id, required this.name, required this.oldSize, required this.size});
}

String changedSizeText(int oldSize, int size) {
  final r = t.kutuma.resume;
  if (oldSize == size) {
    return r.changedContent(size: size.asReadableFileSize);
  }
  var old = oldSize.asReadableFileSize;
  var current = size.asReadableFileSize;
  // A small change disappears in the rounding.
  if (old == current) {
    old = '$oldSize B';
    current = '$size B';
  }
  return r.changedSizes(old: old, current: current);
}

/// Asks the receiving user to accept changed files again.
class ChangedFilesQuestion {
  String? _sessionId;
  void Function()? _dismiss;

  /// The IDs of the accepted files, or `null` if the question was withdrawn by [abort].
  Future<Set<String>?> ask({required String sessionId, required String sender, required List<ChangedFile> files}) async {
    final answer = Completer<Set<String>?>();
    final navigator = Navigator.of(Routerino.context, rootNavigator: true);
    Route<Set<String>>? route;
    _sessionId = sessionId;
    _dismiss = () {
      answer.complete(null);
      if (route case final open? when open.isActive) {
        navigator.removeRoute(open);
      }
    };

    // Only the buttons answer: a dialog closed by something else is shown again.
    unawaited(() async {
      while (!answer.isCompleted && navigator.mounted) {
        route = DialogRoute<Set<String>>(
          // The navigator outlives the question.
          // ignore: use_build_context_synchronously
          context: navigator.context,
          barrierDismissible: false,
          builder: (context) => ChangedFilesDialog(sender: sender, files: files),
        );
        final result = await navigator.push(route!);
        if (result != null && !answer.isCompleted) {
          answer.complete(result);
        }
      }
    }());

    try {
      return await answer.future;
    } finally {
      if (_sessionId == sessionId) {
        _sessionId = null;
        _dismiss = null;
      }
    }
  }

  /// The sender gave up. Returns whether a question of this session was open.
  bool abort(String sessionId) {
    if (_sessionId != sessionId) {
      return false;
    }
    _sessionId = null;
    _dismiss?.call();
    _dismiss = null;
    return true;
  }
}

/// Pops with the IDs of the accepted files.
class ChangedFilesDialog extends StatefulWidget {
  final String sender;
  final List<ChangedFile> files;

  const ChangedFilesDialog({required this.sender, required this.files});

  @override
  State<ChangedFilesDialog> createState() => _ChangedFilesDialogState();
}

class _ChangedFilesDialogState extends State<ChangedFilesDialog> {
  late final Set<String> _selected = {for (final file in widget.files) file.id};

  @override
  Widget build(BuildContext context) {
    final r = t.kutuma.resume;
    final several = widget.files.length > 1;
    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(r.changedTitle),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(r.changedQuestion(name: visibleText(widget.sender))),
                const SizedBox(height: 10),
                for (final file in widget.files)
                  if (several)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(visibleText(file.name)),
                      subtitle: Text(changedSizeText(file.oldSize, file.size)),
                      value: _selected.contains(file.id),
                      onChanged: (value) => setState(() => value == true ? _selected.add(file.id) : _selected.remove(file.id)),
                    )
                  else
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(visibleText(file.name)),
                      subtitle: Text(changedSizeText(file.oldSize, file.size)),
                    ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, <String>{}), child: Text(r.declineChanged)),
          FilledButton(onPressed: () => Navigator.pop(context, {..._selected}), child: Text(r.acceptChanged)),
        ],
      ),
    );
  }
}
