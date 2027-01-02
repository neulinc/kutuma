import 'dart:io';

import 'package:flutter/material.dart';
import 'package:localsend_app/config/theme.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/kutuma/receipts/receipt_export.dart';
import 'package:localsend_app/kutuma/receipts/receipt_model.dart';
import 'package:localsend_app/kutuma/receipts/receipt_store.dart';
import 'package:localsend_app/kutuma/receipts/receipt_text.dart';
import 'package:localsend_app/kutuma/widgets/kutuma_page.dart';
import 'package:localsend_app/provider/favorites_provider.dart';
import 'package:localsend_app/provider/security_provider.dart';
import 'package:localsend_app/util/native/open_file.dart';
import 'package:localsend_app/util/native/open_folder.dart';
import 'package:localsend_isolates/model/file_type.dart';
import 'package:localsend_isolates/util/file_size_helper.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as path;
import 'package:refena_flutter/refena_flutter.dart';

/// One receipt: either stored on this PC, or an opened `.kutumareceipt` file.
class ReceiptPage extends StatelessWidget {
  /// `null` when the receipt was opened from a file.
  final StoredReceipt? stored;
  final String receiptJson;
  final ReceiptVerdict verdict;

  const ReceiptPage({required this.stored, required this.receiptJson, required this.verdict});

  @override
  Widget build(BuildContext context) {
    final colors = KutumaColors.of(Theme.of(context).brightness);
    final muted = TextStyle(color: colors.mutedText);
    final ownId = context.watch(securityProvider).certificateHash;
    final pairedIds = context.watch(favoritesProvider).map((f) => f.fingerprint);
    final r = t.kutuma.receipts;

    String device(String name, String id) {
      final recognition = recognize(id, ownId: ownId, pairedIds: pairedIds);
      return '${visibleText(name)} · ${r.deviceId(id: shortId(id))} · ${recognition.label}';
    }

    final from = device(verdict.senderName, verdict.senderId);
    final to = device(verdict.receiverName, verdict.receiverId);
    final details = [
      (r.sentAt, receiptTime(verdict.startedAt)),
      (r.from, [from, ?accountLine(verdict.senderAccounts)].join('\n')),
      (r.to, [to, ?accountLine(verdict.receiverAccounts)].join('\n')),
      (r.acceptedBy, acceptedByText(verdict)),
      (r.result, resultSummary(verdict)),
    ];

    Future<void> guarded(Future<bool> Function() save) async {
      final messenger = ScaffoldMessenger.of(context);
      try {
        if (await save()) {
          messenger.showSnackBar(SnackBar(content: Text(r.saved)));
        }
      } catch (e) {
        messenger.showSnackBar(SnackBar(content: Text('${r.saveFailed} $e')));
      }
    }

    return Scaffold(
      appBar: AppBar(title: Text(r.title)),
      body: KutumaPage(
        children: [
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: SelectionArea(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (label, value) in details)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(width: 110, child: Text(label, style: muted)),
                            Expanded(child: Text(value)),
                          ],
                        ),
                      ),
                    const SizedBox(height: 12),
                    for (final file in verdict.files) ...[
                      const Divider(height: 17),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(visibleText(file.name), style: const TextStyle(fontWeight: FontWeight.w600)),
                                Text('${file.size.asReadableFileSize} · ${fileCheck(file)}', style: muted),
                                if (file.mismatch)
                                  Text(
                                    '${shortHash(file.sentSha256)} → ${shortHash(file.writtenSha256)}',
                                    style: const TextStyle(fontFamily: 'Consolas', fontSize: 13),
                                  )
                                else
                                  Text(
                                    shortHash(file.writtenSha256 ?? file.sentSha256),
                                    style: const TextStyle(fontFamily: 'Consolas', fontSize: 13),
                                  ),
                              ],
                            ),
                          ),
                          if (stored?.paths[file.id] case final String savedPath) ...[
                            IconButton(
                              tooltip: t.receiveHistoryPage.entryActions.open,
                              icon: const Icon(Icons.open_in_new, size: 20),
                              onPressed: () async {
                                final mimeType = lookupMimeType(savedPath) ?? '';
                                final type = mimeType.startsWith('image/')
                                    ? FileType.image
                                    : mimeType.startsWith('video/')
                                    ? FileType.video
                                    : FileType.other;
                                await openFile(context, type, savedPath);
                              },
                            ),
                            IconButton(
                              tooltip: t.receiveHistoryPage.entryActions.showInFolder,
                              icon: const Icon(Icons.folder_open, size: 20),
                              onPressed: () async => openFolder(folderPath: File(savedPath).parent.path, fileName: path.basename(savedPath)),
                            ),
                          ],
                        ],
                      ),
                    ],
                    const SizedBox(height: 18),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(color: colors.badge, borderRadius: BorderRadius.circular(10)),
                      child: Text(signatureSummary(verdict, own: stored != null)),
                    ),
                    if (verdict.accountNoteInvalid) ...[
                      const SizedBox(height: 8),
                      Text(r.accountNoteInvalid),
                    ],
                    const SizedBox(height: 14),
                    Text(r.disclaimer, style: muted.copyWith(fontSize: 12)),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              if (canExportPdf)
                FilledButton(
                  onPressed: () => guarded(
                    () => exportReceipt(stored: stored, receiptJson: receiptJson, verdict: verdict, fromLabel: from, toLabel: to),
                  ),
                  child: Text(r.exportPdf),
                ),
              if (stored case final StoredReceipt own)
                OutlinedButton(
                  onPressed: () async {
                    final navigator = Navigator.of(context);
                    await context.ref.notifier(receiptStoreProvider).delete(own.id);
                    navigator.pop();
                  },
                  child: Text(r.delete),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
