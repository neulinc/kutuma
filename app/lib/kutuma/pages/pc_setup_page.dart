import 'package:flutter/material.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/kutuma/widgets/kutuma_page.dart';

/// Placeholder until setup packs are implemented.
class PcSetupPage extends StatelessWidget {
  const PcSetupPage();

  @override
  Widget build(BuildContext context) {
    return KutumaPage(
      children: [
        KutumaHeaderCard(
          title: t.kutuma.pcSetup,
          badge: t.kutuma.beta,
          subtitle: t.kutuma.pcSetupPlaceholder,
        ),
      ],
    );
  }
}
