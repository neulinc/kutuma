import 'package:flutter/material.dart';
import 'package:localsend_app/config/theme.dart';
import 'package:localsend_app/widget/responsive_list_view.dart';

/// The layout of a NeuSend page: a centered, scrollable column.
class NeuSendPage extends StatelessWidget {
  final List<Widget> children;

  const NeuSendPage({required this.children});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ResponsiveListView(
        maxWidth: 860,
        padding: const EdgeInsets.all(16),
        tabletPadding: const EdgeInsets.symmetric(horizontal: 52, vertical: 22),
        children: children,
      ),
    );
  }
}

/// The card at the top of a page with its title, a short explanation and the main actions.
class NeuSendHeaderCard extends StatelessWidget {
  final String title;
  final String? badge;
  final String? subtitle;
  final List<Widget> actions;

  const NeuSendHeaderCard({required this.title, this.badge, this.subtitle, this.actions = const []});

  @override
  Widget build(BuildContext context) {
    final colors = NeuSendColors.of(Theme.of(context).brightness);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              children: [
                Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                if (badge != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(color: colors.badge, borderRadius: BorderRadius.circular(6)),
                    child: Text(badge!, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                  ),
              ],
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 4),
              Text(subtitle!, style: TextStyle(fontSize: 13.5, color: colors.mutedText)),
            ],
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 16),
              Wrap(spacing: 10, runSpacing: 10, children: actions),
            ],
          ],
        ),
      ),
    );
  }
}

/// The small uppercase label above a card.
class NeuSendSectionLabel extends StatelessWidget {
  final String label;
  final List<Widget> actions;

  const NeuSendSectionLabel(this.label, {this.actions = const []});

  @override
  Widget build(BuildContext context) {
    final colors = NeuSendColors.of(Theme.of(context).brightness);
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 24),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label.toUpperCase(),
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.8, color: colors.mutedText),
              ),
            ),
            ...actions,
          ],
        ),
      ),
    );
  }
}

/// A card with one row per child, separated by dividers.
class NeuSendRowsCard extends StatelessWidget {
  final List<Widget> children;

  const NeuSendRowsCard({required this.children});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, child) in children.indexed) ...[
            if (index != 0) const Divider(height: 1, thickness: 1),
            child,
          ],
        ],
      ),
    );
  }
}
