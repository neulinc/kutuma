// Modified by Neulinc
import 'package:collection/collection.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/neusend/widgets/neusend_page.dart';
import 'package:localsend_app/pages/debug/debug_page.dart';
import 'package:localsend_app/util/i18n.dart';
import 'package:localsend_app/widget/local_send_logo.dart';
import 'package:routerino/routerino.dart';
import 'package:url_launcher/url_launcher.dart';

part 'contributors.dart';

part 'translators.dart';

final _translatorWithGithubRegex = RegExp(r'(.+) \(@([\w\-_]+)\)');

class AboutPage extends StatelessWidget {
  const AboutPage();

  @override
  Widget build(BuildContext context) {
    final primaryColor = Theme.of(context).colorScheme.primary;
    return NeuSendPage(
      children: [
        NeuSendHeaderCard(title: t.aboutPage.title),
        const SizedBox(height: 14),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const LocalSendLogo(withText: true),
                Text(
                  '© ${DateTime.now().year} Neulinc LLC',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 10),
                Center(
                  child: TextButton(
                    onPressed: () async {
                      await launchUrl(Uri.parse('https://neusend.app'));
                    },
                    child: const Text('neusend.app'),
                  ),
                ),
                const SizedBox(height: 10),
                // The second paragraph describes LocalSend's platforms and downloads, so it is not shown.
                Text(t.aboutPage.description.first),
                const SizedBox(height: 20),
                const Text('Based on LocalSend (Apache-2.0)', style: TextStyle(fontWeight: FontWeight.bold)),
                Text('© ${DateTime.now().year} Tien Nam Do and the LocalSend contributors'),
              ],
            ),
          ),
        ),
        NeuSendSectionLabel(t.aboutPage.author),
        _AboutCard(
          children: [
            Text.rich(
              _buildContributor(
                label: 'Tien Nam Do (@Tienisto)',
                primaryColor: primaryColor,
              ),
            ),
          ],
        ),
        NeuSendSectionLabel(t.aboutPage.contributors),
        _AboutCard(
          children: _contributors.map((contributor) {
            return Text.rich(
              _buildContributor(
                label: contributor,
                primaryColor: primaryColor,
              ),
            );
          }).toList(),
        ),
        NeuSendSectionLabel(t.aboutPage.translators),
        _AboutCard(
          children: [
            Table(
              columnWidths: const {
                0: IntrinsicColumnWidth(),
                1: FlexColumnWidth(),
              },
              children: [
                ..._translators.entries.map(
                  (e) => TableRow(
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: Text(e.key.getLocaleName()),
                      ),
                      Text.rich(
                        TextSpan(
                          children: e.value.mapIndexed(
                            (index, translator) {
                              return _buildContributor(
                                label: translator,
                                primaryColor: primaryColor,
                                newLine: index != 0,
                              );
                            },
                          ).toList(),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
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

class _AboutCard extends StatelessWidget {
  final List<Widget> children;

  const _AboutCard({required this.children});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        ),
      ),
    );
  }
}

/// Displays the contributor name and links to their github profile.
InlineSpan _buildContributor({required String label, required Color primaryColor, bool newLine = false}) {
  final newLineStr = newLine ? '\n' : '';

  if (label.startsWith('@')) {
    // Only github name
    return TextSpan(
      text: '$newLineStr$label',
      style: TextStyle(color: primaryColor),
      recognizer: TapGestureRecognizer()
        ..onTap = () async {
          await launchUrl(Uri.parse('https://github.com/${label.substring(1)}'), mode: LaunchMode.externalApplication);
        },
    );
  }

  final match = _translatorWithGithubRegex.firstMatch(label);
  if (match != null) {
    // Full name and github name
    final fullName = match.group(1)!;
    final githubName = match.group(2)!;
    return TextSpan(
      children: [
        TextSpan(text: '$newLineStr$fullName'),
        const TextSpan(text: ' '),
        TextSpan(
          text: '@$githubName',
          style: TextStyle(color: primaryColor),
          recognizer: TapGestureRecognizer()
            ..onTap = () async {
              await launchUrl(Uri.parse('https://github.com/$githubName'), mode: LaunchMode.externalApplication);
            },
        ),
      ],
    );
  }

  // Only full name
  return TextSpan(text: '$newLineStr$label');
}
