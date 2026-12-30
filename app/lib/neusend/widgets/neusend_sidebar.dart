import 'package:flutter/material.dart';
import 'package:localsend_app/config/theme.dart';
import 'package:localsend_app/neusend/widgets/neusend_wordmark.dart';
import 'package:localsend_app/pages/home_page.dart';
import 'package:localsend_app/provider/tv_provider.dart';
import 'package:localsend_app/widget/tv_focus_ring.dart';
import 'package:refena_flutter/refena_flutter.dart';

/// The navigation at the start side of the home page.
class NeuSendSidebar extends StatelessWidget {
  static const width = 208.0;
  static const compactWidth = 72.0;

  final List<HomeTab> tabs;
  final HomeTab selected;
  final ValueChanged<HomeTab> onSelected;

  /// Icons only, for windows too narrow for the full sidebar.
  final bool compact;

  /// On TV, this item takes the focus when the page opens with nothing focused,
  /// so that the first key press starts from the menu.
  final HomeTab autofocusTab;

  const NeuSendSidebar({
    required this.tabs,
    required this.selected,
    required this.onSelected,
    required this.compact,
    required this.autofocusTab,
  });

  @override
  Widget build(BuildContext context) {
    final colors = NeuSendColors.of(Theme.of(context).brightness);
    final isTv = context.watch(tvProvider);
    return Material(
      color: colors.sidebar,
      child: Container(
        width: compact ? compactWidth : width,
        height: double.infinity,
        decoration: BoxDecoration(
          border: BorderDirectional(end: BorderSide(color: colors.border)),
        ),
        child: SafeArea(
          right: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!compact) ...[
                  const Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Padding(padding: EdgeInsetsDirectional.only(start: 4), child: NeuSendWordmark(width: 156)),
                  ),
                  const SizedBox(height: 22),
                ],
                for (final tab in tabs)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: _SidebarItem(
                      tab: tab,
                      selected: tab == selected,
                      compact: compact,
                      autofocus: isTv && tab == autofocusTab,
                      onTap: () => onSelected(tab),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  final HomeTab tab;
  final bool selected;
  final bool compact;
  final bool autofocus;
  final VoidCallback onTap;

  const _SidebarItem({
    required this.tab,
    required this.selected,
    required this.compact,
    required this.autofocus,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = NeuSendColors.of(Theme.of(context).brightness);
    final color = selected ? colors.text : colors.mutedText;
    final borderRadius = BorderRadius.circular(10);
    final item = Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? colors.selected : Colors.transparent,
        borderRadius: borderRadius,
        child: InkWell(
          autofocus: autofocus,
          borderRadius: borderRadius,
          onTap: onTap,
          child: TvFocusRing(
            shape: RoundedRectangleBorder(borderRadius: borderRadius),
            child: SizedBox(
              height: 42,
              child: Row(
                mainAxisAlignment: compact ? MainAxisAlignment.center : MainAxisAlignment.start,
                children: [
                  if (!compact) const SizedBox(width: 12),
                  Icon(tab.icon, size: 18, color: color),
                  if (!compact) ...[
                    const SizedBox(width: 11),
                    Expanded(
                      child: Text(
                        tab.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 14, color: color, fontWeight: selected ? FontWeight.w700 : FontWeight.w500),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return compact ? Tooltip(message: tab.label, child: item) : item;
  }
}
