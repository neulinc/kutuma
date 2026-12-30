// Modified by Neulinc
import 'package:flutter/material.dart';
import 'package:localsend_app/config/theme.dart';
import 'package:localsend_app/gen/assets.gen.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/model/state/server/server_state.dart';
import 'package:localsend_app/neusend/widgets/neusend_page.dart';
import 'package:localsend_app/pages/home_page.dart';
import 'package:localsend_app/pages/home_page_controller.dart';
import 'package:localsend_app/pages/web_share_page.dart';
import 'package:localsend_app/provider/animation_provider.dart';
import 'package:localsend_app/provider/local_ip_provider.dart';
import 'package:localsend_app/provider/network/server/server_provider.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_app/util/ip_helper.dart';
import 'package:localsend_app/widget/animations/initial_fade_transition.dart';
import 'package:localsend_app/widget/rotating_widget.dart';
import 'package:refena_flutter/addons.dart';
import 'package:refena_flutter/refena_flutter.dart';

class ReceiveTab extends StatefulWidget {
  const ReceiveTab();

  @override
  State<ReceiveTab> createState() => _ReceiveTabState();
}

class _ReceiveTabState extends State<ReceiveTab> {
  /// Whether the advanced network info is shown
  bool _showAdvanced = false;

  @override
  Widget build(BuildContext context) {
    final alias = context.watch(settingsProvider.select((s) => s.alias));
    final serverState = context.watch(serverProvider);
    final localIps = context.watch(localIpProvider.select((s) => s.localIps));
    final colors = NeuSendColors.of(Theme.of(context).brightness);

    return NeuSendPage(
      children: [
        NeuSendHeaderCard(
          title: t.receiveTab.title,
          subtitle: t.neusend.receiveSubtitle,
          actions: [
            OutlinedButton(
              onPressed: () async {
                await context.global.dispatchAsync(NavigateAction.push(const WebSharePage()));
              },
              child: Text(t.receiveTab.link),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Card(
          margin: EdgeInsets.zero,
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 28),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: InitialFadeTransition(
                        duration: const Duration(milliseconds: 300),
                        delay: const Duration(milliseconds: 200),
                        child: Consumer(
                          builder: (context, ref) {
                            final animations = ref.watch(animationProvider);
                            final activeTab = ref.watch(homePageControllerProvider.select((state) => state.currentTab));
                            return RotatingWidget(
                              duration: const Duration(seconds: 15),
                              spinning: serverState != null && animations && activeTab == HomeTab.receive,
                              child: Assets.img.logo512.image(width: 96, height: 96, filterQuality: FilterQuality.medium),
                            );
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(serverState?.alias ?? alias, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700)),
                    ),
                    InitialFadeTransition(
                      duration: const Duration(milliseconds: 300),
                      delay: const Duration(milliseconds: 500),
                      child: Text(
                        serverState == null ? t.general.offline : localIps.map((ip) => '#${ip.visualId}').toSet().join(' '),
                        style: TextStyle(fontSize: 18, color: colors.mutedText),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 200),
                      alignment: Alignment.topCenter,
                      child: _showAdvanced
                          ? Padding(
                              padding: const EdgeInsets.only(top: 18),
                              child: Center(
                                child: _InfoBox(serverState: serverState, localIps: localIps),
                              ),
                            )
                          : const SizedBox(width: double.infinity),
                    ),
                  ],
                ),
              ),
              PositionedDirectional(
                top: 8,
                end: 8,
                child: IconButton(
                  key: const ValueKey('info-btn'),
                  onPressed: () => setState(() => _showAdvanced = !_showAdvanced),
                  icon: const Icon(Icons.info_outline),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _InfoBox extends StatelessWidget {
  final ServerState? serverState;
  final List<String> localIps;

  const _InfoBox({
    required this.serverState,
    required this.localIps,
  });

  @override
  Widget build(BuildContext context) {
    return Table(
      defaultColumnWidth: const IntrinsicColumnWidth(),
      children: [
        TableRow(
          children: [
            Text(t.receiveTab.infoBox.alias),
            const SizedBox(width: 10),
            SelectableText(serverState?.alias ?? '-'),
          ],
        ),
        TableRow(
          children: [
            Text(t.receiveTab.infoBox.ip),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (localIps.isEmpty) Text(t.general.unknown),
                ...localIps.map((ip) => SelectableText(ip)),
              ],
            ),
          ],
        ),
        TableRow(
          children: [
            Text(t.receiveTab.infoBox.port),
            const SizedBox(width: 10),
            SelectableText(serverState?.port.toString() ?? '-'),
          ],
        ),
      ],
    );
  }
}
