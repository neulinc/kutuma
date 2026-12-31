import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:localsend_app/config/theme.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/model/persistence/receive_history_entry.dart';
import 'package:localsend_app/neusend/receipts/receipt_export.dart';
import 'package:localsend_app/neusend/receipts/receipt_model.dart';
import 'package:localsend_app/neusend/receipts/receipt_page.dart';
import 'package:localsend_app/neusend/receipts/receipt_store.dart';
import 'package:localsend_app/neusend/receipts/receipt_text.dart';
import 'package:localsend_app/neusend/widgets/neusend_page.dart';
import 'package:localsend_app/util/system_date_time_formatter.dart';
import 'package:localsend_isolates/util/file_size_helper.dart';
import 'package:refena_flutter/refena_flutter.dart';

const _maxReceiptFileBytes = 10 * 1024 * 1024;

/// The History actions for receipts.
List<Widget> receiptActions(BuildContext context, {required List<StoredReceipt> receipts, required List<ReceiveHistoryEntry> others}) {
  final r = t.neusend.receipts;
  return [
    OutlinedButton(
      onPressed: () async => _checkFile(context),
      child: Text(r.checkFile),
    ),
    OutlinedButton(
      onPressed: receipts.isEmpty && others.isEmpty
          ? null
          : () async {
              final messenger = ScaffoldMessenger.of(context);
              try {
                if (await saveBytes(fileName: 'NeuSend history.csv', bytes: csvBytes(historyRows(receipts, others)))) {
                  messenger.showSnackBar(SnackBar(content: Text(r.saved)));
                }
              } catch (e) {
                messenger.showSnackBar(SnackBar(content: Text('${r.saveFailed} $e')));
              }
            },
      child: Text(r.exportCsv),
    ),
    OutlinedButton(
      onPressed: receipts.isEmpty
          ? null
          : () async {
              final store = context.ref.notifier(receiptStoreProvider);
              final confirmed = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: Text(r.deleteAll),
                  content: Text(r.deleteAllConfirm),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(context, false), child: Text(t.general.cancel)),
                    FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(r.deleteAll)),
                  ],
                ),
              );
              if (confirmed == true) {
                await store.deleteAll();
              }
            },
      child: Text(r.deleteAll),
    ),
  ];
}

Future<void> _checkFile(BuildContext context) async {
  final picked = await FilePicker.pickFiles(type: FileType.any);
  final filePath = picked?.files.single.path;
  if (filePath == null || !context.mounted) {
    return;
  }
  try {
    final file = File(filePath);
    if (await file.length() > _maxReceiptFileBytes) {
      throw const FormatException('Too large');
    }
    final content = await file.readAsString();
    final verdict = await checkReceiptFile(content);
    if (context.mounted) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ReceiptPage(stored: null, receiptJson: content, verdict: verdict),
        ),
      );
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t.neusend.receipts.invalidFile)));
    }
  }
}

/// The receipts grouped by day.
class ReceiptList extends StatelessWidget {
  final List<StoredReceipt> receipts;

  const ReceiptList({required this.receipts});

  @override
  Widget build(BuildContext context) {
    final groups = <DateTime, List<StoredReceipt>>{};
    for (final receipt in receipts) {
      final local = receipt.time.toLocal();
      groups.putIfAbsent(DateTime(local.year, local.month, local.day), () => []).add(receipt);
    }
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = DateTime(now.year, now.month, now.day - 1);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final MapEntry(key: day, value: entries) in groups.entries) ...[
          NeuSendSectionLabel(
            day == today
                ? t.neusend.receipts.today
                : day == yesterday
                ? t.neusend.receipts.yesterday
                : MaterialLocalizations.of(context).formatMediumDate(day),
          ),
          NeuSendRowsCard(children: [for (final entry in entries) _ReceiptRow(entry)]),
        ],
      ],
    );
  }
}

class _ReceiptRow extends StatelessWidget {
  final StoredReceipt receipt;

  const _ReceiptRow(this.receipt);

  @override
  Widget build(BuildContext context) {
    final colors = NeuSendColors.of(Theme.of(context).brightness);
    final r = t.neusend.receipts;
    final name = visibleText(receipt.peerName);
    final verdict = receipt.verdict;
    final count = receipt.fileCount;
    final title = receipt.declined
        ? r.declined(name: name)
        : receipt.outgoing
        ? (count == 1 ? r.sentOne(name: name) : r.sentMany(count: count, name: name))
        : (count == 1 ? r.receivedOne(name: name) : r.receivedMany(count: count, name: name));
    final detail = [
      SystemDateTimeFormatter.dateTime(context, receipt.time.toLocal()),
      if (receipt.declined) r.declinedDetail,
      if (verdict != null) verdict.totalSize.asReadableFileSize,
      if (verdict != null) listState(verdict),
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(detail, style: TextStyle(fontSize: 13, color: colors.mutedText)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (receipt.declined)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: colors.badge, borderRadius: BorderRadius.circular(6)),
              child: Text(r.notSent, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
            )
          else if (verdict != null)
            OutlinedButton(
              onPressed: () async => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ReceiptPage(stored: receipt, receiptJson: receipt.receiptJson, verdict: verdict),
                ),
              ),
              child: Text(r.viewReceipt),
            ),
        ],
      ),
    );
  }
}
