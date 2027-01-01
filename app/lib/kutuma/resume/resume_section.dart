// Added by Neulinc
import 'package:flutter/material.dart';
import 'package:localsend_app/config/theme.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/kutuma/flow/transfer_flow.dart';
import 'package:localsend_app/kutuma/receipts/receipt_text.dart';
import 'package:localsend_app/kutuma/resume/outgoing_store.dart';
import 'package:localsend_app/kutuma/resume/resume_provider.dart';
import 'package:localsend_app/kutuma/widgets/kutuma_page.dart';
import 'package:localsend_app/provider/animation_provider.dart';
import 'package:localsend_app/provider/network/nearby_devices_provider.dart';
import 'package:localsend_app/provider/network/send_provider.dart';
import 'package:localsend_isolates/rust/api/cancel.dart' as rust_cancel;
import 'package:localsend_isolates/rust/api/resume.dart' as rust;
import 'package:localsend_isolates/util/file_size_helper.dart';
import 'package:refena_flutter/refena_flutter.dart';

/// The transfers that broke off, at the top of History: to continue or to discard.
class ResumeSection extends StatefulWidget {
  const ResumeSection();

  @override
  State<ResumeSection> createState() => _ResumeSectionState();
}

class _ResumeSectionState extends State<ResumeSection> with Refena {
  List<rust.RsUnfinishedTransfer> _incoming = [];
  String? _busy;

  /// Set while the receiver is asked about changed files.
  bool _waiting = false;

  @override
  void initState() {
    super.initState();
    ensureRef((ref) async {
      await ref.notifier(outgoingProvider).load();
      await _loadIncoming();
    });
  }

  VoidCallback? _cancel;
  bool _cancelled = false;

  Future<String> _incomingDirectory() => ref.read(Provider((ref) => resumeDirectory(ref, 'in')));

  Future<void> _loadIncoming() async {
    if (!resumeSupported()) {
      return;
    }
    final incoming = await rust.listUnfinishedIncoming(dir: await _incomingDirectory());
    if (mounted) {
      setState(() => _incoming = incoming);
    }
  }

  Future<void> _resume(OutgoingTransfer transfer) async {
    final r = t.kutuma.resume;
    final messenger = ScaffoldMessenger.of(context);
    final device = ref.read(nearbyDevicesProvider).allDevices.values.where((d) => d.fingerprint == transfer.peerId && d.ip != null).firstOrNull;
    if (device == null) {
      messenger.showSnackBar(SnackBar(content: Text(r.deviceNotFound(name: visibleText(transfer.peerName)))));
      return;
    }
    setState(() => _busy = transfer.transferId);
    final cancelToken = rust_cancel.createCancellationToken();
    _cancel = () {
      _cancelled = true;
      cancelToken.cancel();
    };
    _cancelled = false;
    final problem = await ref
        .notifier(sendProvider)
        .resumeSession(
          transfer,
          device,
          onWaiting: () {
            if (mounted) {
              setState(() => _waiting = true);
            }
          },
          cancelToken: cancelToken,
        );
    if (mounted) {
      setState(() {
        _busy = null;
        _waiting = false;
      });
    }
    if (problem != null && !_cancelled) {
      messenger.showSnackBar(SnackBar(content: Text(problem)));
    }
  }

  Future<bool> _confirm(String question) async {
    final r = t.kutuma.resume;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(r.discard),
            content: Text(question),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: Text(t.general.cancel)),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(r.discard)),
            ],
          ),
        ) ==
        true;
  }

  @override
  Widget build(BuildContext context) {
    final r = t.kutuma.resume;
    // Rebuild when a session starts or ends.
    context.watch(sendProvider);
    final sending = context.ref.notifier(sendProvider);
    final outgoing = context.watch(outgoingProvider).where((transfer) => !sending.isSending(transfer.transferId)).toList();
    if (outgoing.isEmpty && _incoming.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KutumaSectionLabel(r.title),
        KutumaRowsCard(
          children: [
            for (final transfer in outgoing)
              _Row(
                title: r.sending(name: visibleText(transfer.peerName)),
                checking: _busy == transfer.transferId && !_waiting,
                detail: _busy == transfer.transferId && _waiting
                    ? r.waitingForAccept(name: visibleText(transfer.peerName))
                    : [
                        r.progressFiles(done: transfer.doneFiles, total: transfer.fileCount),
                        transfer.totalBytes.asReadableFileSize,
                      ].join(' · '),
                actions: [
                  if (_busy == transfer.transferId && _waiting) OutlinedButton(onPressed: _cancel, child: Text(t.general.cancel)),
                  FilledButton(onPressed: _busy == null ? () async => _resume(transfer) : null, child: Text(r.resume)),
                  OutlinedButton(
                    onPressed: () async {
                      if (await _confirm(r.discardOutgoing)) {
                        await ref.notifier(outgoingProvider).remove(transfer.transferId);
                      }
                    },
                    child: Text(r.discard),
                  ),
                ],
              ),
            for (final transfer in _incoming)
              _Row(
                title: r.receiving(name: visibleText(transfer.peerAlias)),
                detail: [
                  r.progressFiles(done: transfer.doneFiles, total: transfer.totalFiles),
                  r.progressBytes(
                    received: transfer.receivedBytes.toInt().asReadableFileSize,
                    total: transfer.totalBytes.toInt().asReadableFileSize,
                  ),
                ].join(' · '),
                actions: [
                  OutlinedButton(
                    onPressed: () async {
                      if (await _confirm(r.discardIncoming)) {
                        await rust.discardUnfinishedIncoming(dir: await _incomingDirectory(), transferId: transfer.transferId);
                        await _loadIncoming();
                      }
                    },
                    child: Text(r.discard),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  final String title;
  final String detail;
  final List<Widget> actions;

  /// The sources are being read: shown instead of [detail].
  final bool checking;

  const _Row({required this.title, required this.detail, required this.actions, this.checking = false});

  @override
  Widget build(BuildContext context) {
    final colors = KutumaColors.of(Theme.of(context).brightness);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                if (checking)
                  VerifyingLabel(animate: context.ref.watch(animationProvider))
                else
                  Text(detail, style: TextStyle(fontSize: 13, color: colors.mutedText)),
              ],
            ),
          ),
          for (final action in actions) ...[const SizedBox(width: 10), action],
        ],
      ),
    );
  }
}
