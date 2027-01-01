// Added by Neulinc
import 'package:flutter/material.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/kutuma/receipts/receipt_text.dart';
import 'package:routerino/routerino.dart';

String restartReasonText(String reason) {
  final r = t.kutuma.resume;
  return switch (reason) {
    'sourceChanged' => r.sourceChanged,
    'partialAltered' => r.partialAltered,
    'partialMissing' => r.partialMissing,
    'sourceMissing' => r.sourceMissing,
    'declined' => r.declined,
    _ => reason,
  };
}

/// Says which files start again from their first byte, and why.
void showRestartNotice(List<(String, String)> restarts) {
  if (restarts.isEmpty) {
    return;
  }
  // ignore: discarded_futures
  showDialog<void>(
    context: Routerino.context,
    builder: (context) => AlertDialog(
      title: Text(t.kutuma.resume.restartTitle),
      content: SingleChildScrollView(
        child: Text([for (final (name, reason) in restarts) '${visibleText(name)}: ${restartReasonText(reason)}'].join('\n\n')),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(t.general.close))],
    ),
  );
}
