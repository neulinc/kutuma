import 'package:flutter/material.dart';
import 'package:localsend_app/config/theme.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/widget/custom_progress_bar.dart';
import 'package:localsend_app/widget/dialogs/favorite_edit_dialog.dart';
import 'package:localsend_app/widget/tv_focus_ring.dart';
import 'package:localsend_isolates/model/device.dart';

/// A nearby device on the Send page.
///
/// Tapping the row sends to the device. The button does the same for a paired (favorite) device,
/// and adds the favorite for a device that is not paired yet.
class NeuSendDeviceRow extends StatelessWidget {
  final Device device;
  final bool isFavorite;

  /// Whether the button is the primary one.
  final bool isPrimary;

  /// If not null, this name is used instead of [Device.alias].
  /// This is the case when the device is marked as favorite.
  final String? nameOverride;

  /// Whether a transfer to this device is open, then the button opens it.
  final bool hasSession;
  final String? info;
  final double? progress;
  final VoidCallback onTap;
  final VoidCallback onDetailsTap;

  const NeuSendDeviceRow({
    required this.device,
    required this.isFavorite,
    required this.isPrimary,
    this.nameOverride,
    this.hasSession = false,
    this.info,
    this.progress,
    required this.onTap,
    required this.onDetailsTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = NeuSendColors.of(Theme.of(context).brightness);
    final muted = TextStyle(fontSize: 13, color: colors.mutedText);
    // A device without fingerprint can not be saved as favorite.
    final canPair = !isFavorite && !hasSession && device.fingerprint.isNotEmpty;

    final Widget button;
    if (canPair) {
      button = OutlinedButton(
        onPressed: () async {
          await showDialog(
            context: context,
            builder: (_) => FavoriteEditDialog(prefilledDevice: device),
          );
        },
        child: Text(t.neusend.pair),
      );
    } else if (isPrimary && !hasSession) {
      button = FilledButton(onPressed: onTap, child: Text(t.sendTab.title));
    } else {
      button = OutlinedButton(onPressed: onTap, child: Text(hasSession ? t.general.open : t.sendTab.title));
    }

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        child: TvFocusRing(
          shape: const RoundedRectangleBorder(),
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 12, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        nameOverride ?? device.alias,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      if (info != null)
                        Text(info!, style: muted)
                      else if (progress != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: CustomProgressBar(progress: progress!),
                        )
                      else
                        Text(
                          [
                            device.deviceModel ?? device.deviceType.name,
                            isFavorite ? t.neusend.paired : t.neusend.notPaired,
                            // Only unencrypted and unusual connections are worth pointing out.
                            if (device.ip == null) 'WebRTC' else if (!device.https) 'HTTP',
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: muted,
                        ),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.info_outline, size: 20, color: colors.mutedText),
                  onPressed: onDetailsTap,
                ),
                const SizedBox(width: 6),
                button,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
