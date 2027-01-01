// Added by Neulinc
import 'package:flutter/material.dart';
import 'package:localsend_app/config/theme.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/kutuma/update/update_controller.dart';

/// "Check for updates • v0.1.0", and everything that follows from it, in one line.
class UpdateLine extends StatelessWidget {
  final UpdateController controller;

  /// The running version, without build number.
  final String version;

  /// While a transfer runs, installing is disabled.
  final bool busy;

  const UpdateLine({required this.controller, required this.version, required this.busy});

  @override
  Widget build(BuildContext context) {
    final colors = KutumaColors.of(Theme.of(context).brightness);
    final muted = TextStyle(fontSize: 12.5, color: colors.mutedText);
    // The two steps that the user has to take stand out a little.
    final strong = muted.copyWith(color: colors.text, fontWeight: FontWeight.w600);

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => switch (controller.state) {
        UpdateIdle() => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Link(t.kutuma.update.check, style: muted, onTap: () => controller.check(version)),
            Text(' • v$version', style: muted),
          ],
        ),
        UpdateChecking() => Text(t.kutuma.update.checking, style: muted),
        UpdateUpToDate() => Text(t.kutuma.update.upToDate, style: muted),
        UpdateCheckFailed() => _Link(t.kutuma.update.checkFailed, style: muted, onTap: () => controller.check(version)),
        UpdateAvailable(:final release) => _Link(
          t.kutuma.update.updateTo(version: release.version),
          style: strong,
          onTap: () => controller.download(release),
        ),
        UpdateDownloading(:final percent) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 120,
              child: LinearProgressIndicator(
                value: percent / 100,
                minHeight: 3,
                color: colors.mutedText,
                backgroundColor: colors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 8),
            Text('$percent%', style: muted),
          ],
        ),
        UpdateDownloadFailed(:final release) => _Link(t.kutuma.update.downloadFailed, style: muted, onTap: () => controller.download(release)),
        UpdateReady() || UpdateInstallFailed() when busy => Tooltip(
          message: t.kutuma.update.installAfterTransfer,
          child: Semantics(
            button: true,
            enabled: false,
            child: Text(t.kutuma.update.install, style: muted.copyWith(color: colors.mutedText.withValues(alpha: 0.5))),
          ),
        ),
        UpdateReady(:final release, :final installer) => _Link(
          t.kutuma.update.install,
          style: strong,
          onTap: () => controller.install(release, installer),
        ),
        UpdateInstallFailed(:final release, :final installer) => _Link(
          t.kutuma.update.installFailed,
          style: muted,
          onTap: () => controller.install(release, installer),
        ),
      },
    );
  }
}

/// Clickable text, underlined while hovered or focused.
class _Link extends StatefulWidget {
  final String label;
  final TextStyle style;
  final VoidCallback onTap;

  const _Link(this.label, {required this.style, required this.onTap});

  @override
  State<_Link> createState() => _LinkState();
}

class _LinkState extends State<_Link> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: InkWell(
        onTap: widget.onTap,
        onHover: (value) => setState(() => _hovered = value),
        onFocusChange: (value) => setState(() => _focused = value),
        borderRadius: BorderRadius.circular(4),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text(
            widget.label,
            style: widget.style.copyWith(decoration: _hovered || _focused ? TextDecoration.underline : null, decorationColor: widget.style.color),
          ),
        ),
      ),
    );
  }
}
