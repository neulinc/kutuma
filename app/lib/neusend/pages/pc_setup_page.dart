import 'package:flutter/material.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/neusend/widgets/neusend_page.dart';

/// Placeholder until setup packs are implemented.
class PcSetupPage extends StatelessWidget {
  const PcSetupPage();

  @override
  Widget build(BuildContext context) {
    return NeuSendPage(
      children: [
        NeuSendHeaderCard(
          title: t.neusend.pcSetup,
          badge: t.neusend.beta,
          subtitle: t.neusend.pcSetupPlaceholder,
        ),
      ],
    );
  }
}
