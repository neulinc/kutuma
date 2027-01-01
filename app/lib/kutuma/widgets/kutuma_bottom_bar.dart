import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:localsend_app/config/theme.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/kutuma/update/transfer_running.dart';
import 'package:localsend_app/kutuma/update/update_controller.dart';
import 'package:localsend_app/kutuma/update/update_line.dart';
import 'package:localsend_app/provider/network/send_provider.dart';
import 'package:localsend_app/provider/network/server/server_provider.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_app/provider/version_provider.dart';
import 'package:refena_flutter/refena_flutter.dart';

/// Shows under which name this device is visible, and the app version with the update check.
class KutumaBottomBar extends StatelessWidget {
  const KutumaBottomBar();

  @override
  Widget build(BuildContext context) {
    final colors = KutumaColors.of(Theme.of(context).brightness);
    final alias = context.watch(settingsProvider.select((s) => s.alias));
    final serverState = context.watch(serverProvider);
    final version = context.watch(versionProvider).maybeWhen(data: (v) => v.version, orElse: () => null);
    final busy = isTransferRunning(context.watch(sendProvider), serverState);
    // Updates are installers for Windows.
    final canUpdate = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    final style = TextStyle(fontSize: 12.5, color: colors.mutedText);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.background,
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: SizedBox(
        height: 40,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: serverState == null ? colors.border : colors.mutedText, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  serverState == null ? t.general.offline : t.kutuma.visibleAs(name: serverState.alias.isEmpty ? alias : serverState.alias),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ),
              const SizedBox(width: 12),
              if (version != null)
                if (canUpdate)
                  UpdateLine(controller: context.read(updateControllerProvider), version: version, busy: busy)
                else
                  Text('v$version', style: style),
            ],
          ),
        ),
      ),
    );
  }
}
