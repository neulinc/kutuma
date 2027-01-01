// Modified by Neulinc
import 'package:flutter/material.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/kutuma/widgets/kutuma_page.dart';
import 'package:localsend_app/pages/debug/debug_page.dart';
import 'package:localsend_app/widget/local_send_logo.dart';
import 'package:routerino/routerino.dart';
import 'package:url_launcher/url_launcher.dart';

class AboutPage extends StatelessWidget {
  const AboutPage();

  @override
  Widget build(BuildContext context) {
    return KutumaPage(
      children: [
        KutumaHeaderCard(title: t.aboutPage.title),
        const SizedBox(height: 14),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const LocalSendLogo(withText: true),
                const Text(
                  'Kutuma by Neulinc',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                Text(
                  '© ${DateTime.now().year} Neulinc LLC',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 10),
                Center(
                  child: TextButton(
                    onPressed: () async {
                      await launchUrl(Uri.parse('https://neulinc.com/kutuma'));
                    },
                    child: const Text('neulinc.com/kutuma'),
                  ),
                ),
                Center(
                  child: TextButton(
                    onPressed: () async {
                      await launchUrl(Uri.parse('https://github.com/neulinc/kutuma/releases'), mode: LaunchMode.externalApplication);
                    },
                    child: Text(t.kutuma.whatsNew),
                  ),
                ),
                const SizedBox(height: 10),
                // The second paragraph describes LocalSend's platforms and downloads, so it is not shown.
                Text(t.aboutPage.description.first),
                const SizedBox(height: 20),
                const Text(
                  'Built on LocalSend (Apache-2.0). Redesigned and modified by Neulinc LLC.',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                Text('© ${DateTime.now().year} Tien Nam Do and the LocalSend contributors'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        const _NeulincCard(),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            OutlinedButton(
              onPressed: () async {
                await launchUrl(Uri.parse('https://www.apache.org/licenses/LICENSE-2.0'));
              },
              child: const Text('Apache License 2.0'),
            ),
            OutlinedButton(
              onPressed: () async {
                await context.push(() => const LicensePage());
              },
              child: const Text('License Notices'),
            ),
            OutlinedButton(
              onPressed: () async {
                await context.push(() => const DebugPage());
              },
              child: const Text('Debugging'),
            ),
          ],
        ),
      ],
    );
  }
}

/// Points to Neulinc's services. Only opens the browser, when the button is pressed.
class _NeulincCard extends StatelessWidget {
  const _NeulincCard();

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(t.kutuma.neulincTitle, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(t.kutuma.neulincText),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () async {
                await launchUrl(Uri.parse('https://neulinc.com/contact/?ref=kutuma'), mode: LaunchMode.externalApplication);
              },
              child: Text(t.kutuma.neulincButton),
            ),
            const SizedBox(height: 10),
            TextButton(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () async {
                await launchUrl(Uri.parse('https://neulinc.com/kusema/'), mode: LaunchMode.externalApplication);
              },
              child: Text(t.kutuma.alsoFromNeulinc),
            ),
          ],
        ),
      ),
    );
  }
}
